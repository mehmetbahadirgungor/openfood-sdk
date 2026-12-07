import Foundation

/// A measurement unit, including source-specific codes.
public struct Unit: RawRepresentable, Codable, Hashable, Sendable {
    public let rawValue: String

    public static let kilogram = Unit("kg")
    public static let gram = Unit("g")
    public static let milligram = Unit("mg")
    public static let microgram = Unit("µg")
    public static let liter = Unit("L")
    public static let milliliter = Unit("mL")
    public static let kilocalorie = Unit("kcal")
    public static let kilojoule = Unit("kJ")
    public static let internationalUnit = Unit("IU")

    private init(_ code: String) { rawValue = code }

    public init?(rawValue: String) {
        let scalars = rawValue.unicodeScalars
        guard let first = scalars.first, let last = scalars.last,
              !first.properties.isWhitespace, !last.properties.isWhitespace,
              !scalars.contains(where: { $0.properties.generalCategory == .control }) else { return nil }
        self.init(rawValue)
    }

    public init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        let code = try value.decode(String.self)
        guard let unit = Unit(rawValue: code) else {
            throw DecodingError.dataCorruptedError(in: value, debugDescription: "Invalid OpenFood unit code")
        }
        self = unit
    }

    public func encode(to encoder: Encoder) throws {
        var value = encoder.singleValueContainer()
        try value.encode(rawValue)
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.rawValue.utf8.elementsEqual(rhs.rawValue.utf8)
    }

    public func hash(into hasher: inout Hasher) {
        for byte in rawValue.utf8 { hasher.combine(byte) }
    }
}

public enum StandardNutrient: String, CaseIterable, Sendable {
    case energyKcal = "energy_kcal"
    case energyKj = "energy_kj"
    case energyAtwaterGeneral = "energy_atwater_general"
    case energyAtwaterSpecific = "energy_atwater_specific"
    case protein, fat
    case saturatedFat = "saturated_fat"
    case cholesterol, carbohydrates
    case carbohydrateByDifference = "carbohydrate_by_difference"
    case sugars, fiber, salt, sodium, alcohol, calcium, iron, magnesium, phosphorus, potassium
    case vitaminB12 = "vitamin_b12"
    case vitaminC = "vitamin_c"
}

public enum NutritionBasis: String, Codable, Sendable {
    case standardAmount = "standard_amount"
    case serving, custom, unknown

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = Self(rawValue: raw) ?? .unknown
    }
}

public enum NutrientValueKind: String, Codable, Sendable {
    case reported
    case sourceComputed = "source_computed"
    case estimated
    case sdkCalculated = "sdk_calculated"
    case unknown

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = Self(rawValue: raw) ?? .unknown
    }
}

private struct NutritionLabel: Codable {
    let other: String
}

public enum PreparationState: Codable, Equatable, Sendable {
    case asSold, prepared, unknown, other(String)

    public init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        if let code = try? value.decode(String.self) {
            switch code {
            case "as_sold": self = .asSold
            case "prepared": self = .prepared
            case "unknown": self = .unknown
            default: throw DecodingError.dataCorruptedError(in: value, debugDescription: "Invalid preparation state")
            }
        } else {
            self = .other(try value.decode(NutritionLabel.self).other)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var value = encoder.singleValueContainer()
        switch self {
        case .asSold: try value.encode("as_sold")
        case .prepared: try value.encode("prepared")
        case .unknown: try value.encode("unknown")
        case .other(let label): try value.encode(NutritionLabel(other: label))
        }
    }
}

public enum NutrientQualifier: Codable, Equatable, Sendable {
    case lessThan, lessThanOrEqual, greaterThan, greaterThanOrEqual, approximate, other(String)

    public init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        if let code = try? value.decode(String.self) {
            switch code {
            case "less_than": self = .lessThan
            case "less_than_or_equal": self = .lessThanOrEqual
            case "greater_than": self = .greaterThan
            case "greater_than_or_equal": self = .greaterThanOrEqual
            case "approximate": self = .approximate
            default: throw DecodingError.dataCorruptedError(in: value, debugDescription: "Invalid nutrient qualifier")
            }
        } else {
            self = .other(try value.decode(NutritionLabel.self).other)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var value = encoder.singleValueContainer()
        switch self {
        case .lessThan: try value.encode("less_than")
        case .lessThanOrEqual: try value.encode("less_than_or_equal")
        case .greaterThan: try value.encode("greater_than")
        case .greaterThanOrEqual: try value.encode("greater_than_or_equal")
        case .approximate: try value.encode("approximate")
        case .other(let label): try value.encode(NutritionLabel(other: label))
        }
    }
}

public struct NutritionSource: Codable, Equatable, Sendable {
    public let name: String?
    public let index: UInt64?
    public let reference: String?

    public init(name: String? = nil, index: UInt64? = nil, reference: String? = nil) {
        self.name = name
        self.index = index
        self.reference = reference
    }
}

public struct NutrientAmount: Codable, Equatable, Sendable {
    public let value: Double
    public let unit: Unit
    public let kind: NutrientValueKind
    public let originalKind: NutrientValueKind?
    public let source: NutritionSource?
    public let qualifier: NutrientQualifier?

    public init(
        value: Double, unit: Unit, kind: NutrientValueKind = .unknown,
        originalKind: NutrientValueKind? = nil, source: NutritionSource? = nil, qualifier: NutrientQualifier? = nil
    ) {
        precondition(value.isFinite && value >= 0.0, "Nutrient value must be finite and nonnegative")
        self.value = value == 0.0 ? 0.0 : value
        self.unit = unit
        self.kind = kind
        self.originalKind = originalKind
        self.source = source
        self.qualifier = qualifier
    }

    public func encode(to encoder: Encoder) throws {
        guard value.isFinite, value >= 0.0 else {
            throw EncodingError.invalidValue(value, EncodingError.Context(codingPath: encoder.codingPath, debugDescription: "Nutrient value must be finite and nonnegative"))
        }
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(value == 0.0 ? 0.0 : value, forKey: .value)
        try values.encode(unit, forKey: .unit)
        try values.encode(kind, forKey: .kind)
        try values.encodeIfPresent(originalKind, forKey: .originalKind)
        try values.encodeIfPresent(source, forKey: .source)
        try values.encodeIfPresent(qualifier, forKey: .qualifier)
    }

    private enum CodingKeys: String, CodingKey {
        case value, unit, kind, source, qualifier
        case originalKind = "original_kind"
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let decodedValue = try values.decode(Double.self, forKey: .value)
        guard decodedValue.isFinite, decodedValue >= 0.0 else {
            throw DecodingError.dataCorruptedError(forKey: .value, in: values, debugDescription: "Nutrient value must be finite and nonnegative")
        }
        value = decodedValue == 0.0 ? 0.0 : decodedValue
        unit = try values.decode(Unit.self, forKey: .unit)
        kind = try values.decodeIfPresent(NutrientValueKind.self, forKey: .kind) ?? .unknown
        originalKind = try values.decodeIfPresent(NutrientValueKind.self, forKey: .originalKind)
        source = try values.decodeIfPresent(NutritionSource.self, forKey: .source)
        qualifier = try values.decodeIfPresent(NutrientQualifier.self, forKey: .qualifier)
    }
}

public struct NutritionSet: Codable, Equatable, Sendable {
    public let amount: Double?
    public let unit: Unit?
    public let basis: NutritionBasis
    public let preparation: PreparationState
    public let source: NutritionSource?
    public let servingId: String?
    public let providerRecommended: Bool
    public let nutrients: [String: NutrientAmount]

    public init(
        amount: Double? = nil, unit: Unit? = nil, basis: NutritionBasis = .unknown,
        preparation: PreparationState = .unknown, source: NutritionSource? = nil,
        servingId: String? = nil, providerRecommended: Bool = false, nutrients: [String: NutrientAmount]
    ) {
        if let amount {
            precondition(amount.isFinite && amount >= 0.0, "Reference amount must be finite and nonnegative")
        }
        self.amount = amount.map { $0 == 0.0 ? 0.0 : $0 }
        self.unit = unit
        self.basis = basis
        self.preparation = preparation
        self.source = source
        self.servingId = servingId
        self.providerRecommended = providerRecommended
        self.nutrients = nutrients
    }

    public func encode(to encoder: Encoder) throws {
        if let amount, !amount.isFinite || amount < 0.0 {
            throw EncodingError.invalidValue(amount, EncodingError.Context(codingPath: encoder.codingPath, debugDescription: "Reference amount must be finite and nonnegative"))
        }
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encodeIfPresent(amount.map { $0 == 0.0 ? 0.0 : $0 }, forKey: .amount)
        try values.encodeIfPresent(unit, forKey: .unit)
        try values.encode(basis, forKey: .basis)
        try values.encode(preparation, forKey: .preparation)
        try values.encodeIfPresent(source, forKey: .source)
        try values.encodeIfPresent(servingId, forKey: .servingId)
        try values.encode(providerRecommended, forKey: .providerRecommended)
        try values.encode(nutrients, forKey: .nutrients)
    }

    public subscript(_ nutrient: StandardNutrient) -> NutrientAmount? { nutrients[nutrient.rawValue] }
    public subscript(_ id: String) -> NutrientAmount? { nutrients[id] }

    public var energyKcal: NutrientAmount? { self[.energyKcal] }
    public var energyKj: NutrientAmount? { self[.energyKj] }
    public var energyAtwaterGeneral: NutrientAmount? { self[.energyAtwaterGeneral] }
    public var energyAtwaterSpecific: NutrientAmount? { self[.energyAtwaterSpecific] }
    public var protein: NutrientAmount? { self[.protein] }
    public var fat: NutrientAmount? { self[.fat] }
    public var saturatedFat: NutrientAmount? { self[.saturatedFat] }
    public var cholesterol: NutrientAmount? { self[.cholesterol] }
    public var carbohydrates: NutrientAmount? { self[.carbohydrates] }
    public var carbohydrateByDifference: NutrientAmount? { self[.carbohydrateByDifference] }
    public var sugars: NutrientAmount? { self[.sugars] }
    public var fiber: NutrientAmount? { self[.fiber] }
    public var salt: NutrientAmount? { self[.salt] }
    public var sodium: NutrientAmount? { self[.sodium] }
    public var alcohol: NutrientAmount? { self[.alcohol] }
    public var calcium: NutrientAmount? { self[.calcium] }
    public var iron: NutrientAmount? { self[.iron] }
    public var magnesium: NutrientAmount? { self[.magnesium] }
    public var phosphorus: NutrientAmount? { self[.phosphorus] }
    public var potassium: NutrientAmount? { self[.potassium] }
    public var vitaminB12: NutrientAmount? { self[.vitaminB12] }
    public var vitaminC: NutrientAmount? { self[.vitaminC] }

    private enum CodingKeys: String, CodingKey {
        case amount, unit, basis, preparation, source, nutrients
        case servingId = "serving_id"
        case providerRecommended = "provider_recommended"
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let decodedAmount = try values.decodeIfPresent(Double.self, forKey: .amount)
        if let decodedAmount {
            guard decodedAmount.isFinite, decodedAmount >= 0.0 else {
                throw DecodingError.dataCorruptedError(forKey: .amount, in: values, debugDescription: "Reference amount must be finite and nonnegative")
            }
            amount = decodedAmount == 0.0 ? 0.0 : decodedAmount
        } else {
            amount = nil
        }
        unit = try values.decodeIfPresent(Unit.self, forKey: .unit)
        basis = try values.decodeIfPresent(NutritionBasis.self, forKey: .basis) ?? .unknown
        preparation = try values.decodeIfPresent(PreparationState.self, forKey: .preparation) ?? .unknown
        source = try values.decodeIfPresent(NutritionSource.self, forKey: .source)
        servingId = try values.decodeIfPresent(String.self, forKey: .servingId)
        providerRecommended = try values.decodeIfPresent(Bool.self, forKey: .providerRecommended) ?? false
        nutrients = try values.decode([String: NutrientAmount?].self, forKey: .nutrients).compactMapValues { $0 }
    }
}

public struct Nutrition: Codable, Equatable, Sendable {
    public let sets: [NutritionSet]

    public init(sets: [NutritionSet]) { self.sets = sets }

    public var per100g: NutritionSet? {
        preferred { $0.basis == .standardAmount && $0.amount == 100.0 && $0.unit == .gram }
    }

    public var per100ml: NutritionSet? {
        preferred { $0.basis == .standardAmount && $0.amount == 100.0 && $0.unit == .milliliter }
    }

    public var perServing: NutritionSet? {
        preferred { $0.basis == .serving }
    }

    public func serving(_ id: String) -> NutritionSet? {
        preferred { $0.basis == .serving && $0.servingId == id }
    }

    private func preferred(_ matches: (NutritionSet) -> Bool) -> NutritionSet? {
        var first: NutritionSet?
        for set in sets where matches(set) {
            if set.providerRecommended { return set }
            if first == nil { first = set }
        }
        return first
    }
}
