import Foundation

/// A source-owned extension value. Integers retain the full range of the wire format.
public enum JSONValue: Codable, Equatable, Sendable {
    case null
    case boolean(Bool)
    case string(String)
    case signed(Int64)
    case unsigned(UInt64)
    case number(Double)
    case array([JSONValue])
    case object([String: JSONValue])

    public init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        if value.decodeNil() { self = .null }
        else if let boolean = try? value.decode(Bool.self) { self = .boolean(boolean) }
        else if let string = try? value.decode(String.self) { self = .string(string) }
        else if let number = try? value.decode(Int64.self) { self = .signed(number) }
        else if let number = try? value.decode(UInt64.self) { self = .unsigned(number) }
        else if let number = try? value.decode(Double.self) { self = .number(number) }
        else if let array = try? value.decode([JSONValue].self) { self = .array(array) }
        else { self = .object(try value.decode([String: JSONValue].self)) }
    }

    public func encode(to encoder: Encoder) throws {
        var value = encoder.singleValueContainer()
        switch self {
        case .null: try value.encodeNil()
        case .boolean(let item): try value.encode(item)
        case .string(let item): try value.encode(item)
        case .signed(let item): try value.encode(item)
        case .unsigned(let item): try value.encode(item)
        case .number(let item): try value.encode(item)
        case .array(let item): try value.encode(item)
        case .object(let item): try value.encode(item)
        }
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        switch (lhs, rhs) {
        case (.null, .null): return true
        case (.boolean(let a), .boolean(let b)): return a == b
        case (.string(let a), .string(let b)): return a == b
        case (.signed(let a), .signed(let b)): return a == b
        case (.unsigned(let a), .unsigned(let b)): return a == b
        case (.signed(let s), .unsigned(let u)), (.unsigned(let u), .signed(let s)):
            return s >= 0 && UInt64(s) == u
        case (.number(let a), .number(let b)): return a == b
        case (.array(let a), .array(let b)): return a == b
        case (.object(let a), .object(let b)): return a == b
        default: return false
        }
    }
}

public struct FoodIdentity: Codable, Equatable, Sendable {
    public let providerId: String
    public let externalId: String
    public let gtin: String?

    public init(providerId: String, externalId: String, gtin: String? = nil) {
        self.providerId = providerId
        self.externalId = externalId
        self.gtin = gtin
    }

    private enum CodingKeys: String, CodingKey {
        case providerId = "provider_id"
        case externalId = "external_id"
        case gtin
    }
}

public struct Provenance: Codable, Equatable, Sendable {
    /// An ISO 8601 UTC timestamp with the source's original precision.
    public let retrievedAt: String
    public let sourceUrl: String?
    public let license: String?
    public let updatedAt: String?

    public init(retrievedAt: String, sourceUrl: String? = nil, license: String? = nil, updatedAt: String? = nil) {
        self.retrievedAt = retrievedAt
        self.sourceUrl = sourceUrl
        self.license = license
        self.updatedAt = updatedAt
    }

    private enum CodingKeys: String, CodingKey {
        case retrievedAt = "retrieved_at"
        case sourceUrl = "source_url"
        case license
        case updatedAt = "updated_at"
    }
}

public enum FoodType: String, Codable, Sendable {
    case generic, branded, prepared, restaurant, supplement, other, unknown

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = Self(rawValue: raw) ?? .unknown
    }
}

public struct Serving: Codable, Equatable, Sendable {
    public let id: String
    public let amount: Double
    public let unit: Unit
    public let weightG: Double?
    public let volumeMl: Double?
    public let description: String?

    public init(id: String, amount: Double, unit: Unit, weightG: Double? = nil, volumeMl: Double? = nil, description: String? = nil) {
        precondition(amount.isFinite && amount > 0.0, "Serving amount must be finite and positive")
        if let weightG {
            precondition(weightG.isFinite && weightG > 0.0, "Serving weight must be finite and positive")
        }
        if let volumeMl {
            precondition(volumeMl.isFinite && volumeMl > 0.0, "Serving volume must be finite and positive")
        }
        self.id = id
        self.amount = amount
        self.unit = unit
        self.weightG = weightG
        self.volumeMl = volumeMl
        self.description = description
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        let decodedAmount = try values.decode(Double.self, forKey: .amount)
        guard decodedAmount.isFinite, decodedAmount > 0.0 else {
            throw DecodingError.dataCorruptedError(forKey: .amount, in: values, debugDescription: "Serving amount must be finite and positive")
        }
        amount = decodedAmount
        unit = try values.decode(Unit.self, forKey: .unit)
        let decodedWeight = try values.decodeIfPresent(Double.self, forKey: .weightG)
        if let decodedWeight, !decodedWeight.isFinite || decodedWeight <= 0.0 {
            throw DecodingError.dataCorruptedError(forKey: .weightG, in: values, debugDescription: "Serving weight must be finite and positive")
        }
        weightG = decodedWeight
        let decodedVolume = try values.decodeIfPresent(Double.self, forKey: .volumeMl)
        if let decodedVolume, !decodedVolume.isFinite || decodedVolume <= 0.0 {
            throw DecodingError.dataCorruptedError(forKey: .volumeMl, in: values, debugDescription: "Serving volume must be finite and positive")
        }
        volumeMl = decodedVolume
        description = try values.decodeIfPresent(String.self, forKey: .description)
    }

    private enum CodingKeys: String, CodingKey {
        case id, amount, unit, description
        case weightG = "weight_g"
        case volumeMl = "volume_ml"
    }
}

public struct Ingredients: Codable, Equatable, Sendable {
    public let text: String?
    public let items: [String]?

    public init(text: String? = nil, items: [String]? = nil) {
        self.text = text
        self.items = items
    }
}

public struct Allergens: Codable, Equatable, Sendable {
    public let contains: [String]?
    public let traces: [String]?

    public init(contains: [String]? = nil, traces: [String]? = nil) {
        self.contains = contains
        self.traces = traces
    }
}

public struct FoodImage: Codable, Equatable, Sendable {
    public let url: String
    public let role: String?
    public let language: String?
    public let license: String?

    public init(url: String, role: String? = nil, language: String? = nil, license: String? = nil) {
        self.url = url
        self.role = role
        self.language = language
        self.license = license
    }
}

public struct Packaging: Codable, Equatable, Sendable {
    public let shape: String?
    public let material: String?
    public let quantity: String?

    public init(shape: String? = nil, material: String? = nil, quantity: String? = nil) {
        self.shape = shape
        self.material = material
        self.quantity = quantity
    }
}

public struct LocalizedFood: Codable, Equatable, Sendable {
    public let name: String?
    public let description: String?
    public let ingredientsText: String?

    public init(name: String? = nil, description: String? = nil, ingredientsText: String? = nil) {
        self.name = name
        self.description = description
        self.ingredientsText = ingredientsText
    }

    private enum CodingKeys: String, CodingKey {
        case name, description
        case ingredientsText = "ingredients_text"
    }
}

public struct Localization: Codable, Equatable, Sendable {
    public let language: String?
    public let variants: [String: LocalizedFood]?

    public init(language: String? = nil, variants: [String: LocalizedFood]? = nil) {
        self.language = language
        self.variants = variants
    }
}

public struct FoodDetails: Codable, Equatable, Sendable, CustomDebugStringConvertible {
    public let brands: [String]?
    public let description: String?
    public let manufacturer: String?
    public let foodType: FoodType?
    public let categories: [String]?
    public let tags: [String]?
    public let nutrition: Nutrition?
    public let servings: [Serving]?
    public let ingredients: Ingredients?
    public let allergens: Allergens?
    public let additives: [String]?
    public let media: [FoodImage]?
    public let packaging: [Packaging]?
    public let localization: Localization?
    public let extensions: [String: [String: JSONValue]]?
    public let rawData: String?

    public init(
        brands: [String]? = nil, description: String? = nil, manufacturer: String? = nil,
        foodType: FoodType? = nil, categories: [String]? = nil, tags: [String]? = nil,
        nutrition: Nutrition? = nil, servings: [Serving]? = nil, ingredients: Ingredients? = nil,
        allergens: Allergens? = nil, additives: [String]? = nil, media: [FoodImage]? = nil,
        packaging: [Packaging]? = nil, localization: Localization? = nil,
        extensions: [String: [String: JSONValue]]? = nil, rawData: String? = nil
    ) {
        self.brands = brands
        self.description = description
        self.manufacturer = manufacturer
        self.foodType = foodType
        self.categories = categories
        self.tags = tags
        self.nutrition = nutrition
        self.servings = servings
        self.ingredients = ingredients
        self.allergens = allergens
        self.additives = additives
        self.media = media
        self.packaging = packaging
        self.localization = localization
        self.extensions = extensions
        self.rawData = rawData
    }

    public var debugDescription: String { "FoodDetails" }

    private enum CodingKeys: String, CodingKey {
        case brands, description, manufacturer, categories, tags, nutrition, servings, ingredients
        case allergens, additives, media, packaging, localization, extensions
        case foodType = "food_type"
        case rawData = "raw_data"
    }
}

public struct Food: Codable, Equatable, Sendable, CustomDebugStringConvertible {
    public let identity: FoodIdentity
    public let name: String
    public let provenance: Provenance
    public let details: FoodDetails

    public var gtin: String? { identity.gtin }
    public var nutrition: Nutrition? { details.nutrition }

    public init(identity: FoodIdentity, name: String, provenance: Provenance, details: FoodDetails = FoodDetails()) {
        self.identity = identity
        self.name = name
        self.provenance = provenance
        self.details = details
    }

    public var debugDescription: String { "Food(\(identity.providerId), \(identity.externalId), \(name))" }

    private enum CodingKeys: String, CodingKey { case identity, name, provenance }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        identity = try values.decode(FoodIdentity.self, forKey: .identity)
        name = try values.decode(String.self, forKey: .name)
        provenance = try values.decode(Provenance.self, forKey: .provenance)
        details = try FoodDetails(from: decoder)
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(identity, forKey: .identity)
        try values.encode(name, forKey: .name)
        try values.encode(provenance, forKey: .provenance)
        try details.encode(to: encoder)
    }
}
