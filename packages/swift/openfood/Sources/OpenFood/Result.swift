public struct FoodGroup: Decodable, Equatable, Sendable {
    public let primary: Food
    public let alternatives: [Food]

    private enum CodingKeys: String, CodingKey { case primary, alternatives }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        primary = try values.decode(Food.self, forKey: .primary)
        alternatives = try values.decodeIfPresent([Food].self, forKey: .alternatives) ?? []
    }
}

public enum ProviderOutcome: Decodable, Equatable, Sendable {
    case success(retrievedCount: UInt32, totalCount: UInt64?)
    case partial(retrievedCount: UInt32, totalCount: UInt64?, error: SDKError)
    case failed(SDKError)

    public var error: SDKError? {
        switch self {
        case .success: return nil
        case .partial(_, _, let error), .failed(let error): return error
        }
    }

    private enum Status: String, Decodable { case success, partial, failed }
    private enum CodingKeys: String, CodingKey {
        case status, error
        case retrievedCount = "retrieved_count"
        case totalCount = "total_count"
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        switch try values.decode(Status.self, forKey: .status) {
        case .success:
            self = .success(
                retrievedCount: try values.decode(UInt32.self, forKey: .retrievedCount),
                totalCount: try values.decodeIfPresent(UInt64.self, forKey: .totalCount)
            )
        case .partial:
            self = .partial(
                retrievedCount: try values.decode(UInt32.self, forKey: .retrievedCount),
                totalCount: try values.decodeIfPresent(UInt64.self, forKey: .totalCount),
                error: try values.decode(SDKError.self, forKey: .error)
            )
        case .failed: self = .failed(try values.decode(SDKError.self, forKey: .error))
        }
    }
}

public struct ProviderResult: Decodable, Equatable, Sendable {
    public let providerId: String
    public let outcome: ProviderOutcome

    private enum CodingKeys: String, CodingKey {
        case providerId = "provider_id"
        case outcome
    }
}

public struct SearchResult: Decodable, Equatable, Sendable {
    public let items: [FoodGroup]
    public let providerResults: [ProviderResult]
    public let totalCount: UInt64?
    public let hasNextPage: Bool
    public let isPartial: Bool

    private enum CodingKeys: String, CodingKey {
        case items
        case providerResults = "provider_results"
        case totalCount = "total_count"
        case hasNextPage = "has_next_page"
        case isPartial = "is_partial"
    }
}

public struct LookupResult: Decodable, Equatable, Sendable {
    public let items: [FoodGroup]
    public let providerResults: [ProviderResult]
    public let isPartial: Bool

    private enum CodingKeys: String, CodingKey {
        case items
        case providerResults = "provider_results"
        case isPartial = "is_partial"
    }
}

public enum BatchItemOutcome: Codable, Equatable, Sendable {
    case found(Food)
    case notFound
    case failed(SDKError)

    private enum Status: String, Codable {
        case found
        case notFound = "not_found"
        case failed
    }

    private enum CodingKeys: String, CodingKey { case status, food, error }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        switch try values.decode(Status.self, forKey: .status) {
        case .found: self = .found(try values.decode(Food.self, forKey: .food))
        case .notFound: self = .notFound
        case .failed: self = .failed(try values.decode(SDKError.self, forKey: .error))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .found(let food):
            try values.encode(Status.found, forKey: .status)
            try values.encode(food, forKey: .food)
        case .notFound:
            try values.encode(Status.notFound, forKey: .status)
        case .failed(let error):
            try values.encode(Status.failed, forKey: .status)
            try values.encode(error, forKey: .error)
        }
    }
}

public struct BatchItem: Codable, Equatable, Sendable {
    public let externalId: String
    public let outcome: BatchItemOutcome

    public init(externalId: String, outcome: BatchItemOutcome) {
        self.externalId = externalId
        self.outcome = outcome
    }

    private enum CodingKeys: String, CodingKey {
        case externalId = "external_id"
        case outcome
    }
}

public struct BatchResult: Decodable, Equatable, Sendable {
    public let providerId: String
    public let items: [BatchItem]
    public let isPartial: Bool

    private enum CodingKeys: String, CodingKey {
        case providerId = "provider_id"
        case isPartial = "is_partial"
        case items
    }
}
