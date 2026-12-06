package org.openfood.sdk

import java.io.File
import java.math.BigInteger
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.async
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import kotlinx.serialization.json.Json

private val maxCount = BigInteger("18446744073709551615")
private val fixtureJson = Json { ignoreUnknownKeys = true }

private class Pantry(private val food: Food) : FoodProvider {
    override val id = "pantry"
    override val capabilities = ProviderCapabilities(
        textSearch = true, barcodeLookup = true, idLookup = true, batchLookup = true, pagination = true,
        filters = FilterCapabilities(brand = true), localization = LocalizationCapabilities(language = true),
        restrictions = ProviderRestrictions(allowCaching = true),
    )
    override val limits = HostProviderLimits(maxCacheTtl = PolicyDuration.seconds(30))
    val entered = CompletableDeferred<Unit>()
    val stopped = CompletableDeferred<Unit>()
    val release = CompletableDeferred<Unit>()
    val signal = CompletableDeferred<RequestCancellation>()
    var searches = 0
        private set

    private fun item(id: String, gtin: String? = null) = food.copy(identity = FoodIdentity(this.id, id, gtin))

    override suspend fun search(request: ProviderSearchRequest, context: ProviderContext): ProviderSearchPage {
        searches++
        return when (request.query) {
            "pages" -> {
                check(request.pageSize == 1L && request.filters.brand == "Example")
                check(context.projection.profile == DataProfile.NUTRITION && context.fallbackLanguages == listOf("en"))
                ProviderSearchPage(listOf(item(request.cursor ?: "first")), maxCount, if (request.cursor == null) "second" else null)
            }
            "rank" -> ProviderSearchPage(listOf(item("ordinary"), item("preferred")))
            "partial" -> ProviderSearchPage(listOf(item("usable")), partialError = SDKError(ErrorCode.TIMEOUT))
            "private" -> error("private callback text")
            "hold" -> {
                signal.complete(context.cancellation)
                entered.complete(Unit)
                try {
                    context.cancellation.awaitCancellation()
                    context.cancellation.checkCancellation()
                    error("missing cancellation")
                } finally {
                    stopped.complete(Unit)
                }
            }
            "remove" -> {
                entered.complete(Unit)
                release.await()
                ProviderSearchPage(listOf(item("retained")))
            }
            else -> ProviderSearchPage(listOf(item("default")))
        }
    }

    override suspend fun getByBarcode(gtin: String, context: ProviderContext): ProviderBarcodeResult {
        check(gtin == food.gtin)
        return ProviderBarcodeResult(listOf(item("barcode", gtin)))
    }

    override suspend fun getById(externalId: String, context: ProviderContext): Food? =
        if (externalId == "missing") null else item(externalId)

    override suspend fun getBatch(externalIds: List<String>, context: ProviderContext): List<BatchItem> = externalIds.map {
        val outcome = when (it) {
            "missing" -> BatchItemOutcome.NotFound
            "failure" -> BatchItemOutcome.Failed(SDKError(ErrorCode.PARSE))
            else -> BatchItemOutcome.Found(item(it))
        }
        BatchItem(it, outcome)
    }
}

private suspend fun testClient(fixture: Food) {
    val provider = Pantry(fixture)
    val client = OpenFoodClient(ClientConfiguration(
        defaults = QueryOptions(profile = DataProfile.NUTRITION, fallbackLanguages = listOf("en")),
        cache = CachePolicy(true, 8, PolicyDuration.seconds(45)),
        resilience = ResiliencePolicy(PolicyDuration.seconds(2), RetryPolicy(0)),
        logLevel = LogLevel.NONE,
    )) { candidates, query, cancellation ->
        check(query == "rank" && !cancellation.isCancelled)
        candidates.map { if (it.food.identity.externalId == "preferred") Long.MAX_VALUE else Long.MIN_VALUE }
    }
    check(client.lifecycle == ClientLifecycle.CREATED)
    client.register(provider, ProviderPolicy(priority = -3))
    check(client.provider("pantry")?.priority == -3)
    client.disableProvider("pantry")
    check(!client.providers().single().enabled)
    client.enableProvider("pantry")
    client.setProviderPriority("pantry", Int.MIN_VALUE)
    val options = QueryOptions(includeRawData = true, pageSize = 1, filters = SearchFilters(brand = "Example"), deduplicate = false)
    val first = client.search("pages", options)
    first.use {
        check(it.result.hasNextPage && it.result.totalCount == maxCount)
        val record = it.result.items.single().primary
        check(record.nutrition?.sets?.first()?.get(StandardNutrient.PROTEIN)?.value == 0.0 && record.rawData == null)
        checkNotNull(it.nextPage()).use { next ->
            check(next.result.items.single().primary.identity.externalId == "second" && next.nextPage() == null)
        }
    }
    check((runCatching { first.nextPage() }.exceptionOrNull() as SDKException).code == ErrorCode.CLIENT_CLOSED)
    client.search("rank", QueryOptions(ranking = RankingStrategy.CUSTOM)).use {
        check(it.result.items.map { food -> food.primary.identity.externalId } == listOf("preferred", "ordinary"))
    }
    client.search("partial").use { check(it.result.isPartial && it.result.providerResults.single().outcome is ProviderOutcome.Partial) }
    client.search("private").use {
        check(it.result.providerResults.single().outcome == ProviderOutcome.Failed(SDKError(ErrorCode.PARSE)))
    }
    check(client.getByBarcode("036000291452").items.single().primary.gtin == fixture.gtin)
    check(client.getById("pantry", "missing").items.isEmpty())
    val ids = listOf("first", "missing", "failure", "first")
    val batch = client.getBatch("pantry", ids)
    check(batch.isPartial && batch.items.map { it.externalId } == ids && batch.items[1].outcome == BatchItemOutcome.NotFound)
    val initial = provider.searches
    repeat(2) { client.search("cache").close() }
    check(provider.searches == initial + 1)
    client.clearCache()
    client.search("cache").close()
    check(provider.searches == initial + 2)
    client.close()
    client.close()
    check(client.lifecycle == ClientLifecycle.CLOSED)
    check(client.providers().isEmpty())
    check(client.provider("pantry") == null)
    check((runCatching { client.clearCache() }.exceptionOrNull() as SDKException).code == ErrorCode.CLIENT_CLOSED)
    check((runCatching { client.search("closed") }.exceptionOrNull() as SDKException).code == ErrorCode.CLIENT_CLOSED)
}

private suspend fun testRemoval(fixture: Food) = coroutineScope {
    val provider = Pantry(fixture)
    val client = OpenFoodClient()
    client.register(provider)
    val pending = async { client.search("remove").use { it.result } }
    provider.entered.await()
    client.removeProvider("pantry")
    check(client.providers().isEmpty())
    client.register(Pantry(fixture))
    provider.release.complete(Unit)
    check(pending.await().items.single().primary.identity.externalId == "retained")
    client.close()
}

private suspend fun testCancellation(fixture: Food, closeClient: Boolean) = coroutineScope {
    val provider = Pantry(fixture)
    val client = OpenFoodClient()
    client.register(provider)
    val pending = async { runCatching { client.search("hold").close() } }
    provider.entered.await()
    if (closeClient) {
        client.close()
        val failure = pending.await().exceptionOrNull() as SDKException
        check(failure.code == ErrorCode.CANCELLED)
    } else {
        pending.cancelAndJoin()
    }
    provider.stopped.await()
    check(provider.signal.await().isCancelled)
    client.close()
}

private class FailingPrimary(private val food: Food) : FoodProvider {
    override val id = "primary"
    override val capabilities = ProviderCapabilities(barcodeLookup = true, idLookup = true)

    override suspend fun getByBarcode(gtin: String, context: ProviderContext): ProviderBarcodeResult {
        throw SDKException(ErrorCode.PROVIDER_UNAVAILABLE)
    }

    override suspend fun getById(externalId: String, context: ProviderContext): Food? =
        food.copy(identity = FoodIdentity(id, externalId))
}

private suspend fun testFallbackAndPolicyInheritance(fixture: Food) {
    val pantry = Pantry(fixture)
    val dupFailure = runCatching {
        OpenFoodClient(providers = listOf(pantry, Pantry(fixture)))
    }.exceptionOrNull() as SDKException
    check(dupFailure.code == ErrorCode.INVALID_REQUEST && dupFailure.details.invalidRequest == InvalidRequestReason.DUPLICATE_PROVIDER)
    check(dupFailure.message!!.contains("duplicate_provider"))

    val client = OpenFoodClient(
        configuration = ClientConfiguration(
            resilience = ResiliencePolicy(
                retry = RetryPolicy(maxRetries = 0),
                rateLimit = RequestQuota(1, PolicyDuration.seconds(60)),
            )
        ),
        providers = listOf(pantry),
    )
    client.register(FailingPrimary(fixture), ProviderPolicy(resilience = ResiliencePolicy(timeout = PolicyDuration.seconds(1))))
    val lookup = client.getByBarcode(
        "036000291452",
        QueryOptions(
            providers = listOf("primary"),
            fallback = FallbackConfig(enabled = true, providers = listOf("pantry"), triggers = setOf(FallbackTrigger.PROVIDER_UNAVAILABLE), maxAttempts = 1),
        ),
    )
    check(lookup.items.single().primary.identity.providerId == "pantry")
    val limited = client.getById("primary", "x")
    check((limited.providerResults.single().outcome as ProviderOutcome.Failed).error.code == ErrorCode.RATE_LIMIT)
    client.close()
}

fun main(args: Array<String>) = runBlocking {
    withTimeout(15_000) {
        val fixture = fixtureJson.decodeFromString<Food>(File(args.single()).readText())
        check(FoodUtilities.normalize(fixture) == fixture)
        check(FoodUtilities.convert(2.0, MeasurementUnit.KILOGRAM, MeasurementUnit.GRAM) == 2000.0)
        val scaled = FoodUtilities.calculateNutrition(checkNotNull(fixture.nutrition), 200.0, MeasurementUnit.GRAM)
        check(scaled[StandardNutrient.PROTEIN]?.value == 0.0 && scaled[StandardNutrient.SODIUM] == null)
        check(scaled[StandardNutrient.CALCIUM]?.value == 16.0)
        testClient(fixture)
        testRemoval(fixture)
        testCancellation(fixture, closeClient = false)
        testCancellation(fixture, closeClient = true)
        testFallbackAndPolicyInheritance(fixture)
        val policy = ClientConfiguration(
            maxConcurrentProviders = 4L,
            cache = CachePolicy(enabled = true, maxEntries = 64L, ttl = PolicyDuration.seconds(30)),
            resilience = ResiliencePolicy(
                timeout = PolicyDuration.milliseconds(1500),
                retry = RetryPolicy(2L, PolicyDuration.milliseconds(50), PolicyDuration.seconds(1)),
                circuitBreaker = CircuitBreakerPolicy(3L, PolicyDuration.seconds(10)),
                rateLimit = RequestQuota(10L, PolicyDuration.seconds(1)),
            ),
            logLevel = LogLevel.WARNING,
        )
        check(policy.resilience?.circuitBreaker?.failureThreshold == 3L && ProviderPolicy(priority = 1).priority == 1)
        check(HostProviderLimits(PolicyDuration.seconds(60), RequestQuota(5L, PolicyDuration.seconds(1))).quota?.maxAttempts == 5L)
        println("PASS OpenFood typed Kotlin client")
    }
}
