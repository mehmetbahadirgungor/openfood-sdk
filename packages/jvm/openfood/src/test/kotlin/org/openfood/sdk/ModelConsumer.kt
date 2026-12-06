package org.openfood.sdk

import java.io.File
import java.math.BigInteger
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonPrimitive

private val maxCount = BigInteger("18446744073709551615")

fun main(args: Array<String>) {
    val fixture = wireJson.decodeFromString<Food>(File(args.single()).readText())
    check(fixture.gtin == "00036000291452" && fixture.identity.externalId == "000123")
    check(fixture.provenance.retrievedAt == "2026-01-02T03:04:05.125Z" && fixture.provenance.license == "CC0-1.0")
    check(fixture.foodType == FoodType.BRANDED && fixture.localization?.variants?.get("fr")?.name == "Boisson à l’avoine")
    val nutrition = checkNotNull(fixture.nutrition)
    val sets = nutrition.sets
    check(sets.size == 3 && sets[0].unit == MeasurementUnit.GRAM && sets[1].unit == MeasurementUnit.MILLILITER)
    check(nutrition.per100g?.unit == MeasurementUnit.GRAM && nutrition.per100g?.calcium?.value == 8.0)
    check(nutrition.per100ml?.unit == MeasurementUnit.MILLILITER && nutrition.per100ml?.protein?.value == 51.248178375505404)
    check(nutrition.perServing?.servingId == "glass" && nutrition.serving("glass")?.basis == NutritionBasis.SERVING)
    check(nutrition.serving("missing") == null)
    val preferred = Nutrition(listOf(
        NutritionSet(mapOf("protein" to NutrientAmount(1.0, MeasurementUnit.GRAM)), amount = 100.0, unit = MeasurementUnit.GRAM, basis = NutritionBasis.STANDARD_AMOUNT),
        NutritionSet(mapOf("protein" to NutrientAmount(2.0, MeasurementUnit.GRAM)), amount = 100.0, unit = MeasurementUnit.GRAM, basis = NutritionBasis.STANDARD_AMOUNT, providerRecommended = true),
    ))
    check(preferred.per100g?.protein?.value == 2.0)
    check(sets[0][StandardNutrient.PROTEIN]?.value == 0.0 && sets[0].protein?.value == 0.0 && sets[0][StandardNutrient.SODIUM] == null)
    check(sets[2]["fixture:unmapped"]?.unit == MeasurementUnit.INTERNATIONAL_UNIT)
    check(sets[2]["fixture:unmapped"]?.kind == NutrientValueKind.UNKNOWN)
    check(sets[2].preparation == PreparationState.Unknown && !sets[2].providerRecommended)
    check(fixture.rawData?.contains("0.00") == true)
    check(fixture.extensions?.get("fixture")?.get("source_grade") == JsonPrimitive("example"))
    check(!fixture.toString().contains("upstream") && !fixture.toString().contains("source_grade"))
    check(wireJson.decodeFromString<Food>(wireJson.encodeToString(fixture)) == fixture)
    check(wireJson.decodeFromString<FoodType>("\"future_food_type\"") == FoodType.UNKNOWN)

    val dynamic = wireJson.decodeFromString<NutritionSet>(
        """{"preparation":{"other":"roasted"},"source":{"index":18446744073709551615},"nutrients":{
            "salt":null,"fixture:unmapped":{"value":1.5,"unit":"fixture scale","qualifier":{"other":"trace"}}}}"""
    )
    check(dynamic.preparation == PreparationState.Other("roasted") && dynamic.source?.index == maxCount)
    check(!dynamic.nutrients.containsKey("salt") && dynamic["fixture:unmapped"]?.qualifier == NutrientQualifier.Other("trace"))
    check(wireJson.decodeFromString<NutritionSet>(wireJson.encodeToString(dynamic)) == dynamic)
    check(wireJson.encodeToString(dynamic).contains("\"index\":18446744073709551615"))
    for (bad in listOf("-1", "18446744073709551616", "\"12\"")) {
        check(runCatching { wireJson.decodeFromString<NutritionSource>("""{"index":$bad}""") }.exceptionOrNull() is SerializationException)
    }

    check(MeasurementUnit("\uFEFFg").code == "\uFEFFg")
    check(runCatching { MeasurementUnit("g\u00A0") }.isFailure)
    check(MeasurementUnit("é") != MeasurementUnit("e\u0301"))
    check(StandardNutrient.entries.size == 22)

    val query = QueryOptions.Builder().fields(setOf(FoodField.FOOD_TYPE)).fallbackLanguages(emptyList())
        .providerPriorities(mapOf("source_name" to Int.MIN_VALUE)).includeRawData(false).build()
    val queryPacket = Json.parseToJsonElement(wireJson.encodeToString(query))
    check(queryPacket == Json.parseToJsonElement(
        """{"fields":["food_type"],"fallback_languages":[],"provider_priorities":{"source_name":-2147483648},"include_raw_data":false}"""
    ))

    val result = wireJson.decodeFromString<SearchResult>(
        """{"items":[],"provider_results":[{"provider_id":"fixture","outcome":{"status":"partial","retrieved_count":1,
            "total_count":18446744073709551615,"error":{"code":"rate_limit","details":{
            "http_status":429,"retry_after_millis":18446744073709551615}}}}],"total_count":18446744073709551615,
            "has_next_page":true,"is_partial":true}"""
    )
    check(result.isPartial && result.hasNextPage && result.totalCount == maxCount)
    val outcome = result.providerResults.single().outcome as ProviderOutcome.Partial
    check(outcome.error.code == ErrorCode.RATE_LIMIT && outcome.error.details == ErrorDetails(429, maxCount))

    val batch = BatchItem("fixture", BatchItemOutcome.Failed(SDKError(
        ErrorCode.INVALID_REQUEST, ErrorDetails(invalidRequest = InvalidRequestReason.INVALID_EXTERNAL_ID)
    )))
    val batchPacket = wireJson.encodeToString(batch)
    check(batchPacket.contains("\"status\":\"failed\"") && wireJson.decodeFromString<BatchItem>(batchPacket) == batch)

    // Parity: OpenFoodJson public codecs, negative nutrient rejection, unknown enum fallback, FallbackConfig, SDKException message.
    check(OpenFoodJson.decodeFood(OpenFoodJson.encodeFood(fixture)) == fixture)
    val unknownSet = OpenFoodJson.decodeNutrition(
        """{"sets":[{"basis":"future_basis","nutrients":{"protein":{"value":-0.0,"unit":"g","kind":"future_kind"}}}]}"""
    ).sets.single()
    check(unknownSet.basis == NutritionBasis.UNKNOWN && unknownSet.protein?.kind == NutrientValueKind.UNKNOWN)
    check(java.lang.Double.doubleToRawLongBits(unknownSet.protein!!.value) == java.lang.Double.doubleToRawLongBits(0.0))
    check(runCatching { NutrientAmount(-1.0, MeasurementUnit.GRAM) }.exceptionOrNull() is IllegalArgumentException)
    check(runCatching { OpenFoodJson.decodeNutrition("""{"sets":[{"nutrients":{"protein":{"value":-1,"unit":"g"}}}]}""") }.exceptionOrNull() is SDKException)
    val fallbackOpts = QueryOptions.Builder().fallback(
        FallbackConfig(enabled = true, providers = listOf("usda"), triggers = setOf(FallbackTrigger.TIMEOUT, FallbackTrigger.PROVIDER_UNAVAILABLE), maxAttempts = 2)
    ).build()
    check(OpenFoodJson.decodeQueryOptions(OpenFoodJson.encodeQueryOptions(fallbackOpts)) == fallbackOpts)
    check(SDKException(ErrorCode.INVALID_REQUEST, ErrorDetails(invalidRequest = InvalidRequestReason.EMPTY_QUERY)).message == "OpenFood invalid_request (empty_query)")
    println("PASS OpenFood Kotlin common models")
}
