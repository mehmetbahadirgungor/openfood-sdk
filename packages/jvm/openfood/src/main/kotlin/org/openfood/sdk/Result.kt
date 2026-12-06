package org.openfood.sdk

import java.math.BigInteger
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

@Serializable
data class FoodGroup @JvmOverloads constructor(val primary: Food, val alternatives: List<Food> = emptyList())

@Serializable
sealed interface ProviderOutcome {
    @Serializable
    @SerialName("success")
    data class Success @JvmOverloads constructor(
        @SerialName("retrieved_count") val retrievedCount: Long,
        @SerialName("total_count") @Serializable(with = UnsignedCountSerializer::class) val totalCount: BigInteger? = null,
    ) : ProviderOutcome

    @Serializable
    @SerialName("partial")
    data class Partial(
        @SerialName("retrieved_count") val retrievedCount: Long,
        @SerialName("total_count") @Serializable(with = UnsignedCountSerializer::class) val totalCount: BigInteger? = null,
        val error: SDKError,
    ) : ProviderOutcome

    @Serializable
    @SerialName("failed")
    data class Failed(val error: SDKError) : ProviderOutcome
}

@Serializable
data class ProviderResult(@SerialName("provider_id") val providerId: String, val outcome: ProviderOutcome)

@Serializable
data class SearchResult(
    val items: List<FoodGroup>,
    @SerialName("provider_results") val providerResults: List<ProviderResult>,
    @SerialName("total_count") @Serializable(with = UnsignedCountSerializer::class) val totalCount: BigInteger? = null,
    @SerialName("has_next_page") val hasNextPage: Boolean,
    @SerialName("is_partial") val isPartial: Boolean,
)

@Serializable
data class LookupResult(
    val items: List<FoodGroup>,
    @SerialName("provider_results") val providerResults: List<ProviderResult>,
    @SerialName("is_partial") val isPartial: Boolean,
)

@Serializable
sealed interface BatchItemOutcome {
    @Serializable
    @SerialName("found")
    data class Found(val food: Food) : BatchItemOutcome

    @Serializable
    @SerialName("not_found")
    data object NotFound : BatchItemOutcome

    @Serializable
    @SerialName("failed")
    data class Failed(val error: SDKError) : BatchItemOutcome
}

@Serializable
data class BatchItem(@SerialName("external_id") val externalId: String, val outcome: BatchItemOutcome)

@Serializable
data class BatchResult(
    @SerialName("provider_id") val providerId: String,
    val items: List<BatchItem>,
    @SerialName("is_partial") val isPartial: Boolean,
)
