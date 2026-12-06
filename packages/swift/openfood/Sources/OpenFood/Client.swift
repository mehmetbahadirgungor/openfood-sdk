import Foundation
import OpenFoodBridge

public enum ClientLifecycle: String, Sendable {
    case created, active, closing, closed, unknown
}

/// A page and its continuation on the originating client.
public struct SearchPage: Sendable {
    public let result: SearchResult
    private let native: BridgePage?

    init(_ native: BridgePage) throws {
        let decoded = try BridgeCodec.call { try BridgeCodec.decode(SearchResult.self, native.resultJson()) }
        self.result = decoded
        self.native = decoded.hasNextPage ? native : nil
    }

    public func nextPage() async throws -> SearchPage? {
        guard let native else { return nil }
        return try await BridgeCodec.cancellable { cancellation in
            try await native.nextPage(cancellation: cancellation).map(SearchPage.init)
        }
    }
}

/// A client owns its registrations until they are removed or the client closes.
public final class OpenFoodClient: Sendable {
    private let native: BridgeClient

    public init(configuration: ClientConfiguration? = nil, providers: [any FoodProvider] = [], ranker: Ranker? = nil) throws {
        let settings = try configuration.map(BridgeCodec.encode)
        native = try BridgeCodec.call {
            try BridgeClient(configuration: settings, ranker: ranker.map(RankerCallback.init))
        }
        var registered: [String] = []
        do {
            for provider in providers {
                try register(provider)
                registered.append(provider.id)
            }
        } catch {
            for id in registered.reversed() {
                try? removeProvider(id: id)
            }
            throw error
        }
    }

    public var lifecycle: ClientLifecycle { ClientLifecycle(rawValue: native.lifecycle()) ?? .unknown }

    /// Cancels outstanding client operations and releases registered providers.
    public func close() async { await native.shutdown() }

    /// Registers a provider that implements its capabilities in Swift.
    public func register(_ provider: any FoodProvider, policy: ProviderPolicy = ProviderPolicy()) throws {
        let capabilities = try BridgeCodec.encode(provider.capabilities)
        let policy = try BridgeCodec.encode(HostPolicy(policy: policy, limits: provider.limits))
        try BridgeCodec.call {
            try native.registerHost(id: provider.id, capabilities: capabilities, callback: ProviderCallback(provider), policy: policy)
        }
    }

    /// Registers an installed provider library from a package trusted by the application.
    public func registerNativeProvider(
        id: String, libraryURL: URL, configuration: some Encodable, policy: ProviderPolicy? = nil
    ) throws {
        guard libraryURL.isFileURL else { throw SDKError(.invalidRequest) }
        let settings = try BridgeCodec.encode(configuration)
        let policy = try policy.map(BridgeCodec.encode)
        try BridgeCodec.call {
            try native.registerNative(id: id, path: libraryURL.path, configuration: settings, policy: policy)
        }
    }

    public func removeProvider(id: String) throws {
        try BridgeCodec.call { try native.removeProvider(id: id) }
    }

    public func enableProvider(id: String) throws {
        try BridgeCodec.call { try native.enableProvider(id: id) }
    }

    public func disableProvider(id: String) throws {
        try BridgeCodec.call { try native.disableProvider(id: id) }
    }

    public func setProviderPriority(id: String, priority: Int32) throws {
        try BridgeCodec.call { try native.setProviderPriority(id: id, priority: priority) }
    }

    public func providers() throws -> [ProviderInfo] {
        try BridgeCodec.call { try BridgeCodec.decode([ProviderInfo].self, native.providersJson()) }
    }

    public func provider(id: String) throws -> ProviderInfo? {
        try BridgeCodec.call {
            try native.getProviderJson(id: id).map { try BridgeCodec.decode(ProviderInfo.self, $0) }
        }
    }

    public func clearCache() throws { try BridgeCodec.call { try native.clearCache() } }

    public func search(_ query: String, options: QueryOptions? = nil) async throws -> SearchPage {
        let options = try options.map(BridgeCodec.encode)
        return try await BridgeCodec.cancellable { cancellation in
            try await SearchPage(native.search(query: query, queryOptions: options, cancellation: cancellation))
        }
    }

    public func getByBarcode(_ gtin: String, options: QueryOptions? = nil) async throws -> LookupResult {
        let options = try options.map(BridgeCodec.encode)
        return try await BridgeCodec.cancellable { cancellation in
            let data = try await native.getByBarcode(barcode: gtin, queryOptions: options, cancellation: cancellation)
            return try BridgeCodec.decode(LookupResult.self, data)
        }
    }

    public func getById(providerId: String, externalId: String, options: QueryOptions? = nil) async throws -> LookupResult {
        let options = try options.map(BridgeCodec.encode)
        return try await BridgeCodec.cancellable { cancellation in
            let data = try await native.getById(
                providerId: providerId, externalId: externalId, queryOptions: options, cancellation: cancellation
            )
            return try BridgeCodec.decode(LookupResult.self, data)
        }
    }

    public func getBatch(providerId: String, externalIds: [String], options: QueryOptions? = nil) async throws -> BatchResult {
        let options = try options.map(BridgeCodec.encode)
        return try await BridgeCodec.cancellable { cancellation in
            let data = try await native.getBatch(
                providerId: providerId, externalIds: externalIds, queryOptions: options, cancellation: cancellation
            )
            return try BridgeCodec.decode(BatchResult.self, data)
        }
    }
}

private struct HostPolicy: Encodable {
    let policy: ProviderPolicy
    let limits: HostProviderLimits

    private enum CodingKeys: String, CodingKey {
        case maxCacheTtl = "max_cache_ttl"
        case quota
    }

    func encode(to encoder: Encoder) throws {
        try policy.encode(to: encoder)
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encodeIfPresent(limits.maxCacheTtl, forKey: .maxCacheTtl)
        try values.encodeIfPresent(limits.quota, forKey: .quota)
    }
}

public extension Food {
    /// Validates and normalizes this record using the shared Rust model.
    func normalized() throws -> Food {
        let json = try BridgeCodec.encode(self)
        return try BridgeCodec.call { try BridgeCodec.decode(Food.self, normalizeFoodJson(food: json)) }
    }
}

public extension Unit {
    func convert(_ value: Double, to target: Self) throws -> Double {
        try BridgeCodec.call { try convertUnit(amount: value, source: rawValue, target: target.rawValue) }
    }
}

public extension Nutrition {
    func calculate(amount: Double, unit: Unit) throws -> NutritionSet {
        let json = try BridgeCodec.encode(self)
        return try BridgeCodec.call {
            try BridgeCodec.decode(NutritionSet.self, calculateNutrition(nutrition: json, amount: amount, unit: unit.rawValue))
        }
    }
}
