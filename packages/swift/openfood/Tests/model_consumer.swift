import Foundation
import OpenFood

private struct CheckFailure: Error {
    let message: String
}

private func check(_ condition: Bool, _ message: String) throws {
    if !condition { throw CheckFailure(message: message) }
}

@main
struct ModelConsumer {
    static func main() throws {
        let decoder = JSONDecoder()
        let encoder = JSONEncoder()
        let fixture = URL(fileURLWithPath: CommandLine.arguments[1])
        let food = try decoder.decode(Food.self, from: Data(contentsOf: fixture))
        try check(food.gtin == "00036000291452" && food.identity.externalId == "000123", "food identity")
        try check(food.provenance.retrievedAt == "2026-01-02T03:04:05.125Z", "exact timestamp")
        try check(food.provenance.license == "CC0-1.0", "provenance license")
        try check(food.details.foodType == .branded, "food type")
        try check(food.details.localization?.variants?["fr"]?.name == "Boisson à l’avoine", "localization")

        let nutrition = try require(food.nutrition, "missing nutrition")
        try check(nutrition.sets.count == 3, "distinct source bases")
        let mass = nutrition.sets[0]
        try check(mass.amount == 100 && mass.unit == .gram && mass.basis == .standardAmount, "mass basis")
        try check(mass[.protein]?.value == 0 && mass[.sodium] == nil, "reported zero versus missing")
        let serving = nutrition.sets[2]
        try check(serving["fixture:unmapped"]?.unit == .internationalUnit, "dynamic nutrient lookup")
        try check(serving["fixture:unmapped"]?.kind == .unknown, "missing value kind")
        try check(serving.preparation == .unknown && !serving.providerRecommended, "reference defaults")

        try check(food.details.rawData?.contains("0.00") == true, "exact raw payload")
        try check(food.details.extensions?["fixture"]?["source_grade"] == .string("example"), "dynamic extension key")
        try check(!String(reflecting: food).contains("upstream"), "food debug output redacts raw payload")
        try check(!String(describing: food).contains("upstream"), "food description output redacts raw payload")
        try check(!String(reflecting: food.details).contains("source_grade"), "detail debug output redacts extensions")
        try check(!String(describing: food.details).contains("source_grade"), "detail description output redacts extensions")
        try check(try decoder.decode(Food.self, from: encoder.encode(food)) == food, "food wire round trip")

        let updated = try roundTrip(
            #"{"preparation":{"other":"roasted"},"source":{"index":18446744073709551615},"nutrients":{"salt":null,"sodium":{"value":1.5,"unit":"mg","qualifier":{"other":"trace"}}}}"#,
            as: NutritionSet.self, decoder: decoder, encoder: encoder
        )
        try check(updated.preparation == .other("roasted") && updated.source?.index == .max, "custom preparation and exact index")
        try check(updated[.sodium]?.qualifier == .other("trace") && updated[.salt] == nil, "custom qualifier and null nutrient")
        let extensionValue = try roundTrip(
            #"{"under_score":18446744073709551615,"negative":-9223372036854775808}"#,
            as: JSONValue.self, decoder: decoder, encoder: encoder
        )
        try check(extensionValue == .object(["under_score": .unsigned(.max), "negative": .signed(.min)]), "extension integer precision")
        try check(OpenFood.Unit(rawValue: "\u{feff}g") != nil && OpenFood.Unit(rawValue: "g\u{a0}") == nil, "unit boundary whitespace")
        try check(OpenFood.Unit(rawValue: "\u{e9}") != OpenFood.Unit(rawValue: "e\u{301}"), "preserve exact dynamic unit codes")

        let query = try roundTrip(
            #"{"fields":["food_type"],"fallback_languages":[],"provider_priorities":{"source_name":-2147483648},"include_raw_data":false}"#,
            as: QueryOptions.self, decoder: decoder, encoder: encoder
        )
        try check(query.fields == [.foodType] && query.language == nil && query.fallbackLanguages == [], "inherited and explicit query settings")
        try check(query.providerPriorities == ["source_name": .min] && query.includeRawData == false, "wire query values")
        let search = try decoder.decode(SearchResult.self, from: Data(
            #"{"items":[],"provider_results":[{"provider_id":"fixture","outcome":{"status":"partial","retrieved_count":1,"total_count":18446744073709551615,"error":{"code":"rate_limit","details":{"http_status":429,"retry_after_millis":18446744073709551615}}}}],"total_count":18446744073709551615,"has_next_page":true,"is_partial":true}"#.utf8
        ))
        try check(search.isPartial && search.hasNextPage && search.totalCount == .max, "exact partial search result")
        let error = search.providerResults.first?.outcome.error
        try check(error?.code == .rateLimit && error?.details.retryAfterMillis == .max && error?.details.httpStatus == 429, "redacted structured details")
        let failure = try roundTrip(
            #"{"external_id":"input","outcome":{"status":"failed","error":{"code":"invalid_request","details":{"invalid_request":"invalid_external_id"}}}}"#,
            as: BatchItem.self, decoder: decoder, encoder: encoder
        )
        try check(failure.outcome == .failed(SDKError(.invalidRequest, details: ErrorDetails(invalidRequest: .invalidExternalId))), "typed batch failure")

        let custom = Food(
            identity: FoodIdentity(providerId: "pantry", externalId: "local-oats"), name: "Local oats",
            provenance: Provenance(retrievedAt: "2026-01-01T00:00:00.123456789Z", license: "CC0-1.0"),
            details: FoodDetails(
                brands: ["Fixture"], foodType: .generic,
                nutrition: Nutrition(sets: [NutritionSet(
                    amount: 100, unit: .gram, basis: .standardAmount, preparation: .prepared,
                    source: NutritionSource(name: "fixture", index: .max),
                    nutrients: ["protein": NutrientAmount(value: 0, unit: .gram, kind: .reported, qualifier: .approximate)]
                )]),
                servings: [Serving(id: "dish", amount: 1, unit: .gram, weightG: 100)],
                ingredients: Ingredients(items: ["oats"]), allergens: Allergens(contains: ["oats"]),
                media: [FoodImage(url: "https://example.invalid/oats.png", role: "front")],
                packaging: [Packaging(shape: "box", material: "paper")],
                localization: Localization(language: "en", variants: ["fr": LocalizedFood(name: "Avoine")])
            )
        )
        try check(try decoder.decode(Food.self, from: encoder.encode(custom)) == custom, "host-created provider food")
        print("PASS OpenFood Swift common models")
    }

    private static func require<T>(_ value: T?, _ message: String) throws -> T {
        guard let value else { throw CheckFailure(message: message) }
        return value
    }

    private static func roundTrip<T: Codable & Equatable>(
        _ json: String, as type: T.Type, decoder: JSONDecoder, encoder: JSONEncoder
    ) throws -> T {
        let value = try decoder.decode(type, from: Data(json.utf8))
        try check(try decoder.decode(type, from: encoder.encode(value)) == value, "model wire round trip")
        return value
    }
}
