package org.openfood.sdk

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

@Serializable
enum class DataProfile {
    @SerialName("basic") BASIC,
    @SerialName("nutrition") NUTRITION,
    @SerialName("product") PRODUCT,
    @SerialName("full") FULL,
    @SerialName("custom") CUSTOM,
}

@Serializable
enum class FoodField {
    @SerialName("brands") BRANDS,
    @SerialName("description") DESCRIPTION,
    @SerialName("manufacturer") MANUFACTURER,
    @SerialName("food_type") FOOD_TYPE,
    @SerialName("categories") CATEGORIES,
    @SerialName("tags") TAGS,
    @SerialName("nutrition") NUTRITION,
    @SerialName("servings") SERVINGS,
    @SerialName("ingredients") INGREDIENTS,
    @SerialName("allergens") ALLERGENS,
    @SerialName("additives") ADDITIVES,
    @SerialName("media") MEDIA,
    @SerialName("packaging") PACKAGING,
    @SerialName("localization") LOCALIZATION,
}

@Serializable
enum class RankingStrategy {
    @SerialName("default") DEFAULT,
    @SerialName("provider_priority") PROVIDER_PRIORITY,
    @SerialName("relevance") RELEVANCE,
    @SerialName("data_completeness") DATA_COMPLETENESS,
    @SerialName("custom") CUSTOM,
    @SerialName("none") NONE,
}

@Serializable
enum class LanguageFallback {
    @SerialName("original") ORIGINAL,
    @SerialName("none") NONE,
}

@Serializable
enum class FallbackTrigger {
    @SerialName("network") NETWORK,
    @SerialName("timeout") TIMEOUT,
    @SerialName("rate_limit") RATE_LIMIT,
    @SerialName("provider_unavailable") PROVIDER_UNAVAILABLE,
    @SerialName("authentication") AUTHENTICATION,
    @SerialName("unsupported_operation") UNSUPPORTED_OPERATION,
    @SerialName("parse") PARSE,
}

@Serializable
data class FallbackConfig @JvmOverloads constructor(
    val enabled: Boolean = false,
    val providers: List<String>? = null,
    val triggers: Set<FallbackTrigger>? = null,
    @SerialName("max_attempts") val maxAttempts: Long? = null,
)

@Serializable
data class SearchFilters @JvmOverloads constructor(
    val brand: String? = null,
    val category: String? = null,
    val country: String? = null,
)

/** An omitted setting inherits the applicable client or provider default. */
@Serializable
data class QueryOptions(
    val providers: List<String>? = null,
    val profile: DataProfile? = null,
    val fields: Set<FoodField>? = null,
    val nutrients: Set<String>? = null,
    @SerialName("include_extensions") val includeExtensions: Boolean? = null,
    @SerialName("include_raw_data") val includeRawData: Boolean? = null,
    @SerialName("page_size") val pageSize: Long? = null,
    val language: String? = null,
    @SerialName("language_fallback") val languageFallback: LanguageFallback? = null,
    @SerialName("fallback_languages") val fallbackLanguages: List<String>? = null,
    val country: String? = null,
    val filters: SearchFilters? = null,
    val ranking: RankingStrategy? = null,
    @SerialName("provider_priorities") val providerPriorities: Map<String, Int>? = null,
    val deduplicate: Boolean? = null,
    @SerialName("bypass_cache") val bypassCache: Boolean? = null,
    val fallback: FallbackConfig? = null,
) {
    class Builder {
        private var options = QueryOptions()

        fun providers(value: List<String>) = apply { options = options.copy(providers = value) }
        fun profile(value: DataProfile) = apply { options = options.copy(profile = value) }
        fun fields(value: Set<FoodField>) = apply { options = options.copy(fields = value) }
        fun nutrients(value: Set<String>) = apply { options = options.copy(nutrients = value) }
        fun includeExtensions(value: Boolean) = apply { options = options.copy(includeExtensions = value) }
        fun includeRawData(value: Boolean) = apply { options = options.copy(includeRawData = value) }
        fun pageSize(value: Long) = apply { options = options.copy(pageSize = value) }
        fun language(value: String) = apply { options = options.copy(language = value) }
        fun languageFallback(value: LanguageFallback) = apply { options = options.copy(languageFallback = value) }
        fun fallbackLanguages(value: List<String>) = apply { options = options.copy(fallbackLanguages = value) }
        fun country(value: String) = apply { options = options.copy(country = value) }
        fun filters(value: SearchFilters) = apply { options = options.copy(filters = value) }
        fun ranking(value: RankingStrategy) = apply { options = options.copy(ranking = value) }
        fun providerPriorities(value: Map<String, Int>) = apply { options = options.copy(providerPriorities = value) }
        fun deduplicate(value: Boolean) = apply { options = options.copy(deduplicate = value) }
        fun bypassCache(value: Boolean) = apply { options = options.copy(bypassCache = value) }
        fun fallback(value: FallbackConfig) = apply { options = options.copy(fallback = value) }
        fun build(): QueryOptions = options
    }
}
