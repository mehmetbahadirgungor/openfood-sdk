public enum DataProfile: String, Codable, Sendable {
    case basic, nutrition, product, full, custom
}

public enum FoodField: String, Codable, Sendable {
    case brands, description, manufacturer
    case foodType = "food_type"
    case categories, tags, nutrition, servings, ingredients, allergens, additives, media, packaging, localization
}

public enum RankingStrategy: String, Codable, Sendable {
    case `default`
    case providerPriority = "provider_priority"
    case relevance
    case dataCompleteness = "data_completeness"
    case custom, none
}

public enum LanguageFallback: String, Codable, Sendable {
    case original, none
}

public struct SearchFilters: Codable, Equatable, Sendable {
    public var brand: String?
    public var category: String?
    public var country: String?

    public init(brand: String? = nil, category: String? = nil, country: String? = nil) {
        self.brand = brand
        self.category = category
        self.country = country
    }
}

/// Per-request settings. Unspecified values inherit client and provider defaults.
public struct QueryOptions: Codable, Equatable, Sendable {
    public var providers: [String]?
    public var profile: DataProfile?
    public var fields: Set<FoodField>?
    public var nutrients: Set<String>?
    public var includeExtensions: Bool?
    public var includeRawData: Bool?
    public var pageSize: UInt32?
    public var language: String?
    public var languageFallback: LanguageFallback?
    public var fallbackLanguages: [String]?
    public var country: String?
    public var filters: SearchFilters?
    public var ranking: RankingStrategy?
    public var providerPriorities: [String: Int32]?
    public var deduplicate: Bool?
    public var bypassCache: Bool?

    public init(
        providers: [String]? = nil, profile: DataProfile? = nil, fields: Set<FoodField>? = nil,
        nutrients: Set<String>? = nil, includeExtensions: Bool? = nil, includeRawData: Bool? = nil,
        pageSize: UInt32? = nil, language: String? = nil, languageFallback: LanguageFallback? = nil,
        fallbackLanguages: [String]? = nil, country: String? = nil, filters: SearchFilters? = nil,
        ranking: RankingStrategy? = nil, providerPriorities: [String: Int32]? = nil,
        deduplicate: Bool? = nil, bypassCache: Bool? = nil
    ) {
        self.providers = providers
        self.profile = profile
        self.fields = fields
        self.nutrients = nutrients
        self.includeExtensions = includeExtensions
        self.includeRawData = includeRawData
        self.pageSize = pageSize
        self.language = language
        self.languageFallback = languageFallback
        self.fallbackLanguages = fallbackLanguages
        self.country = country
        self.filters = filters
        self.ranking = ranking
        self.providerPriorities = providerPriorities
        self.deduplicate = deduplicate
        self.bypassCache = bypassCache
    }

    private enum CodingKeys: String, CodingKey {
        case providers, profile, fields, nutrients, language, country, filters, ranking, deduplicate
        case includeExtensions = "include_extensions"
        case includeRawData = "include_raw_data"
        case pageSize = "page_size"
        case languageFallback = "language_fallback"
        case fallbackLanguages = "fallback_languages"
        case providerPriorities = "provider_priorities"
        case bypassCache = "bypass_cache"
    }
}
