import { type Codec, type Decoded, type JsonValue } from "./models/wire.js";
export type { JsonValue } from "./models/wire.js";
/** Immutable, extensible measurement unit. Custom source codes remain intact. */
export declare class Unit {
    readonly code: string;
    static readonly kilogram: Unit;
    static readonly gram: Unit;
    static readonly milligram: Unit;
    static readonly microgram: Unit;
    static readonly liter: Unit;
    static readonly milliliter: Unit;
    static readonly kilocalorie: Unit;
    static readonly kilojoule: Unit;
    static readonly internationalUnit: Unit;
    constructor(code: string);
    toString(): string;
    equals(other: unknown): boolean;
    toJSON(): string;
}
declare const identity: Codec<{
    readonly providerId: string;
    readonly externalId: string;
} & {
    readonly gtin?: string | null;
}>;
export type FoodIdentity = Decoded<typeof identity>;
declare const provenance: Codec<{
    readonly retrievedAt: string;
} & {
    readonly sourceUrl?: string | null;
    readonly license?: string | null;
    readonly updatedAt?: string | null;
}>;
export type Provenance = Decoded<typeof provenance>;
declare const source: Codec<{} & {
    readonly name?: string | null;
    readonly index?: bigint | null;
    readonly reference?: string | null;
}>;
export type NutritionSource = Decoded<typeof source>;
declare const knownBasis: Codec<"custom" | "unknown" | "standard_amount" | "serving">;
declare const basis: Codec<Decoded<typeof knownBasis>>;
declare const knownValueKind: Codec<"unknown" | "reported" | "source_computed" | "estimated" | "sdk_calculated">;
declare const valueKind: Codec<Decoded<typeof knownValueKind>>;
declare const preparation: Codec<"unknown" | "as_sold" | "prepared" | {
    readonly other: string;
}>;
declare const qualifier: Codec<"less_than" | "less_than_or_equal" | "greater_than" | "greater_than_or_equal" | "approximate" | {
    readonly other: string;
}>;
export type NutritionBasis = Decoded<typeof basis>;
export type PreparationState = Decoded<typeof preparation>;
export type NutrientQualifier = Decoded<typeof qualifier>;
export type NutrientValueKind = Decoded<typeof valueKind>;
declare const nutrientAmount: Codec<{
    readonly value: number;
    readonly unit: Unit;
    readonly kind: "unknown" | "reported" | "source_computed" | "estimated" | "sdk_calculated";
} & {
    readonly originalKind?: "unknown" | "reported" | "source_computed" | "estimated" | "sdk_calculated" | null;
    readonly source?: ({} & {
        readonly name?: string | null;
        readonly index?: bigint | null;
        readonly reference?: string | null;
    }) | null;
    readonly qualifier?: "less_than" | "less_than_or_equal" | "greater_than" | "greater_than_or_equal" | "approximate" | {
        readonly other: string;
    } | null;
}>;
export type NutrientAmount = Decoded<typeof nutrientAmount>;
declare const nutritionSet: Codec<{
    readonly basis: "custom" | "unknown" | "standard_amount" | "serving";
    readonly preparation: "unknown" | "as_sold" | "prepared" | {
        readonly other: string;
    };
    readonly providerRecommended: boolean;
    readonly nutrients: Readonly<Partial<Record<string, {
        readonly value: number;
        readonly unit: Unit;
        readonly kind: "unknown" | "reported" | "source_computed" | "estimated" | "sdk_calculated";
    } & {
        readonly originalKind?: "unknown" | "reported" | "source_computed" | "estimated" | "sdk_calculated" | null;
        readonly source?: ({} & {
            readonly name?: string | null;
            readonly index?: bigint | null;
            readonly reference?: string | null;
        }) | null;
        readonly qualifier?: "less_than" | "less_than_or_equal" | "greater_than" | "greater_than_or_equal" | "approximate" | {
            readonly other: string;
        } | null;
    }>>>;
} & {
    readonly amount?: number | null;
    readonly unit?: Unit | null;
    readonly source?: ({} & {
        readonly name?: string | null;
        readonly index?: bigint | null;
        readonly reference?: string | null;
    }) | null;
    readonly servingId?: string | null;
}>;
export type NutritionSet = Decoded<typeof nutritionSet>;
declare const nutrition: Codec<{
    readonly sets: readonly ({
        readonly basis: "custom" | "unknown" | "standard_amount" | "serving";
        readonly preparation: "unknown" | "as_sold" | "prepared" | {
            readonly other: string;
        };
        readonly providerRecommended: boolean;
        readonly nutrients: Readonly<Partial<Record<string, {
            readonly value: number;
            readonly unit: Unit;
            readonly kind: "unknown" | "reported" | "source_computed" | "estimated" | "sdk_calculated";
        } & {
            readonly originalKind?: "unknown" | "reported" | "source_computed" | "estimated" | "sdk_calculated" | null;
            readonly source?: ({} & {
                readonly name?: string | null;
                readonly index?: bigint | null;
                readonly reference?: string | null;
            }) | null;
            readonly qualifier?: "less_than" | "less_than_or_equal" | "greater_than" | "greater_than_or_equal" | "approximate" | {
                readonly other: string;
            } | null;
        }>>>;
    } & {
        readonly amount?: number | null;
        readonly unit?: Unit | null;
        readonly source?: ({} & {
            readonly name?: string | null;
            readonly index?: bigint | null;
            readonly reference?: string | null;
        }) | null;
        readonly servingId?: string | null;
    })[];
} & {}>;
export type Nutrition = Decoded<typeof nutrition>;
export declare function per100g(nutritionValue: Nutrition): NutritionSet | undefined;
export declare function per100ml(nutritionValue: Nutrition): NutritionSet | undefined;
export declare function perServing(nutritionValue: Nutrition): NutritionSet | undefined;
export declare function serving(nutritionValue: Nutrition, servingId: string): NutritionSet | undefined;
export declare function decodeNutritionSet(value: unknown): NutritionSet;
export declare function encodeNutrition(nutritionValue: Nutrition): JsonValue;
/** Stable registry IDs, with dynamic lookup still available for newer source IDs. */
export declare const nutrientIds: Readonly<{
    readonly energyKcal: "energy_kcal";
    readonly energyKj: "energy_kj";
    readonly energyAtwaterGeneral: "energy_atwater_general";
    readonly energyAtwaterSpecific: "energy_atwater_specific";
    readonly protein: "protein";
    readonly fat: "fat";
    readonly saturatedFat: "saturated_fat";
    readonly cholesterol: "cholesterol";
    readonly carbohydrates: "carbohydrates";
    readonly carbohydrateByDifference: "carbohydrate_by_difference";
    readonly sugars: "sugars";
    readonly fiber: "fiber";
    readonly salt: "salt";
    readonly sodium: "sodium";
    readonly alcohol: "alcohol";
    readonly calcium: "calcium";
    readonly iron: "iron";
    readonly magnesium: "magnesium";
    readonly phosphorus: "phosphorus";
    readonly potassium: "potassium";
    readonly vitaminB12: "vitamin_b12";
    readonly vitaminC: "vitamin_c";
}>;
export type StandardNutrientId = (typeof nutrientIds)[keyof typeof nutrientIds];
export declare function getNutrient(set: NutritionSet, id: string): NutrientAmount | undefined;
export declare function standardNutrients(set: NutritionSet): {
    readonly [K in keyof typeof nutrientIds]: NutrientAmount | undefined;
};
declare const knownFoodType: Codec<"other" | "unknown" | "prepared" | "generic" | "branded" | "restaurant" | "supplement">;
export type FoodType = Decoded<typeof knownFoodType>;
declare const servingRecord: Codec<{
    readonly id: string;
    readonly amount: number;
    readonly unit: Unit;
} & {
    readonly weightG?: number | null;
    readonly volumeMl?: number | null;
    readonly description?: string | null;
}>;
export type Serving = Decoded<typeof servingRecord>;
declare const ingredients: Codec<{} & {
    readonly text?: string | null;
    readonly items?: readonly string[] | null;
}>;
declare const allergens: Codec<{} & {
    readonly contains?: readonly string[] | null;
    readonly traces?: readonly string[] | null;
}>;
declare const image: Codec<{
    readonly url: string;
} & {
    readonly role?: string | null;
    readonly language?: string | null;
    readonly license?: string | null;
}>;
declare const packaging: Codec<{} & {
    readonly shape?: string | null;
    readonly material?: string | null;
    readonly quantity?: string | null;
}>;
declare const localizedFood: Codec<{} & {
    readonly name?: string | null;
    readonly description?: string | null;
    readonly ingredientsText?: string | null;
}>;
declare const localization: Codec<{
    readonly variants: Readonly<Record<string, {} & {
        readonly name?: string | null;
        readonly description?: string | null;
        readonly ingredientsText?: string | null;
    }>>;
} & {
    readonly language?: string | null;
}>;
export type Ingredients = Decoded<typeof ingredients>;
export type Allergens = Decoded<typeof allergens>;
export type FoodImage = Decoded<typeof image>;
export type Packaging = Decoded<typeof packaging>;
export type LocalizedFood = Decoded<typeof localizedFood>;
export type Localization = Decoded<typeof localization>;
declare const foodFields: Codec<{
    readonly identity: {
        readonly providerId: string;
        readonly externalId: string;
    } & {
        readonly gtin?: string | null;
    };
    readonly name: string;
    readonly provenance: {
        readonly retrievedAt: string;
    } & {
        readonly sourceUrl?: string | null;
        readonly license?: string | null;
        readonly updatedAt?: string | null;
    };
} & {
    readonly brands?: readonly string[] | null;
    readonly description?: string | null;
    readonly manufacturer?: string | null;
    readonly foodType?: "other" | "unknown" | "prepared" | "generic" | "branded" | "restaurant" | "supplement" | null;
    readonly categories?: readonly string[] | null;
    readonly tags?: readonly string[] | null;
    readonly nutrition?: ({
        readonly sets: readonly ({
            readonly basis: "custom" | "unknown" | "standard_amount" | "serving";
            readonly preparation: "unknown" | "as_sold" | "prepared" | {
                readonly other: string;
            };
            readonly providerRecommended: boolean;
            readonly nutrients: Readonly<Partial<Record<string, {
                readonly value: number;
                readonly unit: Unit;
                readonly kind: "unknown" | "reported" | "source_computed" | "estimated" | "sdk_calculated";
            } & {
                readonly originalKind?: "unknown" | "reported" | "source_computed" | "estimated" | "sdk_calculated" | null;
                readonly source?: ({} & {
                    readonly name?: string | null;
                    readonly index?: bigint | null;
                    readonly reference?: string | null;
                }) | null;
                readonly qualifier?: "less_than" | "less_than_or_equal" | "greater_than" | "greater_than_or_equal" | "approximate" | {
                    readonly other: string;
                } | null;
            }>>>;
        } & {
            readonly amount?: number | null;
            readonly unit?: Unit | null;
            readonly source?: ({} & {
                readonly name?: string | null;
                readonly index?: bigint | null;
                readonly reference?: string | null;
            }) | null;
            readonly servingId?: string | null;
        })[];
    } & {}) | null;
    readonly servings?: readonly ({
        readonly id: string;
        readonly amount: number;
        readonly unit: Unit;
    } & {
        readonly weightG?: number | null;
        readonly volumeMl?: number | null;
        readonly description?: string | null;
    })[] | null;
    readonly ingredients?: ({} & {
        readonly text?: string | null;
        readonly items?: readonly string[] | null;
    }) | null;
    readonly allergens?: ({} & {
        readonly contains?: readonly string[] | null;
        readonly traces?: readonly string[] | null;
    }) | null;
    readonly additives?: readonly string[] | null;
    readonly media?: readonly ({
        readonly url: string;
    } & {
        readonly role?: string | null;
        readonly language?: string | null;
        readonly license?: string | null;
    })[] | null;
    readonly packaging?: readonly ({} & {
        readonly shape?: string | null;
        readonly material?: string | null;
        readonly quantity?: string | null;
    })[] | null;
    readonly localization?: ({
        readonly variants: Readonly<Record<string, {} & {
            readonly name?: string | null;
            readonly description?: string | null;
            readonly ingredientsText?: string | null;
        }>>;
    } & {
        readonly language?: string | null;
    }) | null;
    readonly extensions?: Readonly<Record<string, Readonly<Record<string, JsonValue>>>> | null;
    readonly rawData?: string | null;
}>;
export type Food = Decoded<typeof foodFields>;
export declare function decodeFood(value: unknown): Food;
export declare function encodeFood(food: Food): JsonValue;
declare const dataProfile: Codec<"basic" | "custom" | "product" | "full" | "nutrition">;
declare const foodField: Codec<"media" | "description" | "brands" | "manufacturer" | "categories" | "tags" | "nutrition" | "servings" | "ingredients" | "allergens" | "additives" | "packaging" | "localization" | "food_type">;
declare const rankingStrategy: Codec<"none" | "default" | "custom" | "provider_priority" | "relevance" | "data_completeness">;
declare const languageFallback: Codec<"none" | "original">;
declare const fallbackTrigger: Codec<"network" | "timeout" | "rate_limit" | "provider_unavailable" | "authentication" | "unsupported_operation" | "parse">;
declare const fallbackConfig: Codec<{
    readonly enabled: boolean;
} & {
    readonly providers?: readonly string[] | null;
    readonly triggers?: readonly ("network" | "timeout" | "rate_limit" | "provider_unavailable" | "authentication" | "unsupported_operation" | "parse")[] | null;
    readonly maxAttempts?: number | null;
}>;
declare const searchFilters: Codec<{} & {
    readonly brand?: string | null;
    readonly category?: string | null;
    readonly country?: string | null;
}>;
export type DataProfile = Decoded<typeof dataProfile>;
export type FoodField = Decoded<typeof foodField>;
export type RankingStrategy = Decoded<typeof rankingStrategy>;
export type LanguageFallback = Decoded<typeof languageFallback>;
export type FallbackTrigger = Decoded<typeof fallbackTrigger>;
export type FallbackConfig = Decoded<typeof fallbackConfig>;
export type SearchFilters = Decoded<typeof searchFilters>;
declare const queryOptions: Codec<{} & {
    readonly providers?: readonly string[] | null;
    readonly profile?: "basic" | "custom" | "product" | "full" | "nutrition" | null;
    readonly fields?: readonly ("media" | "description" | "brands" | "manufacturer" | "categories" | "tags" | "nutrition" | "servings" | "ingredients" | "allergens" | "additives" | "packaging" | "localization" | "food_type")[] | null;
    readonly nutrients?: readonly string[] | null;
    readonly includeExtensions?: boolean | null;
    readonly includeRawData?: boolean | null;
    readonly pageSize?: number | null;
    readonly language?: string | null;
    readonly languageFallback?: "none" | "original" | null;
    readonly fallbackLanguages?: readonly string[] | null;
    readonly country?: string | null;
    readonly filters?: ({} & {
        readonly brand?: string | null;
        readonly category?: string | null;
        readonly country?: string | null;
    }) | null;
    readonly ranking?: "none" | "default" | "custom" | "provider_priority" | "relevance" | "data_completeness" | null;
    readonly providerPriorities?: Readonly<Record<string, number>> | null;
    readonly deduplicate?: boolean | null;
    readonly bypassCache?: boolean | null;
    readonly fallback?: ({
        readonly enabled: boolean;
    } & {
        readonly providers?: readonly string[] | null;
        readonly triggers?: readonly ("network" | "timeout" | "rate_limit" | "provider_unavailable" | "authentication" | "unsupported_operation" | "parse")[] | null;
        readonly maxAttempts?: number | null;
    }) | null;
}>;
export type QueryOptions = Decoded<typeof queryOptions>;
export declare function decodeQueryOptions(value: unknown): QueryOptions;
export declare function encodeQueryOptions(options: QueryOptions): JsonValue;
declare const errorCode: Codec<"network" | "timeout" | "rate_limit" | "provider_unavailable" | "authentication" | "unsupported_operation" | "parse" | "invalid_request" | "cancelled" | "client_closed">;
declare const invalidRequest: Codec<"empty_query" | "empty_provider_selection" | "invalid_provider_id" | "duplicate_provider" | "conflicting_provider_selection" | "unknown_provider" | "disabled_provider" | "no_eligible_provider" | "invalid_provider_defaults" | "missing_custom_ranker" | "invalid_external_id" | "empty_batch" | "invalid_language" | "duplicate_fallback_language" | "empty_country" | "empty_filter">;
declare const errorDetails: Codec<{} & {
    readonly httpStatus?: number | null;
    readonly retryAfterMillis?: bigint | null;
    readonly invalidRequest?: "empty_query" | "empty_provider_selection" | "invalid_provider_id" | "duplicate_provider" | "conflicting_provider_selection" | "unknown_provider" | "disabled_provider" | "no_eligible_provider" | "invalid_provider_defaults" | "missing_custom_ranker" | "invalid_external_id" | "empty_batch" | "invalid_language" | "duplicate_fallback_language" | "empty_country" | "empty_filter" | null;
}>;
export type ErrorCode = Decoded<typeof errorCode>;
export type InvalidRequestReason = Decoded<typeof invalidRequest>;
export type ErrorDetails = Decoded<typeof errorDetails>;
/** A typed SDK failure. Diagnostics contain no upstream free-form text. */
export declare class SdkError extends Error {
    readonly name = "SdkError";
    readonly code: ErrorCode;
    readonly details: ErrorDetails;
    constructor(code: ErrorCode, details?: ErrorDetails);
}
export declare function decodeSdkError(value: unknown): SdkError;
export declare function encodeSdkError(error: SdkError): JsonValue;
declare const foodGroup: Codec<{
    readonly primary: {
        readonly identity: {
            readonly providerId: string;
            readonly externalId: string;
        } & {
            readonly gtin?: string | null;
        };
        readonly name: string;
        readonly provenance: {
            readonly retrievedAt: string;
        } & {
            readonly sourceUrl?: string | null;
            readonly license?: string | null;
            readonly updatedAt?: string | null;
        };
    } & {
        readonly brands?: readonly string[] | null;
        readonly description?: string | null;
        readonly manufacturer?: string | null;
        readonly foodType?: "other" | "unknown" | "prepared" | "generic" | "branded" | "restaurant" | "supplement" | null;
        readonly categories?: readonly string[] | null;
        readonly tags?: readonly string[] | null;
        readonly nutrition?: ({
            readonly sets: readonly ({
                readonly basis: "custom" | "unknown" | "standard_amount" | "serving";
                readonly preparation: "unknown" | "as_sold" | "prepared" | {
                    readonly other: string;
                };
                readonly providerRecommended: boolean;
                readonly nutrients: Readonly<Partial<Record<string, {
                    readonly value: number;
                    readonly unit: Unit;
                    readonly kind: "unknown" | "reported" | "source_computed" | "estimated" | "sdk_calculated";
                } & {
                    readonly originalKind?: "unknown" | "reported" | "source_computed" | "estimated" | "sdk_calculated" | null;
                    readonly source?: ({} & {
                        readonly name?: string | null;
                        readonly index?: bigint | null;
                        readonly reference?: string | null;
                    }) | null;
                    readonly qualifier?: "less_than" | "less_than_or_equal" | "greater_than" | "greater_than_or_equal" | "approximate" | {
                        readonly other: string;
                    } | null;
                }>>>;
            } & {
                readonly amount?: number | null;
                readonly unit?: Unit | null;
                readonly source?: ({} & {
                    readonly name?: string | null;
                    readonly index?: bigint | null;
                    readonly reference?: string | null;
                }) | null;
                readonly servingId?: string | null;
            })[];
        } & {}) | null;
        readonly servings?: readonly ({
            readonly id: string;
            readonly amount: number;
            readonly unit: Unit;
        } & {
            readonly weightG?: number | null;
            readonly volumeMl?: number | null;
            readonly description?: string | null;
        })[] | null;
        readonly ingredients?: ({} & {
            readonly text?: string | null;
            readonly items?: readonly string[] | null;
        }) | null;
        readonly allergens?: ({} & {
            readonly contains?: readonly string[] | null;
            readonly traces?: readonly string[] | null;
        }) | null;
        readonly additives?: readonly string[] | null;
        readonly media?: readonly ({
            readonly url: string;
        } & {
            readonly role?: string | null;
            readonly language?: string | null;
            readonly license?: string | null;
        })[] | null;
        readonly packaging?: readonly ({} & {
            readonly shape?: string | null;
            readonly material?: string | null;
            readonly quantity?: string | null;
        })[] | null;
        readonly localization?: ({
            readonly variants: Readonly<Record<string, {} & {
                readonly name?: string | null;
                readonly description?: string | null;
                readonly ingredientsText?: string | null;
            }>>;
        } & {
            readonly language?: string | null;
        }) | null;
        readonly extensions?: Readonly<Record<string, Readonly<Record<string, JsonValue>>>> | null;
        readonly rawData?: string | null;
    };
    readonly alternatives: readonly ({
        readonly identity: {
            readonly providerId: string;
            readonly externalId: string;
        } & {
            readonly gtin?: string | null;
        };
        readonly name: string;
        readonly provenance: {
            readonly retrievedAt: string;
        } & {
            readonly sourceUrl?: string | null;
            readonly license?: string | null;
            readonly updatedAt?: string | null;
        };
    } & {
        readonly brands?: readonly string[] | null;
        readonly description?: string | null;
        readonly manufacturer?: string | null;
        readonly foodType?: "other" | "unknown" | "prepared" | "generic" | "branded" | "restaurant" | "supplement" | null;
        readonly categories?: readonly string[] | null;
        readonly tags?: readonly string[] | null;
        readonly nutrition?: ({
            readonly sets: readonly ({
                readonly basis: "custom" | "unknown" | "standard_amount" | "serving";
                readonly preparation: "unknown" | "as_sold" | "prepared" | {
                    readonly other: string;
                };
                readonly providerRecommended: boolean;
                readonly nutrients: Readonly<Partial<Record<string, {
                    readonly value: number;
                    readonly unit: Unit;
                    readonly kind: "unknown" | "reported" | "source_computed" | "estimated" | "sdk_calculated";
                } & {
                    readonly originalKind?: "unknown" | "reported" | "source_computed" | "estimated" | "sdk_calculated" | null;
                    readonly source?: ({} & {
                        readonly name?: string | null;
                        readonly index?: bigint | null;
                        readonly reference?: string | null;
                    }) | null;
                    readonly qualifier?: "less_than" | "less_than_or_equal" | "greater_than" | "greater_than_or_equal" | "approximate" | {
                        readonly other: string;
                    } | null;
                }>>>;
            } & {
                readonly amount?: number | null;
                readonly unit?: Unit | null;
                readonly source?: ({} & {
                    readonly name?: string | null;
                    readonly index?: bigint | null;
                    readonly reference?: string | null;
                }) | null;
                readonly servingId?: string | null;
            })[];
        } & {}) | null;
        readonly servings?: readonly ({
            readonly id: string;
            readonly amount: number;
            readonly unit: Unit;
        } & {
            readonly weightG?: number | null;
            readonly volumeMl?: number | null;
            readonly description?: string | null;
        })[] | null;
        readonly ingredients?: ({} & {
            readonly text?: string | null;
            readonly items?: readonly string[] | null;
        }) | null;
        readonly allergens?: ({} & {
            readonly contains?: readonly string[] | null;
            readonly traces?: readonly string[] | null;
        }) | null;
        readonly additives?: readonly string[] | null;
        readonly media?: readonly ({
            readonly url: string;
        } & {
            readonly role?: string | null;
            readonly language?: string | null;
            readonly license?: string | null;
        })[] | null;
        readonly packaging?: readonly ({} & {
            readonly shape?: string | null;
            readonly material?: string | null;
            readonly quantity?: string | null;
        })[] | null;
        readonly localization?: ({
            readonly variants: Readonly<Record<string, {} & {
                readonly name?: string | null;
                readonly description?: string | null;
                readonly ingredientsText?: string | null;
            }>>;
        } & {
            readonly language?: string | null;
        }) | null;
        readonly extensions?: Readonly<Record<string, Readonly<Record<string, JsonValue>>>> | null;
        readonly rawData?: string | null;
    })[];
} & {}>;
declare const providerOutcome: Codec<({
    readonly retrievedCount: number;
    readonly status: "success";
} & {
    readonly totalCount?: bigint | null;
}) | ({
    readonly error: SdkError;
    readonly retrievedCount: number;
    readonly status: "partial";
} & {
    readonly totalCount?: bigint | null;
}) | ({
    readonly status: "failed";
    readonly error: SdkError;
} & {})>;
declare const providerResult: Codec<{
    readonly providerId: string;
    readonly outcome: ({
        readonly retrievedCount: number;
        readonly status: "success";
    } & {
        readonly totalCount?: bigint | null;
    }) | ({
        readonly error: SdkError;
        readonly retrievedCount: number;
        readonly status: "partial";
    } & {
        readonly totalCount?: bigint | null;
    }) | ({
        readonly status: "failed";
        readonly error: SdkError;
    } & {});
} & {}>;
declare const lookupResult: Codec<{
    readonly items: readonly ({
        readonly primary: {
            readonly identity: {
                readonly providerId: string;
                readonly externalId: string;
            } & {
                readonly gtin?: string | null;
            };
            readonly name: string;
            readonly provenance: {
                readonly retrievedAt: string;
            } & {
                readonly sourceUrl?: string | null;
                readonly license?: string | null;
                readonly updatedAt?: string | null;
            };
        } & {
            readonly brands?: readonly string[] | null;
            readonly description?: string | null;
            readonly manufacturer?: string | null;
            readonly foodType?: "other" | "unknown" | "prepared" | "generic" | "branded" | "restaurant" | "supplement" | null;
            readonly categories?: readonly string[] | null;
            readonly tags?: readonly string[] | null;
            readonly nutrition?: ({
                readonly sets: readonly ({
                    readonly basis: "custom" | "unknown" | "standard_amount" | "serving";
                    readonly preparation: "unknown" | "as_sold" | "prepared" | {
                        readonly other: string;
                    };
                    readonly providerRecommended: boolean;
                    readonly nutrients: Readonly<Partial<Record<string, {
                        readonly value: number;
                        readonly unit: Unit;
                        readonly kind: "unknown" | "reported" | "source_computed" | "estimated" | "sdk_calculated";
                    } & {
                        readonly originalKind?: "unknown" | "reported" | "source_computed" | "estimated" | "sdk_calculated" | null;
                        readonly source?: ({} & {
                            readonly name?: string | null;
                            readonly index?: bigint | null;
                            readonly reference?: string | null;
                        }) | null;
                        readonly qualifier?: "less_than" | "less_than_or_equal" | "greater_than" | "greater_than_or_equal" | "approximate" | {
                            readonly other: string;
                        } | null;
                    }>>>;
                } & {
                    readonly amount?: number | null;
                    readonly unit?: Unit | null;
                    readonly source?: ({} & {
                        readonly name?: string | null;
                        readonly index?: bigint | null;
                        readonly reference?: string | null;
                    }) | null;
                    readonly servingId?: string | null;
                })[];
            } & {}) | null;
            readonly servings?: readonly ({
                readonly id: string;
                readonly amount: number;
                readonly unit: Unit;
            } & {
                readonly weightG?: number | null;
                readonly volumeMl?: number | null;
                readonly description?: string | null;
            })[] | null;
            readonly ingredients?: ({} & {
                readonly text?: string | null;
                readonly items?: readonly string[] | null;
            }) | null;
            readonly allergens?: ({} & {
                readonly contains?: readonly string[] | null;
                readonly traces?: readonly string[] | null;
            }) | null;
            readonly additives?: readonly string[] | null;
            readonly media?: readonly ({
                readonly url: string;
            } & {
                readonly role?: string | null;
                readonly language?: string | null;
                readonly license?: string | null;
            })[] | null;
            readonly packaging?: readonly ({} & {
                readonly shape?: string | null;
                readonly material?: string | null;
                readonly quantity?: string | null;
            })[] | null;
            readonly localization?: ({
                readonly variants: Readonly<Record<string, {} & {
                    readonly name?: string | null;
                    readonly description?: string | null;
                    readonly ingredientsText?: string | null;
                }>>;
            } & {
                readonly language?: string | null;
            }) | null;
            readonly extensions?: Readonly<Record<string, Readonly<Record<string, JsonValue>>>> | null;
            readonly rawData?: string | null;
        };
        readonly alternatives: readonly ({
            readonly identity: {
                readonly providerId: string;
                readonly externalId: string;
            } & {
                readonly gtin?: string | null;
            };
            readonly name: string;
            readonly provenance: {
                readonly retrievedAt: string;
            } & {
                readonly sourceUrl?: string | null;
                readonly license?: string | null;
                readonly updatedAt?: string | null;
            };
        } & {
            readonly brands?: readonly string[] | null;
            readonly description?: string | null;
            readonly manufacturer?: string | null;
            readonly foodType?: "other" | "unknown" | "prepared" | "generic" | "branded" | "restaurant" | "supplement" | null;
            readonly categories?: readonly string[] | null;
            readonly tags?: readonly string[] | null;
            readonly nutrition?: ({
                readonly sets: readonly ({
                    readonly basis: "custom" | "unknown" | "standard_amount" | "serving";
                    readonly preparation: "unknown" | "as_sold" | "prepared" | {
                        readonly other: string;
                    };
                    readonly providerRecommended: boolean;
                    readonly nutrients: Readonly<Partial<Record<string, {
                        readonly value: number;
                        readonly unit: Unit;
                        readonly kind: "unknown" | "reported" | "source_computed" | "estimated" | "sdk_calculated";
                    } & {
                        readonly originalKind?: "unknown" | "reported" | "source_computed" | "estimated" | "sdk_calculated" | null;
                        readonly source?: ({} & {
                            readonly name?: string | null;
                            readonly index?: bigint | null;
                            readonly reference?: string | null;
                        }) | null;
                        readonly qualifier?: "less_than" | "less_than_or_equal" | "greater_than" | "greater_than_or_equal" | "approximate" | {
                            readonly other: string;
                        } | null;
                    }>>>;
                } & {
                    readonly amount?: number | null;
                    readonly unit?: Unit | null;
                    readonly source?: ({} & {
                        readonly name?: string | null;
                        readonly index?: bigint | null;
                        readonly reference?: string | null;
                    }) | null;
                    readonly servingId?: string | null;
                })[];
            } & {}) | null;
            readonly servings?: readonly ({
                readonly id: string;
                readonly amount: number;
                readonly unit: Unit;
            } & {
                readonly weightG?: number | null;
                readonly volumeMl?: number | null;
                readonly description?: string | null;
            })[] | null;
            readonly ingredients?: ({} & {
                readonly text?: string | null;
                readonly items?: readonly string[] | null;
            }) | null;
            readonly allergens?: ({} & {
                readonly contains?: readonly string[] | null;
                readonly traces?: readonly string[] | null;
            }) | null;
            readonly additives?: readonly string[] | null;
            readonly media?: readonly ({
                readonly url: string;
            } & {
                readonly role?: string | null;
                readonly language?: string | null;
                readonly license?: string | null;
            })[] | null;
            readonly packaging?: readonly ({} & {
                readonly shape?: string | null;
                readonly material?: string | null;
                readonly quantity?: string | null;
            })[] | null;
            readonly localization?: ({
                readonly variants: Readonly<Record<string, {} & {
                    readonly name?: string | null;
                    readonly description?: string | null;
                    readonly ingredientsText?: string | null;
                }>>;
            } & {
                readonly language?: string | null;
            }) | null;
            readonly extensions?: Readonly<Record<string, Readonly<Record<string, JsonValue>>>> | null;
            readonly rawData?: string | null;
        })[];
    } & {})[];
    readonly providerResults: readonly ({
        readonly providerId: string;
        readonly outcome: ({
            readonly retrievedCount: number;
            readonly status: "success";
        } & {
            readonly totalCount?: bigint | null;
        }) | ({
            readonly error: SdkError;
            readonly retrievedCount: number;
            readonly status: "partial";
        } & {
            readonly totalCount?: bigint | null;
        }) | ({
            readonly status: "failed";
            readonly error: SdkError;
        } & {});
    } & {})[];
} & {}>;
declare const searchResult: Codec<{
    readonly hasNextPage: boolean;
    readonly items: readonly ({
        readonly primary: {
            readonly identity: {
                readonly providerId: string;
                readonly externalId: string;
            } & {
                readonly gtin?: string | null;
            };
            readonly name: string;
            readonly provenance: {
                readonly retrievedAt: string;
            } & {
                readonly sourceUrl?: string | null;
                readonly license?: string | null;
                readonly updatedAt?: string | null;
            };
        } & {
            readonly brands?: readonly string[] | null;
            readonly description?: string | null;
            readonly manufacturer?: string | null;
            readonly foodType?: "other" | "unknown" | "prepared" | "generic" | "branded" | "restaurant" | "supplement" | null;
            readonly categories?: readonly string[] | null;
            readonly tags?: readonly string[] | null;
            readonly nutrition?: ({
                readonly sets: readonly ({
                    readonly basis: "custom" | "unknown" | "standard_amount" | "serving";
                    readonly preparation: "unknown" | "as_sold" | "prepared" | {
                        readonly other: string;
                    };
                    readonly providerRecommended: boolean;
                    readonly nutrients: Readonly<Partial<Record<string, {
                        readonly value: number;
                        readonly unit: Unit;
                        readonly kind: "unknown" | "reported" | "source_computed" | "estimated" | "sdk_calculated";
                    } & {
                        readonly originalKind?: "unknown" | "reported" | "source_computed" | "estimated" | "sdk_calculated" | null;
                        readonly source?: ({} & {
                            readonly name?: string | null;
                            readonly index?: bigint | null;
                            readonly reference?: string | null;
                        }) | null;
                        readonly qualifier?: "less_than" | "less_than_or_equal" | "greater_than" | "greater_than_or_equal" | "approximate" | {
                            readonly other: string;
                        } | null;
                    }>>>;
                } & {
                    readonly amount?: number | null;
                    readonly unit?: Unit | null;
                    readonly source?: ({} & {
                        readonly name?: string | null;
                        readonly index?: bigint | null;
                        readonly reference?: string | null;
                    }) | null;
                    readonly servingId?: string | null;
                })[];
            } & {}) | null;
            readonly servings?: readonly ({
                readonly id: string;
                readonly amount: number;
                readonly unit: Unit;
            } & {
                readonly weightG?: number | null;
                readonly volumeMl?: number | null;
                readonly description?: string | null;
            })[] | null;
            readonly ingredients?: ({} & {
                readonly text?: string | null;
                readonly items?: readonly string[] | null;
            }) | null;
            readonly allergens?: ({} & {
                readonly contains?: readonly string[] | null;
                readonly traces?: readonly string[] | null;
            }) | null;
            readonly additives?: readonly string[] | null;
            readonly media?: readonly ({
                readonly url: string;
            } & {
                readonly role?: string | null;
                readonly language?: string | null;
                readonly license?: string | null;
            })[] | null;
            readonly packaging?: readonly ({} & {
                readonly shape?: string | null;
                readonly material?: string | null;
                readonly quantity?: string | null;
            })[] | null;
            readonly localization?: ({
                readonly variants: Readonly<Record<string, {} & {
                    readonly name?: string | null;
                    readonly description?: string | null;
                    readonly ingredientsText?: string | null;
                }>>;
            } & {
                readonly language?: string | null;
            }) | null;
            readonly extensions?: Readonly<Record<string, Readonly<Record<string, JsonValue>>>> | null;
            readonly rawData?: string | null;
        };
        readonly alternatives: readonly ({
            readonly identity: {
                readonly providerId: string;
                readonly externalId: string;
            } & {
                readonly gtin?: string | null;
            };
            readonly name: string;
            readonly provenance: {
                readonly retrievedAt: string;
            } & {
                readonly sourceUrl?: string | null;
                readonly license?: string | null;
                readonly updatedAt?: string | null;
            };
        } & {
            readonly brands?: readonly string[] | null;
            readonly description?: string | null;
            readonly manufacturer?: string | null;
            readonly foodType?: "other" | "unknown" | "prepared" | "generic" | "branded" | "restaurant" | "supplement" | null;
            readonly categories?: readonly string[] | null;
            readonly tags?: readonly string[] | null;
            readonly nutrition?: ({
                readonly sets: readonly ({
                    readonly basis: "custom" | "unknown" | "standard_amount" | "serving";
                    readonly preparation: "unknown" | "as_sold" | "prepared" | {
                        readonly other: string;
                    };
                    readonly providerRecommended: boolean;
                    readonly nutrients: Readonly<Partial<Record<string, {
                        readonly value: number;
                        readonly unit: Unit;
                        readonly kind: "unknown" | "reported" | "source_computed" | "estimated" | "sdk_calculated";
                    } & {
                        readonly originalKind?: "unknown" | "reported" | "source_computed" | "estimated" | "sdk_calculated" | null;
                        readonly source?: ({} & {
                            readonly name?: string | null;
                            readonly index?: bigint | null;
                            readonly reference?: string | null;
                        }) | null;
                        readonly qualifier?: "less_than" | "less_than_or_equal" | "greater_than" | "greater_than_or_equal" | "approximate" | {
                            readonly other: string;
                        } | null;
                    }>>>;
                } & {
                    readonly amount?: number | null;
                    readonly unit?: Unit | null;
                    readonly source?: ({} & {
                        readonly name?: string | null;
                        readonly index?: bigint | null;
                        readonly reference?: string | null;
                    }) | null;
                    readonly servingId?: string | null;
                })[];
            } & {}) | null;
            readonly servings?: readonly ({
                readonly id: string;
                readonly amount: number;
                readonly unit: Unit;
            } & {
                readonly weightG?: number | null;
                readonly volumeMl?: number | null;
                readonly description?: string | null;
            })[] | null;
            readonly ingredients?: ({} & {
                readonly text?: string | null;
                readonly items?: readonly string[] | null;
            }) | null;
            readonly allergens?: ({} & {
                readonly contains?: readonly string[] | null;
                readonly traces?: readonly string[] | null;
            }) | null;
            readonly additives?: readonly string[] | null;
            readonly media?: readonly ({
                readonly url: string;
            } & {
                readonly role?: string | null;
                readonly language?: string | null;
                readonly license?: string | null;
            })[] | null;
            readonly packaging?: readonly ({} & {
                readonly shape?: string | null;
                readonly material?: string | null;
                readonly quantity?: string | null;
            })[] | null;
            readonly localization?: ({
                readonly variants: Readonly<Record<string, {} & {
                    readonly name?: string | null;
                    readonly description?: string | null;
                    readonly ingredientsText?: string | null;
                }>>;
            } & {
                readonly language?: string | null;
            }) | null;
            readonly extensions?: Readonly<Record<string, Readonly<Record<string, JsonValue>>>> | null;
            readonly rawData?: string | null;
        })[];
    } & {})[];
    readonly providerResults: readonly ({
        readonly providerId: string;
        readonly outcome: ({
            readonly retrievedCount: number;
            readonly status: "success";
        } & {
            readonly totalCount?: bigint | null;
        }) | ({
            readonly error: SdkError;
            readonly retrievedCount: number;
            readonly status: "partial";
        } & {
            readonly totalCount?: bigint | null;
        }) | ({
            readonly status: "failed";
            readonly error: SdkError;
        } & {});
    } & {})[];
} & {
    readonly totalCount?: bigint | null;
}>;
declare const batchItem: Codec<{
    readonly externalId: string;
    readonly outcome: ({
        readonly status: "found";
        readonly food: {
            readonly identity: {
                readonly providerId: string;
                readonly externalId: string;
            } & {
                readonly gtin?: string | null;
            };
            readonly name: string;
            readonly provenance: {
                readonly retrievedAt: string;
            } & {
                readonly sourceUrl?: string | null;
                readonly license?: string | null;
                readonly updatedAt?: string | null;
            };
        } & {
            readonly brands?: readonly string[] | null;
            readonly description?: string | null;
            readonly manufacturer?: string | null;
            readonly foodType?: "other" | "unknown" | "prepared" | "generic" | "branded" | "restaurant" | "supplement" | null;
            readonly categories?: readonly string[] | null;
            readonly tags?: readonly string[] | null;
            readonly nutrition?: ({
                readonly sets: readonly ({
                    readonly basis: "custom" | "unknown" | "standard_amount" | "serving";
                    readonly preparation: "unknown" | "as_sold" | "prepared" | {
                        readonly other: string;
                    };
                    readonly providerRecommended: boolean;
                    readonly nutrients: Readonly<Partial<Record<string, {
                        readonly value: number;
                        readonly unit: Unit;
                        readonly kind: "unknown" | "reported" | "source_computed" | "estimated" | "sdk_calculated";
                    } & {
                        readonly originalKind?: "unknown" | "reported" | "source_computed" | "estimated" | "sdk_calculated" | null;
                        readonly source?: ({} & {
                            readonly name?: string | null;
                            readonly index?: bigint | null;
                            readonly reference?: string | null;
                        }) | null;
                        readonly qualifier?: "less_than" | "less_than_or_equal" | "greater_than" | "greater_than_or_equal" | "approximate" | {
                            readonly other: string;
                        } | null;
                    }>>>;
                } & {
                    readonly amount?: number | null;
                    readonly unit?: Unit | null;
                    readonly source?: ({} & {
                        readonly name?: string | null;
                        readonly index?: bigint | null;
                        readonly reference?: string | null;
                    }) | null;
                    readonly servingId?: string | null;
                })[];
            } & {}) | null;
            readonly servings?: readonly ({
                readonly id: string;
                readonly amount: number;
                readonly unit: Unit;
            } & {
                readonly weightG?: number | null;
                readonly volumeMl?: number | null;
                readonly description?: string | null;
            })[] | null;
            readonly ingredients?: ({} & {
                readonly text?: string | null;
                readonly items?: readonly string[] | null;
            }) | null;
            readonly allergens?: ({} & {
                readonly contains?: readonly string[] | null;
                readonly traces?: readonly string[] | null;
            }) | null;
            readonly additives?: readonly string[] | null;
            readonly media?: readonly ({
                readonly url: string;
            } & {
                readonly role?: string | null;
                readonly language?: string | null;
                readonly license?: string | null;
            })[] | null;
            readonly packaging?: readonly ({} & {
                readonly shape?: string | null;
                readonly material?: string | null;
                readonly quantity?: string | null;
            })[] | null;
            readonly localization?: ({
                readonly variants: Readonly<Record<string, {} & {
                    readonly name?: string | null;
                    readonly description?: string | null;
                    readonly ingredientsText?: string | null;
                }>>;
            } & {
                readonly language?: string | null;
            }) | null;
            readonly extensions?: Readonly<Record<string, Readonly<Record<string, JsonValue>>>> | null;
            readonly rawData?: string | null;
        };
    } & {}) | ({
        readonly status: "not_found";
    } & {}) | ({
        readonly status: "failed";
        readonly error: SdkError;
    } & {});
} & {}>;
declare const batchResult: Codec<{
    readonly providerId: string;
    readonly items: readonly ({
        readonly externalId: string;
        readonly outcome: ({
            readonly status: "found";
            readonly food: {
                readonly identity: {
                    readonly providerId: string;
                    readonly externalId: string;
                } & {
                    readonly gtin?: string | null;
                };
                readonly name: string;
                readonly provenance: {
                    readonly retrievedAt: string;
                } & {
                    readonly sourceUrl?: string | null;
                    readonly license?: string | null;
                    readonly updatedAt?: string | null;
                };
            } & {
                readonly brands?: readonly string[] | null;
                readonly description?: string | null;
                readonly manufacturer?: string | null;
                readonly foodType?: "other" | "unknown" | "prepared" | "generic" | "branded" | "restaurant" | "supplement" | null;
                readonly categories?: readonly string[] | null;
                readonly tags?: readonly string[] | null;
                readonly nutrition?: ({
                    readonly sets: readonly ({
                        readonly basis: "custom" | "unknown" | "standard_amount" | "serving";
                        readonly preparation: "unknown" | "as_sold" | "prepared" | {
                            readonly other: string;
                        };
                        readonly providerRecommended: boolean;
                        readonly nutrients: Readonly<Partial<Record<string, {
                            readonly value: number;
                            readonly unit: Unit;
                            readonly kind: "unknown" | "reported" | "source_computed" | "estimated" | "sdk_calculated";
                        } & {
                            readonly originalKind?: "unknown" | "reported" | "source_computed" | "estimated" | "sdk_calculated" | null;
                            readonly source?: ({} & {
                                readonly name?: string | null;
                                readonly index?: bigint | null;
                                readonly reference?: string | null;
                            }) | null;
                            readonly qualifier?: "less_than" | "less_than_or_equal" | "greater_than" | "greater_than_or_equal" | "approximate" | {
                                readonly other: string;
                            } | null;
                        }>>>;
                    } & {
                        readonly amount?: number | null;
                        readonly unit?: Unit | null;
                        readonly source?: ({} & {
                            readonly name?: string | null;
                            readonly index?: bigint | null;
                            readonly reference?: string | null;
                        }) | null;
                        readonly servingId?: string | null;
                    })[];
                } & {}) | null;
                readonly servings?: readonly ({
                    readonly id: string;
                    readonly amount: number;
                    readonly unit: Unit;
                } & {
                    readonly weightG?: number | null;
                    readonly volumeMl?: number | null;
                    readonly description?: string | null;
                })[] | null;
                readonly ingredients?: ({} & {
                    readonly text?: string | null;
                    readonly items?: readonly string[] | null;
                }) | null;
                readonly allergens?: ({} & {
                    readonly contains?: readonly string[] | null;
                    readonly traces?: readonly string[] | null;
                }) | null;
                readonly additives?: readonly string[] | null;
                readonly media?: readonly ({
                    readonly url: string;
                } & {
                    readonly role?: string | null;
                    readonly language?: string | null;
                    readonly license?: string | null;
                })[] | null;
                readonly packaging?: readonly ({} & {
                    readonly shape?: string | null;
                    readonly material?: string | null;
                    readonly quantity?: string | null;
                })[] | null;
                readonly localization?: ({
                    readonly variants: Readonly<Record<string, {} & {
                        readonly name?: string | null;
                        readonly description?: string | null;
                        readonly ingredientsText?: string | null;
                    }>>;
                } & {
                    readonly language?: string | null;
                }) | null;
                readonly extensions?: Readonly<Record<string, Readonly<Record<string, JsonValue>>>> | null;
                readonly rawData?: string | null;
            };
        } & {}) | ({
            readonly status: "not_found";
        } & {}) | ({
            readonly status: "failed";
            readonly error: SdkError;
        } & {});
    } & {})[];
} & {}>;
export type FoodGroup = Decoded<typeof foodGroup>;
export type ProviderOutcome = Decoded<typeof providerOutcome>;
export type ProviderResult = Decoded<typeof providerResult>;
export type LookupResult = Decoded<typeof lookupResult>;
export type SearchResult = Decoded<typeof searchResult>;
export type BatchItem = Decoded<typeof batchItem>;
export type BatchItemOutcome = BatchItem["outcome"];
export type BatchResult = Decoded<typeof batchResult>;
export declare function decodeSearchResult(value: unknown): SearchResult;
export declare function decodeLookupResult(value: unknown): LookupResult;
export declare function decodeBatchResult(value: unknown): BatchResult;
export declare function encodeBatchItem(item: BatchItem): JsonValue;
declare const providerStatus: Codec<"unknown" | "available" | "unavailable" | "rate_limited">;
declare const filterCapabilities: Codec<{
    readonly brand: boolean;
    readonly category: boolean;
    readonly country: boolean;
} & {}>;
declare const localizationCapabilities: Codec<{
    readonly language: boolean;
    readonly country: boolean;
} & {}>;
declare const restrictions: Codec<{
    readonly allowCaching: boolean;
    readonly allowRawData: boolean;
    readonly allowExtensions: boolean;
} & {}>;
declare const capabilities: Codec<{
    readonly textSearch: boolean;
    readonly barcodeLookup: boolean;
    readonly idLookup: boolean;
    readonly batchLookup: boolean;
    readonly pagination: boolean;
    readonly upstreamFieldSelection: boolean;
    readonly filters: {
        readonly brand: boolean;
        readonly category: boolean;
        readonly country: boolean;
    } & {};
    readonly localization: {
        readonly language: boolean;
        readonly country: boolean;
    } & {};
    readonly restrictions: {
        readonly allowCaching: boolean;
        readonly allowRawData: boolean;
        readonly allowExtensions: boolean;
    } & {};
} & {
    readonly maxPageSize?: number | null;
    readonly maxBatchSize?: number | null;
}>;
declare const providerInfo: Codec<{
    readonly id: string;
    readonly enabled: boolean;
    readonly priority: number;
    readonly capabilities: {
        readonly textSearch: boolean;
        readonly barcodeLookup: boolean;
        readonly idLookup: boolean;
        readonly batchLookup: boolean;
        readonly pagination: boolean;
        readonly upstreamFieldSelection: boolean;
        readonly filters: {
            readonly brand: boolean;
            readonly category: boolean;
            readonly country: boolean;
        } & {};
        readonly localization: {
            readonly language: boolean;
            readonly country: boolean;
        } & {};
        readonly restrictions: {
            readonly allowCaching: boolean;
            readonly allowRawData: boolean;
            readonly allowExtensions: boolean;
        } & {};
    } & {
        readonly maxPageSize?: number | null;
        readonly maxBatchSize?: number | null;
    };
    readonly status: "unknown" | "available" | "unavailable" | "rate_limited";
} & {}>;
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
export declare function providerCapabilities(features?: ProviderFeatures): ProviderCapabilities;
export declare function decodeProviderInfo(value: unknown): ProviderInfo;
export declare function encodeProviderCapabilities(value: ProviderCapabilities): JsonValue;
