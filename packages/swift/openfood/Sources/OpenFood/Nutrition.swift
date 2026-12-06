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
}

public enum NutrientValueKind: String, Codable, Sendable {
    case reported
    case sourceComputed = "source_computed"
    case estimated
    case sdkCalculated = "sdk_calculated"
    case unknown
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
        self.value = value
        self.unit = unit
        self.kind = kind
        self.originalKind = originalKind
        self.source = source
        self.qualifier = qualifier
    }

    private enum CodingKeys: String, CodingKey {
        case value, unit, kind, source, qualifier
        case originalKind = "original_kind"
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        value = try values.decode(Double.self, forKey: .value)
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
        self.amount = amount
        self.unit = unit
        self.basis = basis
        self.preparation = preparation
        self.source = source
        self.servingId = servingId
        self.providerRecommended = providerRecommended
        self.nutrients = nutrients
    }

    public subscript(_ nutrient: StandardNutrient) -> NutrientAmount? { nutrients[nutrient.rawValue] }
    public subscript(_ id: String) -> NutrientAmount? { nutrients[id] }

    private enum CodingKeys: String, CodingKey {
        case amount, unit, basis, preparation, source, nutrients
        case servingId = "serving_id"
        case providerRecommended = "provider_recommended"
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        amount = try values.decodeIfPresent(Double.self, forKey: .amount)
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
}
