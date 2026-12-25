typedef _Json = Map<String, Object?>;

T? _optional<T, W>(Object? value, T Function(W) decode) =>
    value == null ? null : decode(value as W);

List<T> _list<T, W>(Object? value, T Function(W) decode) =>
    (value as List<Object?>).map((item) => decode(item as W)).toList();

List<String> _strings(Object? value) =>
    (value as List<Object?>).cast<String>().toList();

Object? _defaultIfOmitted(_Json json, String field, Object fallback) =>
    json.containsKey(field) ? json[field] : fallback;

List<T>? _copyList<T>(Iterable<T>? values) =>
    values == null ? null : List<T>.unmodifiable(values);

Set<T>? _copySet<T>(Iterable<T>? values) =>
    values == null ? null : Set<T>.unmodifiable(values);

final _controlCharacter = RegExp(r'[\x00-\x1f\x7f-\x9f]');
// Rust str::trim follows Unicode White_Space. Dart also trims the BOM.
const _whiteSpace =
    r'[\u0009-\u000d\u0020\u0085\u00a0\u1680\u2000-\u200a'
    r'\u2028\u2029\u202f\u205f\u3000]';
final _padding = RegExp('^$_whiteSpace+|$_whiteSpace+\$');

bool _hasText(String value) =>
    !_controlCharacter.hasMatch(value) &&
    value.replaceAll(_padding, '').isNotEmpty;

String _requiredText(String value, String field) {
  if (!_hasText(value)) {
    throw FormatException('$field requires text without control characters');
  }
  return value;
}

double _finite(double value, String field) {
  if (!value.isFinite) {
    throw FormatException('$field must be finite');
  }
  return value;
}

double _nonNegative(double value, String field) {
  if (_finite(value, field) < 0) {
    throw FormatException('$field must be nonnegative');
  }
  return value == 0 ? 0.0 : value;
}

double _positive(double value, String field) {
  if (_finite(value, field) <= 0) {
    throw FormatException('$field must be positive');
  }
  return value;
}

E _wireEnum<E extends Enum>(List<E> values, Object? code, {E? fallback}) {
  if (code is! String) {
    throw const FormatException('Expected a model value string');
  }
  for (final value in values) {
    if (_enumCode(value) == code) return value;
  }
  if (fallback != null) return fallback;
  throw const FormatException('Unrecognized model value');
}

final _capital = RegExp('[A-Z]');

String _enumCode(Enum value) => value == RankingStrategy.defaultOrder
    ? 'default'
    : value.name.replaceAllMapped(
        _capital,
        (match) => '_${match[0]!.toLowerCase()}',
      );

double _double(Object? value) => (value as num).toDouble();

const _isWeb = identical(0, 0.0);
const _maxSafeInteger = 0x1fffffffffffff;
final _maxUint64 = (BigInt.one << 64) - BigInt.one;
final _unsignedDecimal = RegExp(r'^[0-9]{1,20}$');

BigInt _checkedUint64(BigInt value) {
  if (value.isNegative || value > _maxUint64) {
    throw const FormatException('Integer is outside the unsigned 64-bit range');
  }
  return value;
}

BigInt _decodeUint64(Object value) => switch (value) {
  int() when value >= 0 && (!_isWeb || value <= _maxSafeInteger) => BigInt.from(
    value,
  ),
  String() when _unsignedDecimal.stringMatch(value) == value => _checkedUint64(
    BigInt.parse(value),
  ),
  _ => throw const FormatException('Expected an exact unsigned 64-bit integer'),
};

Object _encodeUint64(BigInt value) {
  final checked = _checkedUint64(value);
  return checked <= BigInt.from(_maxSafeInteger)
      ? checked.toInt()
      : checked.toString();
}

/// A standardized Global Trade Item Number.
final class Gtin {
  Gtin(String value) : value = _normalize(value);

  /// The normalized 14-digit string, including its check digit.
  final String value;

  static String _normalize(String value) {
    final digits = value.codeUnits;
    if (![8, 12, 13, 14].contains(digits.length) ||
        digits.any((digit) => digit < 48 || digit > 57) ||
        digits.every((digit) => digit == 48)) {
      throw const FormatException('Invalid GTIN');
    }
    var sum = 0;
    for (var index = 0; index < digits.length; index++) {
      final distanceFromEnd = digits.length - 1 - index;
      sum += (digits[index] - 48) * (distanceFromEnd.isEven ? 1 : 3);
    }
    if (sum % 10 != 0) {
      throw const FormatException('Invalid GTIN check digit');
    }
    return value.padLeft(14, '0');
  }

  @override
  String toString() => value;

  @override
  bool operator ==(Object other) => other is Gtin && value == other.value;

  @override
  int get hashCode => value.hashCode;
}

/// An immutable measurement unit with an extensible code.
final class Unit {
  factory Unit(String code) {
    if (code.isEmpty ||
        _padding.hasMatch(code) ||
        _controlCharacter.hasMatch(code)) {
      throw const FormatException('Invalid unit code');
    }
    return Unit._(code);
  }

  const Unit._(this.code);

  static const kilogram = Unit._('kg');
  static const gram = Unit._('g');
  static const milligram = Unit._('mg');
  static const microgram = Unit._('µg');
  static const liter = Unit._('L');
  static const milliliter = Unit._('mL');
  static const kilocalorie = Unit._('kcal');
  static const kilojoule = Unit._('kJ');
  static const internationalUnit = Unit._('IU');

  final String code;

  @override
  String toString() => code;

  @override
  bool operator ==(Object other) => other is Unit && code == other.code;

  @override
  int get hashCode => code.hashCode;
}

/// Identifies a record within its provider, with a GTIN when supplied.
final class FoodIdentity {
  FoodIdentity({
    required String providerId,
    required String externalId,
    this.gtin,
  }) : providerId = _requiredText(providerId, 'Provider ID'),
       externalId = _requiredText(externalId, 'External ID');

  final String providerId;
  final String externalId;
  final Gtin? gtin;

  factory FoodIdentity._fromJson(_Json json) => FoodIdentity(
    providerId: json['provider_id'] as String,
    externalId: json['external_id'] as String,
    gtin: _optional(json['gtin'], Gtin.new),
  );

  _Json _toJson() => {
    'provider_id': providerId,
    'external_id': externalId,
    if (gtin case final value?) 'gtin': value.value,
  };

  @override
  bool operator ==(Object other) =>
      other is FoodIdentity &&
      providerId == other.providerId &&
      externalId == other.externalId &&
      gtin == other.gtin;

  @override
  int get hashCode => Object.hash(providerId, externalId, gtin);
}

final class _Timestamp {
  _Timestamp(DateTime date) : this._(date.toUtc(), null);

  _Timestamp._(this.utc, this._fraction) {
    if (utc.isBefore(_min) || utc.isAfter(_max)) {
      throw const FormatException('Invalid provenance timestamp');
    }
  }

  // Jiff reserves enough room to apply any supported UTC offset.
  static final _min = DateTime.utc(-9999, 1, 2, 1, 59, 59);
  static final _max = DateTime.utc(9999, 12, 30, 22, 0, 0, 999, 999);

  static final _pattern = RegExp(
    r'^([+-]\d{6}|\d{4})(-?)(\d{2})\2(\d{2})[Tt ](\d{2})'
    r'(?:(:?)(\d{2})(?:\6(\d{2})(?:[.,](\d{1,9}))?)?)?'
    r'(?:[Zz]|([+-])(\d{2})(?:(:?)(\d{2})(?:\12(\d{2}))?)?)$',
  );
  static final _trailingZeros = RegExp(r'0+$');

  factory _Timestamp.parse(String value) {
    final parts = _pattern.firstMatch(value);
    if (parts == null) {
      throw const FormatException('Invalid provenance timestamp');
    }
    int read(int group) => int.parse(parts[group] ?? '0');
    final year = read(1);
    final month = read(3);
    final day = read(4);
    final hour = read(5);
    final minute = read(7);
    final second = read(8);
    final fraction = parts[9];
    final offsetHours = read(11);
    final offsetMinutes = read(13);
    final offsetSeconds = read(14);
    if (year.abs() > 9999) {
      throw const FormatException('Invalid provenance timestamp');
    }
    final microseconds = int.parse(
      (fraction ?? '').padRight(6, '0').substring(0, 6),
    );
    // Jiff treats an ISO 8601 leap second as the preceding second.
    final local = DateTime.utc(
      year,
      month,
      day,
      hour,
      minute,
      second == 60 ? 59 : second,
      0,
      microseconds,
    );
    if (local.month != month ||
        local.day != day ||
        hour > 23 ||
        minute > 59 ||
        second > 60 ||
        offsetHours > 25 ||
        offsetMinutes > 59 ||
        offsetSeconds > 59) {
      throw const FormatException('Invalid provenance timestamp');
    }
    final offset = Duration(
      hours: offsetHours,
      minutes: offsetMinutes,
      seconds: offsetSeconds,
    );
    final utc = parts[10] == '-' ? local.add(offset) : local.subtract(offset);
    return _Timestamp._(utc, fraction);
  }

  final DateTime utc;
  // DateTime exposes microseconds. Retain additional precision from the wire.
  final String? _fraction;

  String get _wireValue {
    final iso = utc.toIso8601String();
    final point = iso.indexOf('.');
    final fraction = (_fraction ?? iso.substring(point + 1, iso.length - 1))
        .replaceFirst(_trailingZeros, '');
    final time = utc.year < 0
        ? '-00${iso.substring(1, point)}'
        : iso.substring(0, point);
    return fraction.isEmpty ? '${time}Z' : '$time.${fraction}Z';
  }
}

/// Attribution and UTC timestamps from the original source.
final class Provenance {
  Provenance({
    required DateTime retrievedAt,
    DateTime? updatedAt,
    this.sourceUrl,
    this.license,
  }) : _retrievedAt = _Timestamp(retrievedAt),
       _updatedAt = _optional(updatedAt, _Timestamp.new);

  Provenance._(
    this._retrievedAt,
    this._updatedAt,
    this.sourceUrl,
    this.license,
  );

  final _Timestamp _retrievedAt;
  final _Timestamp? _updatedAt;

  DateTime get retrievedAt => _retrievedAt.utc;
  DateTime? get updatedAt => _updatedAt?.utc;
  final String? sourceUrl;
  final String? license;

  factory Provenance._fromJson(_Json json) => Provenance._(
    _Timestamp.parse(json['retrieved_at'] as String),
    _optional(json['updated_at'], _Timestamp.parse),
    json['source_url'] as String?,
    json['license'] as String?,
  );

  _Json _toJson() => {
    'retrieved_at': _retrievedAt._wireValue,
    if (_updatedAt case final value?) 'updated_at': value._wireValue,
    if (sourceUrl case final value?) 'source_url': value,
    if (license case final value?) 'license': value,
  };
}

/// Broad classification of a food record.
enum FoodType {
  generic,
  branded,
  prepared,
  restaurant,
  supplement,
  other,
  unknown,
}

/// A serving size described by the source.
final class Serving {
  Serving({
    required String id,
    required double amount,
    required this.unit,
    double? weightG,
    double? volumeMl,
    this.description,
  }) : id = _requiredText(id, 'Serving ID'),
       amount = _positive(amount, 'Serving amount'),
       weightG = weightG == null ? null : _positive(weightG, 'Serving weight'),
       volumeMl = volumeMl == null
           ? null
           : _positive(volumeMl, 'Serving volume');

  /// Identifies this serving within its food record.
  final String id;

  /// The positive serving amount, expressed in [unit].
  final double amount;
  final Unit unit;

  /// The serving weight in grams, when supplied.
  final double? weightG;

  /// The serving volume in milliliters, when supplied.
  final double? volumeMl;
  final String? description;

  factory Serving._fromJson(_Json json) => Serving(
    id: json['id'] as String,
    amount: _double(json['amount']),
    unit: Unit(json['unit'] as String),
    weightG: _optional(json['weight_g'], _double),
    volumeMl: _optional(json['volume_ml'], _double),
    description: json['description'] as String?,
  );

  _Json _toJson() => {
    'id': id,
    'amount': amount,
    'unit': unit.code,
    if (weightG case final value?) 'weight_g': value,
    if (volumeMl case final value?) 'volume_ml': value,
    if (description case final value?) 'description': value,
  };
}

/// Ingredient text and items supplied by the source.
final class Ingredients {
  Ingredients({this.text, Iterable<String>? items}) : items = _copyList(items);

  final String? text;
  final List<String>? items;

  factory Ingredients._fromJson(_Json json) => Ingredients(
    text: json['text'] as String?,
    items: _optional(json['items'], _strings),
  );

  _Json _toJson() => {
    if (text case final value?) 'text': value,
    if (items case final values?) 'items': values,
  };
}

/// Allergen declarations supplied by the source.
///
/// A null list means the source did not supply that information. It does not
/// mean the food is free from allergens.
final class Allergens {
  Allergens({Iterable<String>? contains, Iterable<String>? traces})
    : contains = _copyList(contains),
      traces = _copyList(traces);

  /// Allergens the source declares as present.
  final List<String>? contains;

  /// Allergens the source declares as possible traces.
  final List<String>? traces;

  factory Allergens._fromJson(_Json json) => Allergens(
    contains: _optional(json['contains'], _strings),
    traces: _optional(json['traces'], _strings),
  );

  _Json _toJson() => {
    if (contains case final values?) 'contains': values,
    if (traces case final values?) 'traces': values,
  };
}

/// An image reference supplied by the source.
final class FoodImage {
  const FoodImage({required this.url, this.role, this.language, this.license});

  /// The image location supplied by the source.
  final String url;
  final String? role;
  final String? language;

  /// The image license, which can differ from the food data license.
  final String? license;

  factory FoodImage._fromJson(_Json json) => FoodImage(
    url: json['url'] as String,
    role: json['role'] as String?,
    language: json['language'] as String?,
    license: json['license'] as String?,
  );

  _Json _toJson() => {
    'url': url,
    if (role case final value?) 'role': value,
    if (language case final value?) 'language': value,
    if (license case final value?) 'license': value,
  };
}

/// Packaging details supplied by the source.
final class Packaging {
  const Packaging({this.shape, this.material, this.quantity});

  final String? shape;
  final String? material;
  final String? quantity;

  factory Packaging._fromJson(_Json json) => Packaging(
    shape: json['shape'] as String?,
    material: json['material'] as String?,
    quantity: json['quantity'] as String?,
  );

  _Json _toJson() => {
    if (shape case final value?) 'shape': value,
    if (material case final value?) 'material': value,
    if (quantity case final value?) 'quantity': value,
  };
}

/// A language variant supplied directly by the source.
final class LocalizedFood {
  const LocalizedFood({this.name, this.description, this.ingredientsText});

  final String? name;
  final String? description;
  final String? ingredientsText;

  factory LocalizedFood._fromJson(_Json json) => LocalizedFood(
    name: json['name'] as String?,
    description: json['description'] as String?,
    ingredientsText: json['ingredients_text'] as String?,
  );

  _Json _toJson() => {
    if (name case final value?) 'name': value,
    if (description case final value?) 'description': value,
    if (ingredientsText case final value?) 'ingredients_text': value,
  };
}

/// The record language and the variants supplied by the source.
final class Localization {
  Localization({this.language, Map<String, LocalizedFood> variants = const {}})
    : variants = Map.unmodifiable(variants);

  final String? language;

  /// Language variants keyed by language code.
  final Map<String, LocalizedFood> variants;

  factory Localization._fromJson(_Json json) => Localization(
    language: json['language'] as String?,
    variants: {
      for (final entry
          in (_defaultIfOmitted(json, 'variants', const <String, Object?>{})
                  as _Json)
              .entries)
        entry.key: LocalizedFood._fromJson(entry.value as _Json),
    },
  );

  _Json _toJson() => {
    if (language case final value?) 'language': value,
    if (variants.isNotEmpty)
      'variants': {
        for (final entry in variants.entries) entry.key: entry.value._toJson(),
      },
  };
}

Object? _freezeJson(Object? value) => switch (value) {
  null || String() || bool() || int() => value,
  double() when value.isFinite => value,
  List<Object?>() => List<Object?>.unmodifiable(value.map(_freezeJson)),
  Map<String, Object?>() => Map<String, Object?>.unmodifiable(
    value.map((key, item) => MapEntry(key, _freezeJson(item))),
  ),
  _ => throw const FormatException('Invalid provider extension value'),
};

Map<String, _Json>? _freezeExtensions(Map<String, _Json>? extensions) =>
    extensions == null
    ? null
    : Map<String, _Json>.unmodifiable(
        extensions.map(
          (provider, fields) =>
              MapEntry(provider, _freezeJson(fields) as _Json),
        ),
      );

Map<String, _Json> _extensions(_Json json) =>
    json.map((key, value) => MapEntry(key, value as _Json));

/// A normalized record from one provider with optional source-supplied data.
final class Food {
  Food({
    required this.identity,
    required String name,
    required this.provenance,
    Iterable<String>? brands,
    this.description,
    this.manufacturer,
    this.foodType,
    Iterable<String>? categories,
    Iterable<String>? tags,
    this.nutrition,
    Iterable<Serving>? servings,
    this.ingredients,
    this.allergens,
    Iterable<String>? additives,
    Iterable<FoodImage>? media,
    Iterable<Packaging>? packaging,
    this.localization,
    Map<String, Map<String, Object?>>? extensions,
    this.rawData,
  }) : name = _requiredText(name, 'Food name'),
       brands = _copyList(brands),
       categories = _copyList(categories),
       tags = _copyList(tags),
       servings = _copyList(servings),
       additives = _copyList(additives),
       media = _copyList(media),
       packaging = _copyList(packaging),
       extensions = _freezeExtensions(extensions) {
    final ids = <String>{};
    if (this.servings?.any((serving) => !ids.add(serving.id)) ?? false) {
      throw const FormatException('Serving IDs must be unique within a food');
    }
  }

  /// The provider and external identifiers of this record.
  final FoodIdentity identity;

  /// The food name.
  final String name;

  /// Where and when the record was retrieved, and its data license.
  final Provenance provenance;

  /// The product barcode, when the source supplies one.
  Gtin? get gtin => identity.gtin;

  /// Brand names, or null when unavailable or not requested.
  final List<String>? brands;
  final String? description;
  final String? manufacturer;
  final FoodType? foodType;
  final List<String>? categories;
  final List<String>? tags;

  /// Nutrition sets, or null when unavailable or not requested.
  ///
  /// The default [DataProfile.basic] does not request nutrition. Select
  /// [DataProfile.nutrition] in [QueryOptions.profile] to include it.
  final Nutrition? nutrition;

  /// Serving sizes, or null when unavailable or not requested.
  final List<Serving>? servings;

  /// Ingredients, or null when unavailable or not requested.
  final Ingredients? ingredients;

  /// Allergen declarations, or null when unavailable or not requested.
  final Allergens? allergens;
  final List<String>? additives;
  final List<FoodImage>? media;
  final List<Packaging>? packaging;
  final Localization? localization;

  /// Source-specific fields keyed by provider, when explicitly requested.
  final Map<String, Map<String, Object?>>? extensions;

  /// The original upstream response text, when explicitly requested and allowed.
  final String? rawData;

  /// Reads the shared OpenFood SDK JSON representation.
  factory Food.fromJson(Map<String, Object?> json) {
    try {
      return Food._fromJson(json);
    } on TypeError {
      throw const FormatException('Invalid OpenFood JSON model');
    }
  }

  factory Food._fromJson(_Json json) => Food(
    identity: FoodIdentity._fromJson(json['identity'] as _Json),
    name: json['name'] as String,
    provenance: Provenance._fromJson(json['provenance'] as _Json),
    brands: _optional(json['brands'], _strings),
    description: json['description'] as String?,
    manufacturer: json['manufacturer'] as String?,
    foodType: json['food_type'] == null
        ? null
        : _wireEnum(
            FoodType.values,
            json['food_type'],
            fallback: FoodType.unknown,
          ),
    categories: _optional(json['categories'], _strings),
    tags: _optional(json['tags'], _strings),
    nutrition: _optional(json['nutrition'], Nutrition._fromJson),
    servings: _optional(
      json['servings'],
      (value) => _list(value, Serving._fromJson),
    ),
    ingredients: _optional(json['ingredients'], Ingredients._fromJson),
    allergens: _optional(json['allergens'], Allergens._fromJson),
    additives: _optional(json['additives'], _strings),
    media: _optional(
      json['media'],
      (value) => _list(value, FoodImage._fromJson),
    ),
    packaging: _optional(
      json['packaging'],
      (value) => _list(value, Packaging._fromJson),
    ),
    localization: _optional(json['localization'], Localization._fromJson),
    extensions: _optional(json['extensions'], _extensions),
    rawData: json['raw_data'] as String?,
  );

  /// Writes the shared OpenFood SDK JSON representation.
  Map<String, Object?> toJson() => {
    'identity': identity._toJson(),
    'name': name,
    'provenance': provenance._toJson(),
    if (brands case final values?) 'brands': values,
    if (description case final value?) 'description': value,
    if (manufacturer case final value?) 'manufacturer': value,
    if (foodType case final value?) 'food_type': _enumCode(value),
    if (categories case final values?) 'categories': values,
    if (tags case final values?) 'tags': values,
    if (nutrition case final value?) 'nutrition': value._toJson(),
    if (servings case final values?)
      'servings': values.map((value) => value._toJson()).toList(),
    if (ingredients case final value?) 'ingredients': value._toJson(),
    if (allergens case final value?) 'allergens': value._toJson(),
    if (additives case final values?) 'additives': values,
    if (media case final values?)
      'media': values.map((value) => value._toJson()).toList(),
    if (packaging case final values?)
      'packaging': values.map((value) => value._toJson()).toList(),
    if (localization case final value?) 'localization': value._toJson(),
    if (extensions case final values?) 'extensions': values,
    if (rawData case final value?) 'raw_data': value,
  };
}

/// A stable nutrition identifier, including custom and future registry entries.
final class Nutrient {
  factory Nutrient(String id) {
    final separator = id.indexOf(':');
    final valid = separator == -1
        ? _standardId.stringMatch(id) == id
        : _hasText(id.substring(0, separator)) &&
              _hasText(id.substring(separator + 1));
    if (!valid) {
      throw const FormatException('Invalid nutrient ID');
    }
    return Nutrient._(id);
  }

  const Nutrient._(this.id);

  static final _standardId = RegExp(r'^[a-z][a-z0-9_]*$');

  static const energyKcal = Nutrient._('energy_kcal');
  static const energyKj = Nutrient._('energy_kj');
  static const energyAtwaterGeneral = Nutrient._('energy_atwater_general');
  static const energyAtwaterSpecific = Nutrient._('energy_atwater_specific');
  static const protein = Nutrient._('protein');
  static const fat = Nutrient._('fat');
  static const saturatedFat = Nutrient._('saturated_fat');
  static const cholesterol = Nutrient._('cholesterol');
  static const carbohydrates = Nutrient._('carbohydrates');
  static const carbohydrateByDifference = Nutrient._(
    'carbohydrate_by_difference',
  );
  static const sugars = Nutrient._('sugars');
  static const fiber = Nutrient._('fiber');
  static const salt = Nutrient._('salt');
  static const sodium = Nutrient._('sodium');
  static const alcohol = Nutrient._('alcohol');
  static const calcium = Nutrient._('calcium');
  static const iron = Nutrient._('iron');
  static const magnesium = Nutrient._('magnesium');
  static const phosphorus = Nutrient._('phosphorus');
  static const potassium = Nutrient._('potassium');
  static const vitaminB12 = Nutrient._('vitamin_b12');
  static const vitaminC = Nutrient._('vitamin_c');

  final String id;

  @override
  String toString() => id;

  @override
  bool operator ==(Object other) => other is Nutrient && id == other.id;

  @override
  int get hashCode => id.hashCode;
}

/// The kind of reference amount a [NutritionSet] describes.
enum NutritionBasis { standardAmount, serving, custom, unknown }

/// Whether values describe the food as sold or as prepared.
enum PreparationKind { asSold, prepared, other, unknown }

/// The preparation state that a [NutritionSet] describes.
final class PreparationState {
  const PreparationState._(this.kind) : description = null;
  const PreparationState.other(String this.description)
    : kind = PreparationKind.other;

  static const asSold = PreparationState._(PreparationKind.asSold);
  static const prepared = PreparationState._(PreparationKind.prepared);
  static const unknown = PreparationState._(PreparationKind.unknown);

  final PreparationKind kind;
  final String? description;

  factory PreparationState._fromJson(Object value) => switch (value) {
    {'other': final String description} => PreparationState.other(description),
    'as_sold' => asSold,
    'prepared' => prepared,
    'unknown' => unknown,
    _ => throw const FormatException('Invalid preparation state'),
  };

  Object _toJson() =>
      kind == PreparationKind.other ? {'other': description} : _enumCode(kind);
}

/// How a reported nutrient value bounds the actual amount.
enum NutrientQualifierKind {
  lessThan,
  lessThanOrEqual,
  greaterThan,
  greaterThanOrEqual,
  approximate,
  other,
}

/// A qualifier such as "less than" attached to a nutrient value.
final class NutrientQualifier {
  const NutrientQualifier._(this.kind) : description = null;
  const NutrientQualifier.other(String this.description)
    : kind = NutrientQualifierKind.other;

  static const lessThan = NutrientQualifier._(NutrientQualifierKind.lessThan);
  static const lessThanOrEqual = NutrientQualifier._(
    NutrientQualifierKind.lessThanOrEqual,
  );
  static const greaterThan = NutrientQualifier._(
    NutrientQualifierKind.greaterThan,
  );
  static const greaterThanOrEqual = NutrientQualifier._(
    NutrientQualifierKind.greaterThanOrEqual,
  );
  static const approximate = NutrientQualifier._(
    NutrientQualifierKind.approximate,
  );

  final NutrientQualifierKind kind;
  final String? description;

  factory NutrientQualifier._fromJson(Object value) => switch (value) {
    {'other': final String description} => NutrientQualifier.other(description),
    'less_than' => lessThan,
    'less_than_or_equal' => lessThanOrEqual,
    'greater_than' => greaterThan,
    'greater_than_or_equal' => greaterThanOrEqual,
    'approximate' => approximate,
    _ => throw const FormatException('Invalid nutrient qualifier'),
  };

  Object _toJson() => kind == NutrientQualifierKind.other
      ? {'other': description}
      : _enumCode(kind);
}

/// How a nutrient value was obtained.
enum NutrientValueKind {
  reported,
  sourceComputed,
  estimated,
  sdkCalculated,
  unknown,
}

/// Source information for a nutrition set or a specific amount.
final class NutritionSource {
  const NutritionSource({this.name, this.index, this.reference});

  final String? name;
  final BigInt? index;
  final String? reference;

  factory NutritionSource._fromJson(_Json json) => NutritionSource(
    name: json['name'] as String?,
    index: _optional(json['index'], _decodeUint64),
    reference: json['reference'] as String?,
  );

  _Json _toJson() => {
    if (name case final value?) 'name': value,
    if (index case final value?) 'index': _encodeUint64(value),
    if (reference case final value?) 'reference': value,
  };
}

/// One nutrient value with its unit and origin.
final class NutrientAmount {
  NutrientAmount({
    required double value,
    required this.unit,
    this.kind = NutrientValueKind.unknown,
    this.originalKind,
    this.source,
    this.qualifier,
  }) : value = _nonNegative(value, 'Nutrient value');

  /// The nonnegative amount, expressed in [unit].
  final double value;

  /// The unit of [value].
  final Unit unit;

  /// Whether the value was reported, computed or estimated.
  final NutrientValueKind kind;
  final NutrientValueKind? originalKind;

  /// The origin of this specific value, when supplied.
  final NutritionSource? source;

  /// A bound or approximation reported with the value.
  final NutrientQualifier? qualifier;

  factory NutrientAmount._fromJson(_Json json) => NutrientAmount(
    value: _double(json['value']),
    unit: Unit(json['unit'] as String),
    kind: _wireEnum(
      NutrientValueKind.values,
      _defaultIfOmitted(json, 'kind', 'unknown'),
      fallback: NutrientValueKind.unknown,
    ),
    originalKind: _optional(
      json['original_kind'],
      (Object value) => _wireEnum(
        NutrientValueKind.values,
        value,
        fallback: NutrientValueKind.unknown,
      ),
    ),
    source: _optional(json['source'], NutritionSource._fromJson),
    qualifier: _optional(json['qualifier'], NutrientQualifier._fromJson),
  );

  _Json _toJson() => {
    'value': value,
    'unit': unit.code,
    'kind': _enumCode(kind),
    if (originalKind case final value?) 'original_kind': _enumCode(value),
    if (source case final value?) 'source': value._toJson(),
    if (qualifier case final value?) 'qualifier': value._toJson(),
  };
}

double _referenceAmount(double value) =>
    _nonNegative(value, 'Nutrition reference amount');

Map<String, NutrientAmount> _nutrients(Map<String, NutrientAmount> values) =>
    Map.unmodifiable({
      for (final entry in values.entries) Nutrient(entry.key).id: entry.value,
    });

Map<String, NutrientAmount> _decodeNutrients(_Json json) {
  final nutrients = <String, NutrientAmount>{};
  for (final entry in json.entries) {
    if (entry.value case final value?) {
      nutrients[entry.key] = NutrientAmount._fromJson(value as _Json);
    } else {
      // An explicit null omits the measurement and still requires a valid ID.
      Nutrient(entry.key);
    }
  }
  return nutrients;
}

/// Nutrient measurements sharing one source and reference basis.
final class NutritionSet {
  NutritionSet({
    double? amount,
    this.unit,
    this.basis = NutritionBasis.unknown,
    this.preparation = PreparationState.unknown,
    this.source,
    String? servingId,
    this.providerRecommended = false,
    required Map<String, NutrientAmount> nutrients,
  }) : amount = _optional(amount, _referenceAmount),
       servingId = servingId == null
           ? null
           : _requiredText(servingId, 'Serving ID'),
       nutrients = _nutrients(nutrients);

  /// The reference amount, expressed in [unit], when known.
  final double? amount;

  /// The unit of [amount], when known.
  final Unit? unit;

  /// The kind of reference amount these values describe.
  final NutritionBasis basis;
  final PreparationState preparation;
  final NutritionSource? source;
  final String? servingId;
  final bool providerRecommended;

  /// Nutrient amounts keyed by nutrient identifier.
  ///
  /// A missing key means the value is unknown, not zero.
  final Map<String, NutrientAmount> nutrients;

  /// Returns the amount for a nutrient identifier, or null when unknown.
  NutrientAmount? get(String id) => nutrients[id];

  /// Returns the amount for [nutrient], or null when unknown.
  NutrientAmount? getStandard(Nutrient nutrient) => get(nutrient.id);

  NutrientAmount? get energyKcal => getStandard(Nutrient.energyKcal);
  NutrientAmount? get energyKj => getStandard(Nutrient.energyKj);
  NutrientAmount? get energyAtwaterGeneral =>
      getStandard(Nutrient.energyAtwaterGeneral);
  NutrientAmount? get energyAtwaterSpecific =>
      getStandard(Nutrient.energyAtwaterSpecific);
  NutrientAmount? get protein => getStandard(Nutrient.protein);
  NutrientAmount? get fat => getStandard(Nutrient.fat);
  NutrientAmount? get saturatedFat => getStandard(Nutrient.saturatedFat);
  NutrientAmount? get cholesterol => getStandard(Nutrient.cholesterol);
  NutrientAmount? get carbohydrates => getStandard(Nutrient.carbohydrates);
  NutrientAmount? get carbohydrateByDifference =>
      getStandard(Nutrient.carbohydrateByDifference);
  NutrientAmount? get sugars => getStandard(Nutrient.sugars);
  NutrientAmount? get fiber => getStandard(Nutrient.fiber);
  NutrientAmount? get salt => getStandard(Nutrient.salt);
  NutrientAmount? get sodium => getStandard(Nutrient.sodium);
  NutrientAmount? get alcohol => getStandard(Nutrient.alcohol);
  NutrientAmount? get calcium => getStandard(Nutrient.calcium);
  NutrientAmount? get iron => getStandard(Nutrient.iron);
  NutrientAmount? get magnesium => getStandard(Nutrient.magnesium);
  NutrientAmount? get phosphorus => getStandard(Nutrient.phosphorus);
  NutrientAmount? get potassium => getStandard(Nutrient.potassium);
  NutrientAmount? get vitaminB12 => getStandard(Nutrient.vitaminB12);
  NutrientAmount? get vitaminC => getStandard(Nutrient.vitaminC);

  factory NutritionSet._fromJson(_Json json) => NutritionSet(
    amount: _optional(json['amount'], _double),
    unit: _optional(json['unit'], Unit.new),
    basis: _wireEnum(
      NutritionBasis.values,
      _defaultIfOmitted(json, 'basis', 'unknown'),
      fallback: NutritionBasis.unknown,
    ),
    preparation: PreparationState._fromJson(
      _defaultIfOmitted(json, 'preparation', 'unknown') as Object,
    ),
    source: _optional(json['source'], NutritionSource._fromJson),
    servingId: json['serving_id'] as String?,
    providerRecommended:
        _defaultIfOmitted(json, 'provider_recommended', false) as bool,
    nutrients: _decodeNutrients(json['nutrients'] as _Json),
  );

  _Json _toJson() => {
    if (amount case final value?) 'amount': value,
    if (unit case final value?) 'unit': value.code,
    'basis': _enumCode(basis),
    'preparation': preparation._toJson(),
    if (source case final value?) 'source': value._toJson(),
    if (servingId case final value?) 'serving_id': value,
    'provider_recommended': providerRecommended,
    'nutrients': {
      for (final entry in nutrients.entries) entry.key: entry.value._toJson(),
    },
  };
}

/// All nutrition sets for a record, in the order supplied by its provider.
final class Nutrition {
  Nutrition(Iterable<NutritionSet> sets) : sets = List.unmodifiable(sets);

  /// The nutrition sets in provider order.
  final List<NutritionSet> sets;

  /// The preferred set per 100 g, or null when the source has none.
  NutritionSet? get per100g => _standardAmount(Unit.gram);

  /// The preferred set per 100 mL, or null when the source has none.
  NutritionSet? get per100ml => _standardAmount(Unit.milliliter);
  NutritionSet? get perServing =>
      _preferred((set) => set.basis == NutritionBasis.serving);

  NutritionSet? serving(String id) => _preferred(
    (set) => set.basis == NutritionBasis.serving && set.servingId == id,
  );

  NutritionSet? _standardAmount(Unit unit) => _preferred(
    (set) =>
        set.basis == NutritionBasis.standardAmount &&
        set.amount == 100 &&
        set.unit == unit,
  );

  NutritionSet? _preferred(bool Function(NutritionSet) matches) {
    NutritionSet? first;
    for (final set in sets.where(matches)) {
      if (set.providerRecommended) return set;
      first ??= set;
    }
    return first;
  }

  factory Nutrition._fromJson(_Json json) =>
      Nutrition(_list(json['sets'], NutritionSet._fromJson));

  _Json _toJson() => {'sets': sets.map((set) => set._toJson()).toList()};
}

/// A preset selection of food fields.
///
/// [basic] returns identity, name, brands and provenance. Select [nutrition]
/// to include nutrient sets and serving information.
enum DataProfile { basic, nutrition, product, full, custom }

/// An optional food field that a query can request.
enum FoodField {
  brands,
  description,
  manufacturer,
  foodType,
  categories,
  tags,
  nutrition,
  servings,
  ingredients,
  allergens,
  additives,
  media,
  packaging,
  localization,
}

/// How search results are ordered.
enum RankingStrategy {
  defaultOrder,
  providerPriority,
  relevance,
  dataCompleteness,
  custom,
  none,
}

enum LanguageFallback { original, none }

/// Provider failure categories that can trigger alternative-provider fallback.
enum FallbackTrigger {
  network,
  timeout,
  rateLimit,
  providerUnavailable,
  authentication,
  unsupportedOperation,
  parse,
}

/// Configurable alternative-provider fallback when primary providers fail.
final class FallbackConfig {
  FallbackConfig({
    this.enabled = false,
    Iterable<String>? providers,
    Iterable<FallbackTrigger>? triggers,
    this.maxAttempts,
  }) : providers = _copyList(providers),
       triggers = _copySet(triggers) {
    if (this.providers case final values?) {
      final seen = <String>{};
      for (final id in values) {
        _requiredText(id, 'Fallback provider ID');
        if (!seen.add(id)) {
          throw const FormatException('Duplicate fallback provider ID');
        }
      }
    }
    if (maxAttempts case final attempts? when attempts < 0) {
      throw const FormatException('maxAttempts must be nonnegative');
    }
  }

  final bool enabled;
  final List<String>? providers;
  final Set<FallbackTrigger>? triggers;
  final int? maxAttempts;

  factory FallbackConfig._fromJson(_Json json) => FallbackConfig(
    enabled: (json['enabled'] as bool?) ?? false,
    providers: _optional(json['providers'], _strings),
    triggers: _optional(
      json['triggers'],
      (Object value) => _list(
        value,
        (String code) => _wireEnum(FallbackTrigger.values, code),
      ),
    ),
    maxAttempts: json['max_attempts'] as int?,
  );

  _Json _toJson() => {
    'enabled': enabled,
    if (providers case final values?) 'providers': values,
    if (triggers case final values?) 'triggers': values.map(_enumCode).toList(),
    if (maxAttempts case final value?) 'max_attempts': value,
  };
}

/// Source filters for a search. Provider support varies.
final class SearchFilters {
  const SearchFilters({this.brand, this.category, this.country});

  /// Restricts results to a brand.
  final String? brand;

  /// Restricts results to a category.
  final String? category;

  /// Restricts results to a country.
  final String? country;

  factory SearchFilters._fromJson(_Json json) => SearchFilters(
    brand: json['brand'] as String?,
    category: json['category'] as String?,
    country: json['country'] as String?,
  );

  _Json _toJson() => {
    if (brand case final value?) 'brand': value,
    if (category case final value?) 'category': value,
    if (country case final value?) 'country': value,
  };
}

/// Per-request settings. Omitted values inherit applicable configured defaults.
final class QueryOptions {
  QueryOptions({
    Iterable<String>? providers,
    this.profile,
    Iterable<FoodField>? fields,
    Iterable<Nutrient>? nutrients,
    this.includeExtensions,
    this.includeRawData,
    this.pageSize,
    this.language,
    this.languageFallback,
    Iterable<String>? fallbackLanguages,
    this.country,
    this.filters,
    this.ranking,
    Map<String, int>? providerPriorities,
    this.deduplicate,
    this.bypassCache,
    this.fallback,
  }) : providers = _copyList(providers),
       fields = _copySet(fields),
       nutrients = _copySet(nutrients),
       fallbackLanguages = _copyList(fallbackLanguages),
       providerPriorities = providerPriorities == null
           ? null
           : Map.unmodifiable(providerPriorities);

  /// The provider identifiers to query.
  final List<String>? providers;

  /// The preset selection of fields to return.
  final DataProfile? profile;

  /// Individual fields to return.
  final Set<FoodField>? fields;

  /// Individual nutrients to return.
  final Set<Nutrient>? nutrients;
  final bool? includeExtensions;
  final bool? includeRawData;

  /// The number of records to request per page.
  final int? pageSize;

  /// The preferred language for localized text.
  final String? language;
  final LanguageFallback? languageFallback;
  final List<String>? fallbackLanguages;

  /// The country preference for localized data.
  final String? country;

  /// Filters applied to a search.
  final SearchFilters? filters;

  /// The ordering of search results.
  final RankingStrategy? ranking;
  final Map<String, int>? providerPriorities;

  /// Whether to group matching records from different sources.
  final bool? deduplicate;

  /// Whether to skip cached responses.
  final bool? bypassCache;
  final FallbackConfig? fallback;

  factory QueryOptions._fromJson(_Json json) => QueryOptions(
    providers: _optional(json['providers'], _strings),
    profile: _optional(
      json['profile'],
      (String value) => _wireEnum(DataProfile.values, value),
    ),
    fields: _optional(
      json['fields'],
      (Object value) =>
          _list(value, (String code) => _wireEnum(FoodField.values, code)),
    ),
    nutrients: _optional(
      json['nutrients'],
      (Object value) => _list(value, Nutrient.new),
    ),
    includeExtensions: json['include_extensions'] as bool?,
    includeRawData: json['include_raw_data'] as bool?,
    pageSize: json['page_size'] as int?,
    language: json['language'] as String?,
    languageFallback: _optional(
      json['language_fallback'],
      (String value) => _wireEnum(LanguageFallback.values, value),
    ),
    fallbackLanguages: _optional(json['fallback_languages'], _strings),
    country: json['country'] as String?,
    filters: _optional(json['filters'], SearchFilters._fromJson),
    ranking: _optional(
      json['ranking'],
      (String value) => _wireEnum(RankingStrategy.values, value),
    ),
    providerPriorities: (json['provider_priorities'] as _Json?)
        ?.cast<String, int>(),
    deduplicate: json['deduplicate'] as bool?,
    bypassCache: json['bypass_cache'] as bool?,
    fallback: _optional(json['fallback'], FallbackConfig._fromJson),
  );

  _Json _toJson() => {
    if (providers case final values?) 'providers': values,
    if (profile case final value?) 'profile': _enumCode(value),
    if (fields case final values?) 'fields': values.map(_enumCode).toList(),
    if (nutrients case final values?)
      'nutrients': values.map((value) => value.id).toList(),
    if (includeExtensions case final value?) 'include_extensions': value,
    if (includeRawData case final value?) 'include_raw_data': value,
    if (pageSize case final value?) 'page_size': value,
    if (language case final value?) 'language': value,
    if (languageFallback case final value?)
      'language_fallback': _enumCode(value),
    if (fallbackLanguages case final values?) 'fallback_languages': values,
    if (country case final value?) 'country': value,
    if (filters case final value?) 'filters': value._toJson(),
    if (ranking case final value?) 'ranking': _enumCode(value),
    if (providerPriorities case final values?) 'provider_priorities': values,
    if (deduplicate case final value?) 'deduplicate': value,
    if (bypassCache case final value?) 'bypass_cache': value,
    if (fallback case final value?) 'fallback': value._toJson(),
  };
}

/// A stable category for an SDK failure.
enum ErrorCode {
  network,
  timeout,
  rateLimit,
  authentication,
  providerUnavailable,
  unsupportedOperation,
  invalidRequest,
  parse,
  cancelled,
  clientClosed;

  /// The stable cross-language error code.
  String get value => _enumCode(this);
}

/// Why a request was rejected before reaching a provider.
enum InvalidRequestReason {
  emptyQuery,
  emptyProviderSelection,
  invalidProviderId,
  duplicateProvider,
  conflictingProviderSelection,
  unknownProvider,
  disabledProvider,
  noEligibleProvider,
  invalidProviderDefaults,
  missingCustomRanker,
  invalidExternalId,
  emptyBatch,
  invalidLanguage,
  duplicateFallbackLanguage,
  emptyCountry,
  emptyFilter,
}

/// Sanitized details of an [SdkError].
final class ErrorDetails {
  const ErrorDetails({
    this.httpStatus,
    this.retryAfterMillis,
    this.invalidRequest,
  });

  /// The upstream HTTP status, when available.
  final int? httpStatus;
  final BigInt? retryAfterMillis;
  final InvalidRequestReason? invalidRequest;

  /// The retry delay when it can be represented exactly as a Dart duration.
  Duration? get retryAfter {
    final value = retryAfterMillis;
    const maxMillis = _maxSafeInteger ~/ Duration.microsecondsPerMillisecond;
    if (value == null || value.isNegative || value > BigInt.from(maxMillis)) {
      return null;
    }
    return Duration(milliseconds: value.toInt());
  }

  factory ErrorDetails._fromJson(_Json json) => ErrorDetails(
    httpStatus: json['http_status'] as int?,
    retryAfterMillis: _optional(json['retry_after_millis'], _decodeUint64),
    invalidRequest: _optional(
      json['invalid_request'],
      (String value) => _wireEnum(InvalidRequestReason.values, value),
    ),
  );

  _Json _toJson() => {
    if (httpStatus case final value?) 'http_status': value,
    if (retryAfterMillis case final value?)
      'retry_after_millis': _encodeUint64(value),
    if (invalidRequest case final value?) 'invalid_request': _enumCode(value),
  };
}

/// A stable SDK failure with optional sanitized details.
final class SdkError implements Exception {
  const SdkError(this.code, {this.details = const ErrorDetails()});

  /// The failure category.
  final ErrorCode code;

  /// Additional sanitized details.
  final ErrorDetails details;

  factory SdkError._fromJson(_Json json) => SdkError(
    _wireEnum(ErrorCode.values, json['code']),
    details:
        _optional(json['details'], ErrorDetails._fromJson) ??
        const ErrorDetails(),
  );

  _Json _toJson() => {'code': code.value, 'details': details._toJson()};

  @override
  String toString() {
    final reason = details.invalidRequest;
    return reason == null
        ? 'OpenFood SDK: ${code.value}'
        : 'OpenFood SDK: ${code.value} (${_enumCode(reason)})';
  }
}

/// One primary source record with independent alternative records.
final class FoodGroup {
  FoodGroup({required this.primary, Iterable<Food> alternatives = const []})
    : alternatives = List.unmodifiable(alternatives);

  /// The highest-ranked record in the group.
  final Food primary;

  /// Matching records from other sources, kept separate and unmerged.
  final List<Food> alternatives;

  factory FoodGroup._fromJson(_Json json) => FoodGroup(
    primary: Food.fromJson(json['primary'] as _Json),
    alternatives: _list(json['alternatives'] ?? const [], Food.fromJson),
  );

  _Json _toJson() => {
    'primary': primary.toJson(),
    'alternatives': alternatives.map((food) => food.toJson()).toList(),
  };
}

/// Whether a provider succeeded, partially succeeded or failed.
enum ProviderOutcomeStatus { success, partial, failed }

/// The result reported for one provider in an operation.
sealed class ProviderOutcome {
  const ProviderOutcome();

  const factory ProviderOutcome.success({
    required int retrievedCount,
    BigInt? totalCount,
  }) = ProviderSuccess;
  const factory ProviderOutcome.partial({
    required int retrievedCount,
    BigInt? totalCount,
    required SdkError error,
  }) = ProviderPartial;
  const factory ProviderOutcome.failed({required SdkError error}) =
      ProviderFailure;

  ProviderOutcomeStatus get status;
  int? get retrievedCount => null;
  BigInt? get totalCount => null;
  SdkError? get error => null;

  factory ProviderOutcome._fromJson(_Json json) => switch (json['status']) {
    'success' => ProviderOutcome.success(
      retrievedCount: json['retrieved_count'] as int,
      totalCount: _optional(json['total_count'], _decodeUint64),
    ),
    'partial' => ProviderOutcome.partial(
      retrievedCount: json['retrieved_count'] as int,
      totalCount: _optional(json['total_count'], _decodeUint64),
      error: SdkError._fromJson(json['error'] as _Json),
    ),
    'failed' => ProviderOutcome.failed(
      error: SdkError._fromJson(json['error'] as _Json),
    ),
    _ => throw const FormatException('Invalid provider outcome'),
  };

  _Json _toJson() => {
    'status': _enumCode(status),
    if (retrievedCount case final value?) 'retrieved_count': value,
    if (totalCount case final value?) 'total_count': _encodeUint64(value),
    if (error case final value?) 'error': value._toJson(),
  };
}

/// A provider that completed without errors.
final class ProviderSuccess extends ProviderOutcome {
  const ProviderSuccess({required this.retrievedCount, this.totalCount});

  @override
  ProviderOutcomeStatus get status => ProviderOutcomeStatus.success;
  @override
  final int retrievedCount;
  @override
  final BigInt? totalCount;
}

/// A provider that returned records along with an error.
final class ProviderPartial extends ProviderOutcome {
  const ProviderPartial({
    required this.retrievedCount,
    this.totalCount,
    required this.error,
  });

  @override
  ProviderOutcomeStatus get status => ProviderOutcomeStatus.partial;
  @override
  final int retrievedCount;
  @override
  final BigInt? totalCount;
  @override
  final SdkError error;
}

/// A provider that returned no records because of an error.
final class ProviderFailure extends ProviderOutcome {
  const ProviderFailure({required this.error});

  @override
  ProviderOutcomeStatus get status => ProviderOutcomeStatus.failed;
  @override
  final SdkError error;
}

/// The outcome of one provider in a search or lookup.
final class ProviderResult {
  const ProviderResult({required this.providerId, required this.outcome});

  /// The provider that produced [outcome].
  final String providerId;
  final ProviderOutcome outcome;

  factory ProviderResult._fromJson(_Json json) => ProviderResult(
    providerId: json['provider_id'] as String,
    outcome: ProviderOutcome._fromJson(json['outcome'] as _Json),
  );

  _Json _toJson() => {'provider_id': providerId, 'outcome': outcome._toJson()};
}

bool _hasPartialProviderResults(List<ProviderResult> results) =>
    results.any((result) => result.outcome.error != null) &&
    results.any((result) => result.outcome is! ProviderFailure);

/// Cooperative cancellation token or signal accepted by paginated lookups.
abstract interface class RequestCancellation {
  bool get isCancelled;
  Future<void> get whenCancelled;
}

/// One page of grouped search records and their provider outcomes.
final class SearchResult {
  SearchResult({
    required Iterable<FoodGroup> items,
    this.totalCount,
    required this.hasNextPage,
    required Iterable<ProviderResult> providerResults,
    Future<SearchResult?> Function(RequestCancellation? cancellation)? nextPage,
  }) : items = List.unmodifiable(items),
       providerResults = List.unmodifiable(providerResults),
       _nextPage = nextPage;

  /// The grouped records on this page.
  final List<FoodGroup> items;
  final BigInt? totalCount;

  /// Whether [nextPage] can return more records.
  final bool hasNextPage;

  /// The outcome of each queried provider.
  final List<ProviderResult> providerResults;
  final Future<SearchResult?> Function(RequestCancellation? cancellation)?
  _nextPage;

  bool get isPartial => _hasPartialProviderResults(providerResults);

  /// Retrieves another page on demand, or returns null when exhausted.
  Future<SearchResult?> nextPage({RequestCancellation? cancellation}) async =>
      hasNextPage ? _nextPage?.call(cancellation) : null;

  factory SearchResult._fromJson(
    _Json json, {
    Future<SearchResult?> Function(RequestCancellation? cancellation)? nextPage,
  }) => SearchResult(
    items: _list(json['items'], FoodGroup._fromJson),
    totalCount: _optional(json['total_count'], _decodeUint64),
    hasNextPage: json['has_next_page'] as bool,
    providerResults: _list(json['provider_results'], ProviderResult._fromJson),
    nextPage: nextPage,
  );

  _Json _toJson() => {
    'items': items.map((item) => item._toJson()).toList(),
    'total_count': _optional(totalCount, _encodeUint64),
    'has_next_page': hasNextPage,
    'provider_results': providerResults
        .map((result) => result._toJson())
        .toList(),
  };
}

/// Grouped matches and outcomes, including successful empty lookups.
final class LookupResult {
  LookupResult({
    required Iterable<FoodGroup> items,
    required Iterable<ProviderResult> providerResults,
  }) : items = List.unmodifiable(items),
       providerResults = List.unmodifiable(providerResults);

  /// The grouped matches, empty when nothing was found.
  final List<FoodGroup> items;

  /// The outcome of each queried provider.
  final List<ProviderResult> providerResults;

  bool get isPartial => _hasPartialProviderResults(providerResults);

  factory LookupResult._fromJson(_Json json) => LookupResult(
    items: _list(json['items'], FoodGroup._fromJson),
    providerResults: _list(json['provider_results'], ProviderResult._fromJson),
  );

  _Json _toJson() => {
    'items': items.map((item) => item._toJson()).toList(),
    'provider_results': providerResults
        .map((result) => result._toJson())
        .toList(),
  };
}

/// Whether a batch item was found.
enum BatchItemStatus { found, notFound, failed }

/// The result of looking up one batch item.
sealed class BatchItemOutcome {
  const BatchItemOutcome();

  const factory BatchItemOutcome.found({required Food food}) = BatchFound;
  const factory BatchItemOutcome.notFound() = BatchNotFound;
  const factory BatchItemOutcome.failed({required SdkError error}) =
      BatchFailure;

  BatchItemStatus get status;
  Food? get food => null;
  SdkError? get error => null;

  factory BatchItemOutcome._fromJson(_Json json) => switch (json['status']) {
    'found' => BatchItemOutcome.found(
      food: Food.fromJson(json['food'] as _Json),
    ),
    'not_found' => const BatchItemOutcome.notFound(),
    'failed' => BatchItemOutcome.failed(
      error: SdkError._fromJson(json['error'] as _Json),
    ),
    _ => throw const FormatException('Invalid batch item outcome'),
  };

  _Json _toJson() => {
    'status': _enumCode(status),
    if (food case final value?) 'food': value.toJson(),
    if (error case final value?) 'error': value._toJson(),
  };
}

/// A batch item with a matching record.
final class BatchFound extends BatchItemOutcome {
  const BatchFound({required this.food});

  @override
  BatchItemStatus get status => BatchItemStatus.found;
  @override
  final Food food;
}

/// A batch item without a matching record.
final class BatchNotFound extends BatchItemOutcome {
  const BatchNotFound();

  @override
  BatchItemStatus get status => BatchItemStatus.notFound;
}

/// A batch item whose lookup failed.
final class BatchFailure extends BatchItemOutcome {
  const BatchFailure({required this.error});

  @override
  BatchItemStatus get status => BatchItemStatus.failed;
  @override
  final SdkError error;
}

/// One requested identifier and its outcome.
final class BatchItem {
  const BatchItem({required this.externalId, required this.outcome});

  final String externalId;
  final BatchItemOutcome outcome;

  factory BatchItem._fromJson(_Json json) => BatchItem(
    externalId: json['external_id'] as String,
    outcome: BatchItemOutcome._fromJson(json['outcome'] as _Json),
  );

  _Json _toJson() => {'external_id': externalId, 'outcome': outcome._toJson()};
}

/// Batch outcomes appear in request order, with duplicates preserved.
final class BatchResult {
  BatchResult({required this.providerId, required Iterable<BatchItem> items})
    : items = List.unmodifiable(items);

  final String providerId;
  final List<BatchItem> items;

  bool get isPartial =>
      items.any((item) => item.outcome is BatchFailure) &&
      items.any((item) => item.outcome is! BatchFailure);

  factory BatchResult._fromJson(_Json json) => BatchResult(
    providerId: json['provider_id'] as String,
    items: _list(json['items'], BatchItem._fromJson),
  );

  _Json _toJson() => {
    'provider_id': providerId,
    'items': items.map((item) => item._toJson()).toList(),
  };
}

/// How a provider supports batch lookups.
enum BatchSupport { native, sdkEmulated, unsupported }

/// The last known availability of a provider.
enum ProviderStatus { unknown, available, unavailable, rateLimited }

/// The search filters a provider supports.
final class FilterCapabilities {
  const FilterCapabilities({
    this.brand = false,
    this.category = false,
    this.country = false,
  });

  final bool brand;
  final bool category;
  final bool country;

  factory FilterCapabilities._fromJson(_Json json) => FilterCapabilities(
    brand: (json['brand'] as bool?) ?? false,
    category: (json['category'] as bool?) ?? false,
    country: (json['country'] as bool?) ?? false,
  );

  _Json _toJson() => {'brand': brand, 'category': category, 'country': country};
}

/// The localization preferences a provider supports.
final class LocalizationCapabilities {
  const LocalizationCapabilities({this.language = false, this.country = false});

  final bool language;
  final bool country;

  factory LocalizationCapabilities._fromJson(_Json json) =>
      LocalizationCapabilities(
        language: (json['language'] as bool?) ?? false,
        country: (json['country'] as bool?) ?? false,
      );

  _Json _toJson() => {'language': language, 'country': country};
}

/// Limits a provider places on the use of its data.
final class ProviderRestrictions {
  const ProviderRestrictions({
    this.allowCaching = false,
    this.allowRawData = false,
    this.allowExtensions = false,
  });

  final bool allowCaching;
  final bool allowRawData;
  final bool allowExtensions;

  factory ProviderRestrictions._fromJson(_Json json) => ProviderRestrictions(
    allowCaching: (json['allow_caching'] as bool?) ?? false,
    allowRawData: (json['allow_raw_data'] as bool?) ?? false,
    allowExtensions: (json['allow_extensions'] as bool?) ?? false,
  );

  _Json _toJson() => {
    'allow_caching': allowCaching,
    'allow_raw_data': allowRawData,
    'allow_extensions': allowExtensions,
  };
}

/// The operations and limits a provider declares.
///
/// The client uses these values to route requests.
final class ProviderCapabilities {
  const ProviderCapabilities({
    this.textSearch = false,
    this.barcodeLookup = false,
    this.idLookup = false,
    this.batchLookup = false,
    this.pagination = false,
    this.upstreamFieldSelection = false,
    this.filters = const FilterCapabilities(),
    this.localization = const LocalizationCapabilities(),
    this.maxPageSize,
    this.maxBatchSize,
    this.restrictions = const ProviderRestrictions(),
  });

  final bool textSearch;
  final bool barcodeLookup;
  final bool idLookup;
  final bool batchLookup;
  final bool pagination;
  final bool upstreamFieldSelection;
  final FilterCapabilities filters;
  final LocalizationCapabilities localization;
  final int? maxPageSize;
  final int? maxBatchSize;
  final ProviderRestrictions restrictions;

  BatchSupport get batchSupport {
    if (batchLookup) return BatchSupport.native;
    return idLookup ? BatchSupport.sdkEmulated : BatchSupport.unsupported;
  }

  factory ProviderCapabilities._fromJson(_Json json) => ProviderCapabilities(
    textSearch: (json['text_search'] as bool?) ?? false,
    barcodeLookup: (json['barcode_lookup'] as bool?) ?? false,
    idLookup: (json['id_lookup'] as bool?) ?? false,
    batchLookup: (json['batch_lookup'] as bool?) ?? false,
    pagination: (json['pagination'] as bool?) ?? false,
    upstreamFieldSelection:
        (json['upstream_field_selection'] as bool?) ?? false,
    filters:
        _optional(json['filters'], FilterCapabilities._fromJson) ??
        const FilterCapabilities(),
    localization:
        _optional(json['localization'], LocalizationCapabilities._fromJson) ??
        const LocalizationCapabilities(),
    maxPageSize: json['max_page_size'] as int?,
    maxBatchSize: json['max_batch_size'] as int?,
    restrictions:
        _optional(json['restrictions'], ProviderRestrictions._fromJson) ??
        const ProviderRestrictions(),
  );

  _Json _toJson() => {
    'text_search': textSearch,
    'barcode_lookup': barcodeLookup,
    'id_lookup': idLookup,
    'batch_lookup': batchLookup,
    'pagination': pagination,
    'upstream_field_selection': upstreamFieldSelection,
    'filters': filters._toJson(),
    'localization': localization._toJson(),
    if (maxPageSize case final value?) 'max_page_size': value,
    if (maxBatchSize case final value?) 'max_batch_size': value,
    'restrictions': restrictions._toJson(),
  };
}

/// The registration state of one provider.
final class ProviderInfo {
  const ProviderInfo({
    required this.id,
    required this.enabled,
    required this.priority,
    required this.capabilities,
    required this.status,
  });

  final String id;
  final bool enabled;
  final int priority;
  final ProviderCapabilities capabilities;
  final ProviderStatus status;

  factory ProviderInfo._fromJson(_Json json) => ProviderInfo(
    id: json['id'] as String,
    enabled: json['enabled'] as bool,
    priority: json['priority'] as int,
    capabilities: ProviderCapabilities._fromJson(json['capabilities'] as _Json),
    status: _wireEnum(ProviderStatus.values, json['status']),
  );

  _Json _toJson() => {
    'id': id,
    'enabled': enabled,
    'priority': priority,
    'capabilities': capabilities._toJson(),
    'status': _enumCode(status),
  };
}

/// JSON conversion at the Dart facade boundary.
abstract final class ModelCodec {
  static BigInt decodeUint64(Object value) => _decodeUint64(value);
  static Object encodeUint64(BigInt value) => _encodeUint64(value);

  static QueryOptions decodeQueryOptions(_Json value) =>
      QueryOptions._fromJson(value);
  static _Json encodeQueryOptions(QueryOptions value) => value._toJson();

  static SearchFilters decodeSearchFilters(_Json value) =>
      SearchFilters._fromJson(value);
  static _Json encodeSearchFilters(SearchFilters value) => value._toJson();

  static SearchResult decodeSearchResult(
    _Json value, {
    Future<SearchResult?> Function(RequestCancellation? cancellation)? nextPage,
  }) => SearchResult._fromJson(value, nextPage: nextPage);
  static _Json encodeSearchResult(SearchResult value) => value._toJson();

  static LookupResult decodeLookupResult(_Json value) =>
      LookupResult._fromJson(value);
  static _Json encodeLookupResult(LookupResult value) => value._toJson();

  static BatchResult decodeBatchResult(_Json value) =>
      BatchResult._fromJson(value);
  static _Json encodeBatchResult(BatchResult value) => value._toJson();

  static BatchItem decodeBatchItem(_Json value) => BatchItem._fromJson(value);
  static _Json encodeBatchItem(BatchItem value) => value._toJson();

  static SdkError decodeSdkError(_Json value) => SdkError._fromJson(value);
  static _Json encodeSdkError(SdkError value) => value._toJson();

  static ProviderCapabilities decodeProviderCapabilities(_Json value) =>
      ProviderCapabilities._fromJson(value);
  static _Json encodeProviderCapabilities(ProviderCapabilities value) =>
      value._toJson();

  static ProviderInfo decodeProviderInfo(_Json value) =>
      ProviderInfo._fromJson(value);
  static _Json encodeProviderInfo(ProviderInfo value) => value._toJson();

  static Nutrition decodeNutrition(_Json value) => Nutrition._fromJson(value);
  static _Json encodeNutrition(Nutrition value) => value._toJson();

  static NutritionSet decodeNutritionSet(_Json value) =>
      NutritionSet._fromJson(value);
  static _Json encodeNutritionSet(NutritionSet value) => value._toJson();

  static NutrientAmount decodeNutrientAmount(_Json value) =>
      NutrientAmount._fromJson(value);
  static _Json encodeNutrientAmount(NutrientAmount value) => value._toJson();
}
