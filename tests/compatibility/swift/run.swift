import Foundation
import OpenFood
import OpenFoodOff
import OpenFoodUsda

private struct CheckFailure: Error {
    let message: String
}

private func check(_ condition: Bool, _ message: String) throws {
    if !condition {
        FileHandle.standardError.write(Data("Swift compatibility assertion failed: \(message)\n".utf8))
        throw CheckFailure(message: message)
    }
}

@main
struct CompatibilityRunner {
    static func main() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let base = env["OPENFOOD_COMPAT_BASE_URL"] else {
            throw CheckFailure(message: "missing OPENFOOD_COMPAT_BASE_URL")
        }
        let expectedPath = env["OPENFOOD_COMPAT_EXPECTED"] ?? "tests/compatibility/expected.json"
        let expectedData = try Data(contentsOf: URL(fileURLWithPath: expectedPath))
        let exp = try JSONSerialization.jsonObject(with: expectedData) as! [String: Any]

        let commonFixturePath = exp["common_food_fixture"] as! String
        let commonFood = try JSONDecoder().decode(
            Food.self,
            from: Data(contentsOf: URL(fileURLWithPath: commonFixturePath))
        )
        try check(commonFood.name == (exp["common_food_name"] as! String), "common/food.json name")
        try check(commonFood.gtin == (exp["common_food_gtin"] as! String), "common/food.json gtin")

        let offBarcode = exp["off_barcode"] as! String
        let clientConfig = ClientConfiguration(
            resilience: ResiliencePolicy(timeout: .seconds(10), retry: RetryPolicy(maxRetries: 0)),
            logLevel: LogLevel.none
        )
        let client = try OpenFoodClient(configuration: clientConfig)
        try OpenFoodFacts(
            userAgent: "OpenFood Compatibility/0.1 (contact@example.invalid)",
            endpoints: OpenFoodFacts.Endpoints(
                productBase: URL(string: "\(base)/off")!,
                searchBase: URL(string: "\(base)/off")!
            )
        ).register(with: client)
        try USDAProvider(proxyBaseURL: URL(string: "\(base)/usda/fdc/v1")!).register(with: client)

        do {
            let offLookup = try await client.getByBarcode(
                offBarcode,
                options: QueryOptions(providers: ["off"], profile: .nutrition)
            )
            let offFood = offLookup.items[0].primary
            try check(offFood.identity.providerId == "off", "OFF provider id")
            try check(offFood.name == (exp["off_name"] as! String), "OFF product name")
            try check(offFood.provenance.license == (exp["off_license"] as! String), "OFF license")
            let offPer100g = offFood.nutrition?.per100g
            try check(offPer100g?.basis == .standardAmount, "OFF per100g basis")
            try check(offPer100g?.protein?.value == (exp["off_protein_g"] as! Double), "OFF protein")
            try check(offPer100g?.energyKcal?.value == (exp["off_energy_kcal"] as! Double), "OFF energy kcal")
            try check(offPer100g?.energyKj?.value == (exp["off_energy_kj"] as! Double), "OFF energy kJ")

            let usdaLookup = try await client.getById(
                providerId: "usda",
                externalId: exp["usda_id"] as! String,
                options: QueryOptions(profile: .nutrition)
            )
            let usdaFood = usdaLookup.items[0].primary
            try check(usdaFood.identity.providerId == "usda", "USDA provider id")
            try check(usdaFood.name == (exp["usda_name"] as! String), "USDA food name")
            try check(usdaFood.provenance.license == (exp["usda_license"] as! String), "USDA license")
            let usdaSet = usdaFood.nutrition?.per100g
            try check(usdaSet?.protein?.value == (exp["usda_protein_g"] as! Double), "USDA protein")
            try check(usdaSet?.fat == nil && usdaSet?.energyKcal == nil, "USDA missing fat/kcal")
            try check(
                usdaSet?.energyAtwaterGeneral?.value == (exp["usda_energy_atwater_general"] as! Double),
                "USDA Atwater general"
            )
            try check(
                usdaSet?.energyAtwaterSpecific?.value == (exp["usda_energy_atwater_specific"] as! Double),
                "USDA Atwater specific"
            )

            let batch = try await client.getBatch(providerId: "usda", externalIds: [exp["usda_batch_id"] as! String])
            guard case .found(let found) = batch.items[0].outcome else {
                throw CheckFailure(message: "USDA batch item missing")
            }
            try check(found.name == (exp["usda_batch_name"] as! String), "USDA batch name")

            let page = try await client.search(exp["search_query"] as! String, options: QueryOptions(pageSize: 5))
            try check(page.result.items.count >= 2, "multi-provider search count")
            try check(
                page.result.providerResults.allSatisfy {
                    if case .failed = $0.outcome { return false }
                    return true
                },
                "multi-provider search has no failed providers"
            )
            let providersSeen = Set(page.result.items.map(\.primary.identity.providerId))
            try check(providersSeen.isSuperset(of: ["off", "usda"]), "multi-provider search includes off and usda")
        } catch {
            await client.close()
            throw error
        }
        await client.close()

        let errCases: [(String, ErrorCode, UInt64?)] = [
            ("err-429", .rateLimit, 5000),
            ("err-503", .providerUnavailable, nil),
            ("err-parse", .parse, nil),
        ]
        for (prefix, expectedCode, expectedRetry) in errCases {
            let errClient = try OpenFoodClient(configuration: clientConfig)
            try OpenFoodFacts(
                userAgent: "OpenFood Compatibility/0.1 (contact@example.invalid)",
                endpoints: OpenFoodFacts.Endpoints(
                    productBase: URL(string: "\(base)/\(prefix)")!,
                    searchBase: URL(string: "\(base)/\(prefix)")!
                )
            ).register(with: errClient)
            let res = try await errClient.getByBarcode(offBarcode)
            let err = res.providerResults[0].outcome.error
            try check(err?.code == expectedCode, "error code for \(prefix)")
            try check(err?.details.retryAfterMillis == expectedRetry, "retryAfterMillis for \(prefix)")
            await errClient.close()
        }

        print("PASS Swift compatibility runner")
    }
}
