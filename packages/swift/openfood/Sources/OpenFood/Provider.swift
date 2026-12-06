import OpenFoodBridge

public struct FilterCapabilities: Codable, Equatable, Sendable {
    public var brand: Bool
    public var category: Bool
    public var country: Bool

    public init(brand: Bool = false, category: Bool = false, country: Bool = false) {
        self.brand = brand
        self.category = category
        self.country = country
    }
}

public struct LocalizationCapabilities: Codable, Equatable, Sendable {
    public var language: Bool
    public var country: Bool

    public init(language: Bool = false, country: Bool = false) {
        self.language = language
        self.country = country
    }
}

public struct ProviderRestrictions: Codable, Equatable, Sendable {
    public var allowCaching: Bool
    public var allowRawData: Bool
    public var allowExtensions: Bool

    public init(allowCaching: Bool = false, allowRawData: Bool = false, allowExtensions: Bool = false) {
        self.allowCaching = allowCaching
        self.allowRawData = allowRawData
        self.allowExtensions = allowExtensions
    }

    private enum CodingKeys: String, CodingKey {
        case allowCaching = "allow_caching"
        case allowRawData = "allow_raw_data"
        case allowExtensions = "allow_extensions"
    }
}

public struct ProviderCapabilities: Codable, Equatable, Sendable {
    public var textSearch: Bool
    public var barcodeLookup: Bool
    public var idLookup: Bool
    public var batchLookup: Bool
    public var pagination: Bool
    public var upstreamFieldSelection: Bool
    public var filters: FilterCapabilities
    public var localization: LocalizationCapabilities
    public var maxPageSize: UInt32?
    public var maxBatchSize: UInt32?
    public var restrictions: ProviderRestrictions

    public init(
        textSearch: Bool = false, barcodeLookup: Bool = false, idLookup: Bool = false,
        batchLookup: Bool = false, pagination: Bool = false, upstreamFieldSelection: Bool = false,
        filters: FilterCapabilities = FilterCapabilities(), localization: LocalizationCapabilities = LocalizationCapabilities(),
        maxPageSize: UInt32? = nil, maxBatchSize: UInt32? = nil,
        restrictions: ProviderRestrictions = ProviderRestrictions()
    ) {
        self.textSearch = textSearch
        self.barcodeLookup = barcodeLookup
        self.idLookup = idLookup
        self.batchLookup = batchLookup
        self.pagination = pagination
        self.upstreamFieldSelection = upstreamFieldSelection
        self.filters = filters
        self.localization = localization
        self.maxPageSize = maxPageSize
        self.maxBatchSize = maxBatchSize
        self.restrictions = restrictions
    }

    private enum CodingKeys: String, CodingKey {
        case filters, localization, restrictions
        case textSearch = "text_search"
        case barcodeLookup = "barcode_lookup"
        case idLookup = "id_lookup"
        case batchLookup = "batch_lookup"
        case upstreamFieldSelection = "upstream_field_selection"
        case pagination
        case maxPageSize = "max_page_size"
        case maxBatchSize = "max_batch_size"
    }
}

public enum ProviderStatus: String, Decodable, Sendable {
    case unknown, available, unavailable
    case rateLimited = "rate_limited"
}

public struct ProviderInfo: Decodable, Equatable, Sendable {
    public let id: String
    public let enabled: Bool
    public let priority: Int32
    public let capabilities: ProviderCapabilities
    public let status: ProviderStatus
}

public struct FoodProjection: Decodable, Equatable, Sendable {
    public let profile: DataProfile
    public let fields: Set<FoodField>?
    public let nutrients: Set<String>?
    public let includeExtensions: Bool
    public let includeRawData: Bool

    private enum CodingKeys: String, CodingKey {
        case profile, fields, nutrients
        case includeExtensions = "include_extensions"
        case includeRawData = "include_raw_data"
    }
}

/// A cancellation signal scoped to one callback invocation.
public struct RequestCancellation: Sendable {
    let native: Cancellation

    public var isCancelled: Bool { Task.isCancelled || native.isCancelled() }

    public func checkCancellation() throws {
        if isCancelled { throw SDKError(.cancelled) }
    }

    public func waitForCancellation() async { await native.whenCancelled() }
}

public struct ProviderContext: Sendable {
    public let projection: FoodProjection
    public let language: String?
    public let country: String?
    public let languageFallback: LanguageFallback
    public let fallbackLanguages: [String]
    public let cancellation: RequestCancellation
}

public struct ProviderSearchRequest: Sendable {
    public let query: String
    public let pageSize: UInt32
    public let cursor: String?
    public let filters: SearchFilters
}

public struct ProviderSearchPage: Sendable {
    public let foods: [Food]
    public let totalCount: UInt64?
    public let nextCursor: String?
    public let partialError: SDKError?

    public init(foods: [Food], totalCount: UInt64? = nil, nextCursor: String? = nil, partialError: SDKError? = nil) {
        self.foods = foods
        self.totalCount = totalCount
        self.nextCursor = nextCursor
        self.partialError = partialError
    }
}

public struct ProviderBarcodeResult: Sendable {
    public let foods: [Food]
    public let partialError: SDKError?

    public init(foods: [Food], partialError: SDKError? = nil) {
        self.foods = foods
        self.partialError = partialError
    }
}

/// A provider may be called concurrently. Implement the operations declared in its capabilities.
public protocol FoodProvider: Sendable {
    var id: String { get }
    var capabilities: ProviderCapabilities { get }
    var limits: HostProviderLimits { get }

    func search(_ request: ProviderSearchRequest, context: ProviderContext) async throws -> ProviderSearchPage
    func getByBarcode(_ gtin: String, context: ProviderContext) async throws -> ProviderBarcodeResult
    func getById(_ externalId: String, context: ProviderContext) async throws -> Food?
    func getBatch(_ externalIds: [String], context: ProviderContext) async throws -> [BatchItem]
}

public extension FoodProvider {
    var limits: HostProviderLimits { HostProviderLimits() }

    func search(_ request: ProviderSearchRequest, context: ProviderContext) async throws -> ProviderSearchPage {
        throw SDKError(.unsupportedOperation)
    }

    func getByBarcode(_ gtin: String, context: ProviderContext) async throws -> ProviderBarcodeResult {
        throw SDKError(.unsupportedOperation)
    }

    func getById(_ externalId: String, context: ProviderContext) async throws -> Food? {
        throw SDKError(.unsupportedOperation)
    }

    func getBatch(_ externalIds: [String], context: ProviderContext) async throws -> [BatchItem] {
        throw SDKError(.unsupportedOperation)
    }
}

public struct RankingCandidate: Decodable, Sendable {
    public let food: Food
    public let priority: Int32
}

/// Supply one score per candidate, in the same order. Higher scores rank first.
public typealias Ranker = @Sendable ([RankingCandidate], String, RequestCancellation) async throws -> [Int64]
