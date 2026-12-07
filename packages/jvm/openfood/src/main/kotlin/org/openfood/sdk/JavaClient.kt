package org.openfood.sdk

import java.io.File
import java.util.concurrent.CompletableFuture
import java.util.concurrent.CompletionStage
import java.util.concurrent.atomic.AtomicReference
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.future.await
import kotlinx.coroutines.future.future
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch

/** Java-facing futures over the same Kotlin and Rust client. */
class JavaOpenFoodClient @JvmOverloads constructor(configuration: ClientConfiguration? = null, ranker: JavaRanker? = null) {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private val closing = AtomicReference<CompletableFuture<Void?>?>()
    private val client = OpenFoodClient(configuration, ranker?.let { Ranker { candidates, query, cancellation ->
        it.score(candidates, query, cancellation).await()
    } })

    constructor(
        configuration: ClientConfiguration?,
        providers: List<JavaFoodProvider>,
        ranker: JavaRanker?,
    ) : this(configuration, ranker) {
        val registered = mutableListOf<String>()
        try {
            for (provider in providers) {
                register(provider)
                registered.add(provider.id)
            }
        } catch (error: Throwable) {
            for (id in registered.asReversed()) {
                runCatching { removeProvider(id) }
            }
            client.destroyImmediately()
            scope.cancel()
            throw error
        }
    }

    companion object {
        @JvmStatic
        fun withProviders(providers: List<JavaFoodProvider>): JavaOpenFoodClient =
            JavaOpenFoodClient(null, providers, null)

        @JvmStatic
        fun withProviders(configuration: ClientConfiguration?, providers: List<JavaFoodProvider>): JavaOpenFoodClient =
            JavaOpenFoodClient(configuration, providers, null)
    }

    val lifecycle: ClientLifecycle get() = client.lifecycle

    fun closeAsync(): CompletableFuture<Void?> {
        closing.get()?.let { return it }
        val result = CompletableFuture<Void?>()
        if (!closing.compareAndSet(null, result)) {
            return closing.get()!!
        }
        scope.launch {
            try {
                client.close()
                result.complete(null)
            } catch (error: Throwable) {
                result.completeExceptionally(error)
            } finally {
                scope.cancel()
            }
        }
        return result
    }

    @JvmOverloads
    fun register(provider: JavaFoodProvider, policy: ProviderPolicy? = null) = client.register(JavaProviderAdapter(provider), policy)

    @JvmOverloads
    fun registerNativeProvider(id: String, library: File, configuration: String, policy: ProviderPolicy? = null) =
        client.registerNativeProvider(id, library, configuration, policy)

    @JvmOverloads
    fun registerNativeProvider(id: String, library: PackagedProviderLibrary, configuration: String, policy: ProviderPolicy? = null) =
        client.registerNativeProvider(id, library, configuration, policy)

    fun removeProvider(id: String) = client.removeProvider(id)
    fun disableProvider(id: String) = client.disableProvider(id)
    fun enableProvider(id: String) = client.enableProvider(id)
    fun setProviderPriority(id: String, priority: Int) = client.setProviderPriority(id, priority)
    fun clearCache() = client.clearCache()
    fun providers(): List<ProviderInfo> = client.providers()
    fun provider(id: String): ProviderInfo? = client.provider(id)

    @JvmOverloads
    fun search(query: String, options: QueryOptions? = null): CompletableFuture<JavaSearchPage> {
        if (closing.get() != null || !scope.isActive) return closedFuture()
        return scope.future { JavaSearchPage(client.search(query, options), scope) }
    }

    @JvmOverloads
    fun getByBarcode(gtin: String, options: QueryOptions? = null): CompletableFuture<LookupResult> {
        if (closing.get() != null || !scope.isActive) return closedFuture()
        return scope.future { client.getByBarcode(gtin, options) }
    }

    @JvmOverloads
    fun getById(providerId: String, externalId: String, options: QueryOptions? = null): CompletableFuture<LookupResult> {
        if (closing.get() != null || !scope.isActive) return closedFuture()
        return scope.future { client.getById(providerId, externalId, options) }
    }

    @JvmOverloads
    fun getBatch(providerId: String, externalIds: List<String>, options: QueryOptions? = null): CompletableFuture<BatchResult> {
        if (closing.get() != null || !scope.isActive) return closedFuture()
        return scope.future { client.getBatch(providerId, externalIds, options) }
    }
}

class JavaSearchPage internal constructor(private val page: SearchPage, private val scope: CoroutineScope) : AutoCloseable {
    val result: SearchResult get() = page.result

    fun nextPage(): CompletableFuture<JavaSearchPage?> {
        if (!scope.isActive) return closedFuture()
        return scope.future { page.nextPage()?.let { JavaSearchPage(it, scope) } }
    }

    override fun close() = page.close()
}

private fun <T> closedFuture(): CompletableFuture<T> = CompletableFuture<T>().apply {
    completeExceptionally(SDKException(ErrorCode.CLIENT_CLOSED))
}

/** Futures returned by these callbacks are cancelled when their request is cancelled. */
interface JavaFoodProvider {
    val id: String
    val capabilities: ProviderCapabilities
    val limits: HostProviderLimits get() = HostProviderLimits()

    fun search(request: ProviderSearchRequest, context: ProviderContext): CompletionStage<ProviderSearchPage> = unsupportedFuture()
    fun getByBarcode(gtin: String, context: ProviderContext): CompletionStage<ProviderBarcodeResult> = unsupportedFuture()
    fun getById(externalId: String, context: ProviderContext): CompletionStage<Food?> = unsupportedFuture()
    fun getBatch(externalIds: List<String>, context: ProviderContext): CompletionStage<List<BatchItem>> = unsupportedFuture()
}

fun interface JavaRanker {
    fun score(candidates: List<RankingCandidate>, query: String, cancellation: RequestCancellation): CompletionStage<List<Long>>
}

private class JavaProviderAdapter(private val provider: JavaFoodProvider) : FoodProvider {
    override val id get() = provider.id
    override val capabilities get() = provider.capabilities
    override val limits get() = provider.limits

    override suspend fun search(request: ProviderSearchRequest, context: ProviderContext): ProviderSearchPage =
        provider.search(request, context).await()

    override suspend fun getByBarcode(gtin: String, context: ProviderContext): ProviderBarcodeResult =
        provider.getByBarcode(gtin, context).await()

    override suspend fun getById(externalId: String, context: ProviderContext): Food? = provider.getById(externalId, context).await()

    override suspend fun getBatch(externalIds: List<String>, context: ProviderContext): List<BatchItem> =
        provider.getBatch(externalIds, context).await()
}

private fun <T> unsupportedFuture(): CompletableFuture<T> = CompletableFuture<T>().apply {
    completeExceptionally(SDKException(ErrorCode.UNSUPPORTED_OPERATION))
}
