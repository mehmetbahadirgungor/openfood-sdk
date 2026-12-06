import java.io.File
import java.net.URI
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.double
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.openfood.sdk.BatchItemOutcome
import org.openfood.sdk.ClientConfiguration
import org.openfood.sdk.DataProfile
import org.openfood.sdk.ErrorCode
import org.openfood.sdk.LogLevel
import org.openfood.sdk.NutritionBasis
import org.openfood.sdk.OpenFoodClient
import org.openfood.sdk.OpenFoodJson
import org.openfood.sdk.PolicyDuration
import org.openfood.sdk.ProviderOutcome
import org.openfood.sdk.QueryOptions
import org.openfood.sdk.ResiliencePolicy
import org.openfood.sdk.RetryPolicy
import org.openfood.sdk.off.OpenFoodFactsProvider
import org.openfood.sdk.usda.UsdaProvider

private fun checkTrue(condition: Boolean, message: String) {
    if (!condition) {
        throw AssertionError("Kotlin compatibility assertion failed: $message")
    }
}

fun main() = runBlocking {
    val base = System.getenv("OPENFOOD_COMPAT_BASE_URL") ?: error("missing OPENFOOD_COMPAT_BASE_URL")
    val expPath = System.getenv("OPENFOOD_COMPAT_EXPECTED") ?: "tests/compatibility/expected.json"
    val exp = Json.parseToJsonElement(File(expPath).readText()).jsonObject

    val commonFixture = File(exp.getValue("common_food_fixture").jsonPrimitive.content).readText()
    val commonFood = OpenFoodJson.decodeFood(commonFixture)
    checkTrue(commonFood.name == exp.getValue("common_food_name").jsonPrimitive.content, "common/food.json name")
    checkTrue(commonFood.gtin == exp.getValue("common_food_gtin").jsonPrimitive.content, "common/food.json gtin")

    val offBarcode = exp.getValue("off_barcode").jsonPrimitive.content
    val config = ClientConfiguration(
        resilience = ResiliencePolicy(timeout = PolicyDuration.seconds(10), retry = RetryPolicy(maxRetries = 0L)),
        logLevel = LogLevel.NONE,
    )
    val client = OpenFoodClient(config)
    OpenFoodFactsProvider(
        "OpenFood Compatibility/0.1 (contact@example.invalid)",
        OpenFoodFactsProvider.Endpoints(URI.create("$base/off"), URI.create("$base/off")),
    ).register(client)
    UsdaProvider.withProxy(URI.create("$base/usda/fdc/v1")).register(client)

    try {
        val offLookup = client.getByBarcode(
            offBarcode,
            QueryOptions(providers = listOf("off"), profile = DataProfile.NUTRITION),
        )
        val offFood = offLookup.items.single().primary
        checkTrue(offFood.identity.providerId == "off", "OFF provider id")
        checkTrue(offFood.name == exp.getValue("off_name").jsonPrimitive.content, "OFF product name")
        checkTrue(offFood.provenance.license == exp.getValue("off_license").jsonPrimitive.content, "OFF license")
        val set = offFood.nutrition?.per100g ?: error("missing OFF per100g")
        checkTrue(set.basis == NutritionBasis.STANDARD_AMOUNT, "OFF per100g basis")
        checkTrue(set.protein?.value == exp.getValue("off_protein_g").jsonPrimitive.double, "OFF protein")
        checkTrue(set.energyKcal?.value == exp.getValue("off_energy_kcal").jsonPrimitive.double, "OFF energy kcal")
        checkTrue(set.energyKj?.value == exp.getValue("off_energy_kj").jsonPrimitive.double, "OFF energy kJ")

        val usdaLookup = client.getById(
            "usda",
            exp.getValue("usda_id").jsonPrimitive.content,
            QueryOptions(profile = DataProfile.NUTRITION),
        )
        val usdaFood = usdaLookup.items.single().primary
        checkTrue(usdaFood.identity.providerId == "usda", "USDA provider id")
        checkTrue(usdaFood.name == exp.getValue("usda_name").jsonPrimitive.content, "USDA food name")
        checkTrue(usdaFood.provenance.license == exp.getValue("usda_license").jsonPrimitive.content, "USDA license")
        val usdaSet = usdaFood.nutrition?.per100g ?: error("missing USDA per100g")
        checkTrue(usdaSet.protein?.value == exp.getValue("usda_protein_g").jsonPrimitive.double, "USDA protein")
        checkTrue(usdaSet.fat == null && usdaSet.energyKcal == null, "USDA missing fat/kcal")
        checkTrue(
            usdaSet.energyAtwaterGeneral?.value == exp.getValue("usda_energy_atwater_general").jsonPrimitive.double,
            "USDA Atwater general",
        )
        checkTrue(
            usdaSet.energyAtwaterSpecific?.value == exp.getValue("usda_energy_atwater_specific").jsonPrimitive.double,
            "USDA Atwater specific",
        )

        val batch = client.getBatch("usda", listOf(exp.getValue("usda_batch_id").jsonPrimitive.content))
        val found = (batch.items.single().outcome as? BatchItemOutcome.Found)?.food
            ?: error("missing USDA batch food")
        checkTrue(found.name == exp.getValue("usda_batch_name").jsonPrimitive.content, "USDA batch name")

        client.search(exp.getValue("search_query").jsonPrimitive.content, QueryOptions(pageSize = 5L)).use { page ->
            checkTrue(page.result.items.size >= 2, "multi-provider search count")
            checkTrue(page.result.providerResults.all { it.outcome !is ProviderOutcome.Failed }, "multi-provider search errors")
        }
    } finally {
        client.close()
    }

    for ((prefix, expectedCode, expectedRetry) in listOf(
        Triple("err-429", ErrorCode.RATE_LIMIT, 5000L),
        Triple("err-503", ErrorCode.PROVIDER_UNAVAILABLE, null),
        Triple("err-parse", ErrorCode.PARSE, null),
    )) {
        val errClient = OpenFoodClient(config)
        OpenFoodFactsProvider(
            "OpenFood Compatibility/0.1 (contact@example.invalid)",
            OpenFoodFactsProvider.Endpoints(URI.create("$base/$prefix"), URI.create("$base/$prefix")),
        ).register(errClient)
        try {
            val res = errClient.getByBarcode(offBarcode)
            val failed = res.providerResults.single().outcome as? ProviderOutcome.Failed
                ?: error("expected failure for $prefix")
            checkTrue(failed.error.code == expectedCode, "error code for $prefix")
            checkTrue(failed.error.details?.retryAfterMillis?.toLong() == expectedRetry, "retryAfterMillis for $prefix")
        } finally {
            errClient.close()
        }
    }

    println("PASS Kotlin/JVM compatibility runner")
}
