import {
  array, boolean, defaulted, dictionary, i32, integer, invalid, json, nonNegativeNumber, nonzeroU32,
  number, object, optional, ownValue, record, strictRecord, strings, text, u32, u64,
  type Codec, type Decoded, type JsonValue,
} from "./models/wire.js";

export type { JsonValue } from "./models/wire.js";

/** Immutable, extensible measurement unit. Custom source codes remain intact. */
export class Unit {
  static readonly kilogram = new Unit("kg");
  static readonly gram = new Unit("g");
  static readonly milligram = new Unit("mg");
  static readonly microgram = new Unit("µg");
  static readonly liter = new Unit("L");
  static readonly milliliter = new Unit("mL");
  static readonly kilocalorie = new Unit("kcal");
  static readonly kilojoule = new Unit("kJ");
  static readonly internationalUnit = new Unit("IU");

  constructor(readonly code: string) {
    // Rust's whitespace set differs from String.trim(), including at U+FEFF.
    if (typeof code !== "string" || code === "" ||
        /^\p{White_Space}|\p{White_Space}$|\p{Cc}/u.test(code)) {
      invalid("an unpadded unit code without control characters");
    }
    Object.freeze(this);
  }

  toString(): string {
    return this.code;
  }

  equals(other: unknown): boolean {
    return other instanceof Unit && this.code === other.code;
  }

  toJSON(): string {
    return this.code;
  }
}

const unit: Codec<Unit> = {
  read: (value) => new Unit(text.read(value)),
  write: (value) => value instanceof Unit ? value.code : invalid("an OpenFood Unit"),
};

const identity = record({ providerId: text, externalId: text, gtin: optional(text) });
export type FoodIdentity = Decoded<typeof identity>;

// Use text rather than Date so UTC timestamps keep sub-millisecond precision.
const provenance = record({
  retrievedAt: text,
  sourceUrl: optional(text),
  license: optional(text),
  updatedAt: optional(text),
});
export type Provenance = Decoded<typeof provenance>;

const source = record({ name: optional(text), index: optional(u64), reference: optional(text) });
export type NutritionSource = Decoded<typeof source>;

const knownBasis = strings("standard_amount", "serving", "custom", "unknown");
const basis: Codec<Decoded<typeof knownBasis>> = {
  read(value) {
    const name = text.read(value);
    switch (name) {
      case "standard_amount": case "serving": case "custom": return name;
      default: return "unknown";
    }
  },
  write: knownBasis.write,
};
const preparationKind = strings("as_sold", "prepared", "unknown");
const qualifierKind = strings("less_than", "less_than_or_equal", "greater_than",
  "greater_than_or_equal", "approximate");
const knownValueKind = strings("reported", "source_computed", "estimated", "sdk_calculated", "unknown");
const valueKind: Codec<Decoded<typeof knownValueKind>> = {
  read(value) {
    const name = text.read(value);
    switch (name) {
      case "reported": case "source_computed": case "estimated": case "sdk_calculated": return name;
      default: return "unknown";
    }
  },
  write: knownValueKind.write,
};

function withOther<T extends string>(known: Codec<T>): Codec<T | { readonly other: string }> {
  const other = record({ other: text });
  return {
    read: (value) => typeof value === "string" ? known.read(value) : other.read(value),
    write: (value) => typeof value === "string" ? known.write(value) : other.write(value),
  };
}

const preparation = withOther(preparationKind);
const qualifier = withOther(qualifierKind);
export type NutritionBasis = Decoded<typeof basis>;
export type PreparationState = Decoded<typeof preparation>;
export type NutrientQualifier = Decoded<typeof qualifier>;
export type NutrientValueKind = Decoded<typeof valueKind>;

const nutrientAmount = record({
  value: nonNegativeNumber,
  unit,
  kind: defaulted(valueKind, "unknown"),
  originalKind: optional(valueKind),
  source: optional(source),
  qualifier: optional(qualifier),
});
export type NutrientAmount = Decoded<typeof nutrientAmount>;

const nutrients: Codec<Readonly<Partial<Record<string, NutrientAmount>>>> = {
  read(value) {
    const result = Object.create(null) as Record<string, NutrientAmount>;
    for (const [key, item] of Object.entries(object(value))) {
      if (item !== null) result[key] = nutrientAmount.read(item);
    }
    return Object.freeze(result);
  },
  write(value) {
    return Object.fromEntries(Object.entries(object(value))
      .filter(([, item]) => item !== undefined)
      .map(([key, item]) => [key, nutrientAmount.write(item)]));
  },
};

const nutritionSet = record({
  amount: optional(nonNegativeNumber),
  unit: optional(unit),
  basis: defaulted(basis, "unknown"),
  preparation: defaulted(preparation, "unknown"),
  source: optional(source),
  servingId: optional(text),
  providerRecommended: defaulted(boolean, false),
  nutrients,
});
export type NutritionSet = Decoded<typeof nutritionSet>;

const nutrition = record({ sets: array(nutritionSet) });
export type Nutrition = Decoded<typeof nutrition>;

function preferredNutritionSet(
  nutritionValue: Nutrition,
  matches: (set: NutritionSet) => boolean,
): NutritionSet | undefined {
  let first: NutritionSet | undefined;
  for (const set of nutritionValue.sets) {
    if (!matches(set)) continue;
    if (set.providerRecommended) return set;
    first ??= set;
  }
  return first;
}

export function per100g(nutritionValue: Nutrition): NutritionSet | undefined {
  return preferredNutritionSet(
    nutritionValue,
    (set) => set.basis === "standard_amount" && set.amount === 100 && set.unit?.equals(Unit.gram) === true,
  );
}

export function per100ml(nutritionValue: Nutrition): NutritionSet | undefined {
  return preferredNutritionSet(
    nutritionValue,
    (set) => set.basis === "standard_amount" && set.amount === 100 && set.unit?.equals(Unit.milliliter) === true,
  );
}

export function perServing(nutritionValue: Nutrition): NutritionSet | undefined {
  return preferredNutritionSet(nutritionValue, (set) => set.basis === "serving");
}

export function serving(nutritionValue: Nutrition, servingId: string): NutritionSet | undefined {
  return preferredNutritionSet(
    nutritionValue,
    (set) => set.basis === "serving" && set.servingId === servingId,
  );
}

export function decodeNutritionSet(value: unknown): NutritionSet {
  return nutritionSet.read(value);
}

export function encodeNutrition(nutritionValue: Nutrition): JsonValue {
  return nutrition.write(nutritionValue);
}

/** Stable registry IDs, with dynamic lookup still available for newer source IDs. */
export const nutrientIds = Object.freeze({
  energyKcal: "energy_kcal",
  energyKj: "energy_kj",
  energyAtwaterGeneral: "energy_atwater_general",
  energyAtwaterSpecific: "energy_atwater_specific",
  protein: "protein",
  fat: "fat",
  saturatedFat: "saturated_fat",
  cholesterol: "cholesterol",
  carbohydrates: "carbohydrates",
  carbohydrateByDifference: "carbohydrate_by_difference",
  sugars: "sugars",
  fiber: "fiber",
  salt: "salt",
  sodium: "sodium",
  alcohol: "alcohol",
  calcium: "calcium",
  iron: "iron",
  magnesium: "magnesium",
  phosphorus: "phosphorus",
  potassium: "potassium",
  vitaminB12: "vitamin_b12",
  vitaminC: "vitamin_c",
} as const);
export type StandardNutrientId = (typeof nutrientIds)[keyof typeof nutrientIds];

export function getNutrient(set: NutritionSet, id: string): NutrientAmount | undefined {
  return Object.prototype.hasOwnProperty.call(set.nutrients, id) ? set.nutrients[id] : undefined;
}

export function standardNutrients(set: NutritionSet): {
  readonly [K in keyof typeof nutrientIds]: NutrientAmount | undefined;
} {
  return Object.freeze(Object.fromEntries(Object.entries(nutrientIds)
    .map(([key, id]) => [key, getNutrient(set, id)]))) as {
      readonly [K in keyof typeof nutrientIds]: NutrientAmount | undefined;
    };
}

const knownFoodType = strings("generic", "branded", "prepared", "restaurant", "supplement",
  "other", "unknown");
export type FoodType = Decoded<typeof knownFoodType>;
const foodType: Codec<FoodType> = {
  read(value) {
    const name = text.read(value);
    switch (name) {
      case "generic": case "branded": case "prepared": case "restaurant":
      case "supplement": case "other": return name;
      default: return "unknown";
    }
  },
  write: knownFoodType.write,
};

const servingRecord = record({
  id: text, amount: number, unit, weightG: optional(number), volumeMl: optional(number),
  description: optional(text),
});
export type Serving = Decoded<typeof servingRecord>;

const ingredients = record({ text: optional(text), items: optional(array(text)) });
const allergens = record({ contains: optional(array(text)), traces: optional(array(text)) });
const image = record({
  url: text, role: optional(text), language: optional(text), license: optional(text),
});
const packaging = record({ shape: optional(text), material: optional(text), quantity: optional(text) });
const localizedFood = record({
  name: optional(text), description: optional(text), ingredientsText: optional(text),
});
const localization = record({
  language: optional(text),
  variants: defaulted(
    dictionary(localizedFood),
    Object.freeze(Object.create(null)) as Readonly<Record<string, LocalizedFood>>,
  ),
});
export type Ingredients = Decoded<typeof ingredients>;
export type Allergens = Decoded<typeof allergens>;
export type FoodImage = Decoded<typeof image>;
export type Packaging = Decoded<typeof packaging>;
export type LocalizedFood = Decoded<typeof localizedFood>;
export type Localization = Decoded<typeof localization>;

const foodFields = record({
  identity,
  name: text,
  provenance,
  brands: optional(array(text)),
  description: optional(text),
  manufacturer: optional(text),
  foodType: optional(foodType),
  categories: optional(array(text)),
  tags: optional(array(text)),
  nutrition: optional(nutrition),
  servings: optional(array(servingRecord)),
  ingredients: optional(ingredients),
  allergens: optional(allergens),
  additives: optional(array(text)),
  media: optional(array(image)),
  packaging: optional(array(packaging)),
  localization: optional(localization),
  extensions: optional(dictionary(dictionary(json))),
  rawData: optional(text),
});

export type Food = Decoded<typeof foodFields>;

const foodModel: Codec<Food> = {
  read(value) {
    const { extensions, rawData, ...publicFields } = foodFields.read(value);
    // These fields are opt-in and intentionally absent from ordinary inspection.
    if (extensions !== undefined) {
      Object.defineProperty(publicFields, "extensions", { value: extensions });
    }
    if (rawData !== undefined) {
      Object.defineProperty(publicFields, "rawData", { value: rawData });
    }
    return Object.freeze(publicFields);
  },
  write: foodFields.write,
};

export function decodeFood(value: unknown): Food {
  return foodModel.read(value);
}

export function encodeFood(food: Food): JsonValue {
  return foodModel.write(food);
}

const dataProfile = strings("basic", "nutrition", "product", "full", "custom");
const foodField = strings("brands", "description", "manufacturer", "food_type", "categories",
  "tags", "nutrition", "servings", "ingredients", "allergens", "additives", "media", "packaging",
  "localization");
const rankingStrategy = strings("default", "provider_priority", "relevance", "data_completeness",
  "custom", "none");
const languageFallback = strings("original", "none");
const fallbackTrigger = strings("network", "timeout", "rate_limit", "provider_unavailable",
  "authentication", "unsupported_operation", "parse");
const fallbackConfig = strictRecord({
  enabled: defaulted(boolean, false),
  providers: optional(array(text)),
  triggers: optional(array(fallbackTrigger)),
  maxAttempts: optional(nonzeroU32),
});
const searchFilters = strictRecord({ brand: optional(text), category: optional(text), country: optional(text) });
export type DataProfile = Decoded<typeof dataProfile>;
export type FoodField = Decoded<typeof foodField>;
export type RankingStrategy = Decoded<typeof rankingStrategy>;
export type LanguageFallback = Decoded<typeof languageFallback>;
export type FallbackTrigger = Decoded<typeof fallbackTrigger>;
export type FallbackConfig = Decoded<typeof fallbackConfig>;
export type SearchFilters = Decoded<typeof searchFilters>;

const queryOptions = strictRecord({
  providers: optional(array(text)),
  profile: optional(dataProfile),
  fields: optional(array(foodField)),
  nutrients: optional(array(text)),
  includeExtensions: optional(boolean),
  includeRawData: optional(boolean),
  pageSize: optional(nonzeroU32),
  language: optional(text),
  languageFallback: optional(languageFallback),
  fallbackLanguages: optional(array(text)),
  country: optional(text),
  filters: optional(searchFilters),
  ranking: optional(rankingStrategy),
  providerPriorities: optional(dictionary(i32)),
  deduplicate: optional(boolean),
  bypassCache: optional(boolean),
  fallback: optional(fallbackConfig),
});

export type QueryOptions = Decoded<typeof queryOptions>;

export function decodeQueryOptions(value: unknown): QueryOptions {
  return queryOptions.read(value);
}

export function encodeQueryOptions(options: QueryOptions): JsonValue {
  return queryOptions.write(options);
}

const errorCode = strings("network", "timeout", "rate_limit", "authentication", "provider_unavailable",
  "unsupported_operation", "invalid_request", "parse", "cancelled", "client_closed");
const invalidRequest = strings("empty_query", "empty_provider_selection", "invalid_provider_id",
  "duplicate_provider", "conflicting_provider_selection", "unknown_provider", "disabled_provider",
  "no_eligible_provider", "invalid_provider_defaults", "missing_custom_ranker", "invalid_external_id",
  "empty_batch", "invalid_language", "duplicate_fallback_language", "empty_country", "empty_filter");
const errorDetails = record({
  httpStatus: optional(integer(0, 0xffff)),
  retryAfterMillis: optional(u64),
  invalidRequest: optional(invalidRequest),
});
export type ErrorCode = Decoded<typeof errorCode>;
export type InvalidRequestReason = Decoded<typeof invalidRequest>;
export type ErrorDetails = Decoded<typeof errorDetails>;

/** A typed SDK failure. Diagnostics contain no upstream free-form text. */
export class SdkError extends Error {
  override readonly name = "SdkError";
  readonly code: ErrorCode;
  readonly details: ErrorDetails;

  constructor(code: ErrorCode, details: ErrorDetails = {}) {
    const validatedCode = errorCode.read(code);
    const validatedDetails = errorDetails.read(errorDetails.write(details));
    const reason = validatedDetails.invalidRequest;
    const suffix = reason === undefined || reason === null
      ? ""
      : ` (${reason.replaceAll("_", " ")})`;
    super(`OpenFood ${validatedCode.replaceAll("_", " ")}${suffix}`);
    this.code = validatedCode;
    this.details = validatedDetails;
  }
}

const errorRecord = record({ code: errorCode, details: defaulted(errorDetails, Object.freeze({})) });
const sdkError: Codec<SdkError> = {
  read(value) {
    const error = errorRecord.read(value);
    return new SdkError(error.code, error.details);
  },
  write: errorRecord.write,
};

export function decodeSdkError(value: unknown): SdkError {
  return sdkError.read(value);
}

export function encodeSdkError(error: SdkError): JsonValue {
  return sdkError.write(error);
}

function byStatus<const T extends Readonly<Record<string, Codec<unknown>>>>(
  variants: T,
): Codec<Decoded<T[keyof T]>> {
  function choose(value: unknown): Codec<Decoded<T[keyof T]>> {
    const status = text.read(ownValue(object(value), "status"));
    return Object.prototype.hasOwnProperty.call(variants, status)
      ? variants[status] as Codec<Decoded<T[keyof T]>>
      : invalid("a known outcome status");
  }
  return {
    read: (value) => choose(value).read(value),
    write: (value) => choose(value).write(value),
  };
}

const foodGroup = record({ primary: foodModel, alternatives: defaulted(array(foodModel), Object.freeze([])) });
const counts = { retrievedCount: u32, totalCount: optional(u64) };
const providerOutcome = byStatus({
  success: record({ status: strings("success"), ...counts }),
  partial: record({ status: strings("partial"), ...counts, error: sdkError }),
  failed: record({ status: strings("failed"), error: sdkError }),
});
const providerResult = record({ providerId: text, outcome: providerOutcome });
const lookupFields = { items: array(foodGroup), providerResults: array(providerResult) };
const lookupResult = record(lookupFields);
const searchResult = record({ ...lookupFields, totalCount: optional(u64), hasNextPage: boolean });
const batchItem = record({
  externalId: text,
  outcome: byStatus({
    found: record({ status: strings("found"), food: foodModel }),
    not_found: record({ status: strings("not_found") }),
    failed: record({ status: strings("failed"), error: sdkError }),
  }),
});
const batchResult = record({ providerId: text, items: array(batchItem) });
export type FoodGroup = Decoded<typeof foodGroup>;
export type ProviderOutcome = Decoded<typeof providerOutcome>;
export type ProviderResult = Decoded<typeof providerResult>;
export type LookupResult = Decoded<typeof lookupResult>;
export type SearchResult = Decoded<typeof searchResult>;
export type BatchItem = Decoded<typeof batchItem>;
export type BatchItemOutcome = BatchItem["outcome"];
export type BatchResult = Decoded<typeof batchResult>;

export function decodeSearchResult(value: unknown): SearchResult {
  return searchResult.read(value);
}

export function decodeLookupResult(value: unknown): LookupResult {
  return lookupResult.read(value);
}

export function decodeBatchResult(value: unknown): BatchResult {
  return batchResult.read(value);
}

export function encodeBatchItem(item: BatchItem): JsonValue {
  return batchItem.write(item);
}

const providerStatus = strings("unknown", "available", "unavailable", "rate_limited");
const filterCapabilities = strictRecord({ brand: boolean, category: boolean, country: boolean });
const localizationCapabilities = strictRecord({ language: boolean, country: boolean });
const restrictions = strictRecord({ allowCaching: boolean, allowRawData: boolean, allowExtensions: boolean });
const capabilities = strictRecord({
  textSearch: boolean,
  barcodeLookup: boolean,
  idLookup: boolean,
  batchLookup: boolean,
  pagination: boolean,
  upstreamFieldSelection: boolean,
  filters: filterCapabilities,
  localization: localizationCapabilities,
  maxPageSize: optional(nonzeroU32),
  maxBatchSize: optional(nonzeroU32),
  restrictions,
});
const providerInfo = record({ id: text, enabled: boolean, priority: i32, capabilities, status: providerStatus });
export type ProviderInfo = Decoded<typeof providerInfo>;
export type ProviderStatus = Decoded<typeof providerStatus>;
export type ProviderCapabilities = Decoded<typeof capabilities>;
export type FilterCapabilities = Decoded<typeof filterCapabilities>;
export type LocalizationCapabilities = Decoded<typeof localizationCapabilities>;
export type ProviderRestrictions = Decoded<typeof restrictions>;

export type ProviderFeatures = Partial<Omit<ProviderCapabilities, "filters" | "localization" | "restrictions">> & {
  readonly filters?: Partial<FilterCapabilities>;
  readonly localization?: Partial<LocalizationCapabilities>;
  readonly restrictions?: Partial<ProviderRestrictions>;
};

export function providerCapabilities(features: ProviderFeatures = {}): ProviderCapabilities {
  const { filters, localization, restrictions, ...operations } = object(features);
  return capabilities.read(capabilities.write({
    textSearch: false,
    barcodeLookup: false,
    idLookup: false,
    batchLookup: false,
    pagination: false,
    upstreamFieldSelection: false,
    ...operations,
    filters: { brand: false, category: false, country: false, ...(filters === undefined ? undefined : object(filters)) },
    localization: { language: false, country: false, ...(localization === undefined ? undefined : object(localization)) },
    restrictions: { allowCaching: false, allowRawData: false, allowExtensions: false, ...(restrictions === undefined ? undefined : object(restrictions)) },
  }));
}

export function decodeProviderInfo(value: unknown): ProviderInfo {
  return providerInfo.read(value);
}

export function encodeProviderCapabilities(value: ProviderCapabilities): JsonValue {
  return capabilities.write(value);
}
