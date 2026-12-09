import Foundation
import OpenFood

private struct CheckFailure: Error {
    let message: String
}

private func check(_ condition: Bool, _ message: String) throws {
    if !condition {
        FileHandle.standardError.write(Data("Swift fixture assertion failed: \(message)\n".utf8))
        throw CheckFailure(message: message)
    }
}

private actor Signal {
    private var fired = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if !fired { await withCheckedContinuation { waiting.append($0) } }
    }

    func send() {
        fired = true
        for continuation in waiting { continuation.resume() }
        waiting.removeAll()
    }
}

private actor Counter {
    private(set) var value = 0
    func increment() { value += 1 }
}

private final class WeakPantry {
    weak var provider: Pantry?
    init(_ provider: Pantry?) { self.provider = provider }
}

private final class Pantry: FoodProvider {
    let id = "pantry"
    let capabilities = ProviderCapabilities(
        textSearch: true, barcodeLookup: true, idLookup: true, batchLookup: true, pagination: true,
        filters: FilterCapabilities(brand: true), localization: LocalizationCapabilities(language: true),
        restrictions: ProviderRestrictions(allowCaching: true)
    )
    let limits = HostProviderLimits(maxCacheTtl: .seconds(30))
    let fixture: Food
    let started = Signal()
    let release = Signal()
    let stopped = Signal()
    let searches = Counter()

    init(_ fixture: Food) { self.fixture = fixture }

    func search(_ request: ProviderSearchRequest, context: ProviderContext) async throws -> ProviderSearchPage {
        await searches.increment()
        switch request.query {
        case "cancel":
            await started.send()
            await context.cancellation.waitForCancellation()
            await stopped.send()
            try context.cancellation.checkCancellation()
            throw CheckFailure(message: "provider cancellation was not signalled")
        case "remove":
            await started.send()
            await release.wait()
            return ProviderSearchPage(foods: [record("retained")])
        case "private failure": throw CheckFailure(message: "private upstream token")
        case "partial":
            return ProviderSearchPage(foods: [record("usable")], partialError: SDKError(.timeout))
        case "rank":
            return ProviderSearchPage(foods: [record("ordinary"), record("preferred")])
        case "pages":
            try check(request.pageSize == 1 && request.filters.brand == "Example", "resolved provider request")
            try check(context.projection.profile == .nutrition && context.fallbackLanguages == ["en"], "resolved provider options")
            return ProviderSearchPage(
                foods: [record(request.cursor ?? "first")], totalCount: .max,
                nextCursor: request.cursor == nil ? "second" : nil
            )
        default: return ProviderSearchPage(foods: [record("default")])
        }
    }

    func getByBarcode(_ gtin: String, context: ProviderContext) async throws -> ProviderBarcodeResult {
        try check(gtin == fixture.gtin, "canonical barcode callback")
        return ProviderBarcodeResult(foods: [record("barcode", gtin: gtin)])
    }

    func getById(_ externalId: String, context: ProviderContext) async throws -> Food? {
        externalId == "missing" ? nil : record(externalId)
    }

    func getBatch(_ externalIds: [String], context: ProviderContext) async throws -> [BatchItem] {
        externalIds.map { id in
            switch id {
            case "missing": return BatchItem(externalId: id, outcome: .notFound)
            case "failure": return BatchItem(externalId: id, outcome: .failed(SDKError(.parse)))
            default: return BatchItem(externalId: id, outcome: .found(record(id)))
            }
        }
    }

    private func record(_ id: String, gtin: String? = nil) -> Food {
        Food(identity: FoodIdentity(providerId: self.id, externalId: id, gtin: gtin), name: fixture.name,
             provenance: fixture.provenance, details: fixture.details)
    }
}

@main
struct ClientConsumer {
    static func main() async throws {
        guard let fixturePath = ProcessInfo.processInfo.environment["OPENFOOD_FIXTURE_PATH"]
            ?? CommandLine.arguments.dropFirst().first else {
            throw CheckFailure(message: "missing food fixture path")
        }
        let file = URL(fileURLWithPath: fixturePath)
        let fixture = try JSONDecoder().decode(Food.self, from: Data(contentsOf: file))
        try testUtilities(fixture)
        try await testClient(fixture)
        try await testProviderRemoval(fixture)
        try await testCancellation(fixture, closeClient: false)
        try await testCancellation(fixture, closeClient: true)
        try await testFallbackAndPolicyInheritance(fixture)
        print("PASS OpenFood typed Swift client and custom provider")
    }

    private static func testUtilities(_ fixture: Food) throws {
        try check(try OpenFood.Unit.kilogram.convert(2, to: .gram) == 2_000, "Rust unit conversion")
        try check(try fixture.normalized() == fixture, "Rust normalization round trip")
        let derived = try fixture.nutrition?.calculate(amount: 200, unit: .gram)
        try check(derived?[.protein]?.value == 0 && derived?[.sodium] == nil, "calculated zero and missing values")
        try check(derived?[.calcium]?.value == 16 && derived?[.calcium]?.kind == .sdkCalculated, "Rust nutrition scaling")
        do {
            _ = try OpenFood.Unit.liter.convert(1, to: .gram)
            throw CheckFailure(message: "incompatible conversion succeeded")
        } catch let failure as SDKError {
            try check(failure.code == .unsupportedOperation, "typed unit error")
        }
    }

    private static func testClient(_ fixture: Food) async throws {
        let pantry = Pantry(fixture)
        let client = try OpenFoodClient(configuration: ClientConfiguration(
            defaults: QueryOptions(profile: .nutrition, fallbackLanguages: ["en"]),
            maxConcurrentProviders: 2, cache: CachePolicy(enabled: true, maxEntries: 8, ttl: .seconds(45)),
            resilience: ResiliencePolicy(timeout: .seconds(2), retry: RetryPolicy(maxRetries: 0))
        )) { candidates, query, cancellation in
            try check(query == "rank" && !cancellation.isCancelled, "typed ranker context")
            return candidates.map { $0.food.identity.externalId == "preferred" ? .max : .min }
        }
        try check(client.lifecycle == .created, "created state")
        try client.register(pantry, policy: ProviderPolicy(priority: -3, cacheTtl: .seconds(60)))
        try check(try client.provider(id: "pantry")?.priority == -3, "provider priority")
        try client.setProviderPriority(id: "pantry", priority: .min)
        try client.disableProvider(id: "pantry")
        try check(try client.providers().first?.enabled == false, "disabled provider")
        try client.enableProvider(id: "pantry")
        try check(try client.providers().first?.priority == .min, "exact priority")

        let options = QueryOptions(
            includeRawData: true, pageSize: 1, filters: SearchFilters(brand: "Example"), deduplicate: false
        )
        let first = try await client.search("pages", options: options)
        try check(first.result.totalCount == .max && first.result.hasNextPage, "exact count and continuation")
        try check(first.result.items.first?.primary.nutrition?.sets.first?[.protein]?.value == 0, "typed food through callback")
        try check(first.result.items.first?.primary.details.rawData == nil, "provider payload restrictions")
        guard let next = try await first.nextPage() else { throw CheckFailure(message: "second page missing") }
        try check(next.result.items.first?.primary.identity.externalId == "second", "opaque cursor propagation")
        try check(try await next.nextPage() == nil, "exhausted search")

        let ranked = try await client.search("rank", options: QueryOptions(ranking: .custom))
        try check(ranked.result.items.map { $0.primary.identity.externalId } == ["preferred", "ordinary"], "exact signed custom scores")
        let partial = try await client.search("partial")
        try check(partial.result.isPartial && partial.result.providerResults.first?.outcome.error?.code == .timeout, "partial search")
        let redacted = try await client.search("private failure")
        try check(redacted.result.providerResults.first?.outcome.error == SDKError(.parse), "foreign error redaction")

        let barcode = try await client.getByBarcode("036000291452")
        try check(barcode.items.first?.primary.gtin == fixture.gtin, "barcode result")
        let missing = try await client.getById(providerId: "pantry", externalId: "missing")
        try check(missing.items.isEmpty && missing.providerResults.first?.outcome.error == nil, "missing ID success")
        let ids = ["first", "missing", "failure", "first"]
        let batch = try await client.getBatch(providerId: "pantry", externalIds: ids)
        try check(batch.items.map(\.externalId) == ids && batch.isPartial, "batch input order, duplicates and partial status")
        try check(batch.items[1].outcome == .notFound && batch.items[2].outcome == .failed(SDKError(.parse)), "distinct batch outcomes")

        let calls = await pantry.searches.value
        _ = try await client.search("cache test")
        _ = try await client.search("cache test")
        try check(await pantry.searches.value == calls + 1, "per-client cache")
        try client.clearCache()
        _ = try await client.search("cache test")
        try check(await pantry.searches.value == calls + 2, "cache invalidation")
        await client.close()
        try check(client.lifecycle == .closed, "closed state")
        do {
            _ = try await client.search("closed")
            throw CheckFailure(message: "closed search succeeded")
        } catch let failure as SDKError {
            try check(failure.code == .clientClosed, "typed closed state")
        }
    }

    private static func testProviderRemoval(_ fixture: Food) async throws {
        let client = try OpenFoodClient()
        var pantry: Pantry? = Pantry(fixture)
        guard let started = pantry?.started, let release = pantry?.release else {
            throw CheckFailure(message: "missing test provider")
        }
        let removed = WeakPantry(pantry)
        if let pantry { try client.register(pantry) }
        pantry = nil
        let pending = Task { try await client.search("remove") }
        await started.wait()
        try client.removeProvider(id: "pantry")
        try check(try client.providers().isEmpty, "removal applies to new work")
        try check(removed.provider != nil, "admitted callback retains removed provider")
        try client.register(Pantry(fixture))
        await release.send()
        let result = try await pending.value.result
        try check(result.items.first?.primary.identity.externalId == "retained", "admitted callback survives replacement")
        await client.close()
        let deadline = ContinuousClock.now + .seconds(2)
        while removed.provider != nil && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        try check(removed.provider == nil, "obsolete callback releases its provider")
    }

    private static func testCancellation(_ fixture: Food, closeClient: Bool) async throws {
        let pantry = Pantry(fixture)
        let client = try OpenFoodClient()
        try client.register(pantry)
        let pending = Task { try await client.search("cancel") }
        await pantry.started.wait()
        if closeClient {
            await client.close()
        } else {
            pending.cancel()
        }
        do {
            _ = try await pending.value
            throw CheckFailure(message: "cancelled operation succeeded")
        } catch let failure as SDKError {
            try check(failure.code == .cancelled, "typed task cancellation")
        }
        await pantry.stopped.wait()
        await client.close()
    }

    private final class FailingPrimary: FoodProvider {
        let id = "primary"
        let capabilities = ProviderCapabilities(barcodeLookup: true, idLookup: true)
        private let fixture: Food
        init(_ fixture: Food) { self.fixture = fixture }

        func getByBarcode(_ gtin: String, context: ProviderContext) async throws -> ProviderBarcodeResult {
            throw SDKError(.providerUnavailable)
        }

        func getById(_ externalId: String, context: ProviderContext) async throws -> Food? {
            Food(identity: FoodIdentity(providerId: id, externalId: externalId), name: fixture.name, provenance: fixture.provenance)
        }
    }

    private static func testFallbackAndPolicyInheritance(_ fixture: Food) async throws {
        // Constructor providers convenience + duplicate rollback.
        let pantry = Pantry(fixture)
        do {
            _ = try OpenFoodClient(providers: [pantry, Pantry(fixture)])
            throw CheckFailure(message: "duplicate constructor providers should fail")
        } catch let failure as SDKError {
            try check(failure.code == .invalidRequest && failure.details.invalidRequest == .duplicateProvider, "constructor duplicate rollback error")
            try check(failure.description.contains("duplicate_provider"), "error description includes reason")
        }

        let primary = FailingPrimary(fixture)
        let client = try OpenFoodClient(
            configuration: ClientConfiguration(
                resilience: ResiliencePolicy(
                    retry: RetryPolicy(maxRetries: 0),
                    rateLimit: RequestQuota(maxAttempts: 1, window: .seconds(60))
                )
            ),
            providers: [pantry]
        )
        try client.register(primary, policy: ProviderPolicy(resilience: ResiliencePolicy(timeout: .seconds(1))))
        let lookup = try await client.getByBarcode(
            "036000291452",
            options: QueryOptions(
                providers: ["primary"],
                fallback: FallbackConfig(enabled: true, providers: ["pantry"], triggers: [.providerUnavailable], maxAttempts: 1)
            )
        )
        try check(lookup.items.first?.primary.identity.providerId == "pantry", "Swift FR-028 sequential fallback")
        // Second call to primary inherits client's 1/60s rateLimit.
        let limited = try await client.getById(providerId: "primary", externalId: "x")
        try check(limited.providerResults.first?.outcome.error?.code == .rateLimit, "Swift inherited client rateLimit")
        await client.close()
    }
}
