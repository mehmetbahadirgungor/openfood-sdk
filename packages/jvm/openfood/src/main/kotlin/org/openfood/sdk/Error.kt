package org.openfood.sdk

import java.math.BigInteger
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

@Serializable
enum class ErrorCode {
    @SerialName("network") NETWORK,
    @SerialName("timeout") TIMEOUT,
    @SerialName("rate_limit") RATE_LIMIT,
    @SerialName("authentication") AUTHENTICATION,
    @SerialName("provider_unavailable") PROVIDER_UNAVAILABLE,
    @SerialName("unsupported_operation") UNSUPPORTED_OPERATION,
    @SerialName("invalid_request") INVALID_REQUEST,
    @SerialName("parse") PARSE,
    @SerialName("cancelled") CANCELLED,
    @SerialName("client_closed") CLIENT_CLOSED,
}

@Serializable
enum class InvalidRequestReason {
    @SerialName("empty_query") EMPTY_QUERY,
    @SerialName("empty_provider_selection") EMPTY_PROVIDER_SELECTION,
    @SerialName("invalid_provider_id") INVALID_PROVIDER_ID,
    @SerialName("duplicate_provider") DUPLICATE_PROVIDER,
    @SerialName("conflicting_provider_selection") CONFLICTING_PROVIDER_SELECTION,
    @SerialName("unknown_provider") UNKNOWN_PROVIDER,
    @SerialName("disabled_provider") DISABLED_PROVIDER,
    @SerialName("no_eligible_provider") NO_ELIGIBLE_PROVIDER,
    @SerialName("invalid_provider_defaults") INVALID_PROVIDER_DEFAULTS,
    @SerialName("missing_custom_ranker") MISSING_CUSTOM_RANKER,
    @SerialName("invalid_external_id") INVALID_EXTERNAL_ID,
    @SerialName("empty_batch") EMPTY_BATCH,
    @SerialName("invalid_language") INVALID_LANGUAGE,
    @SerialName("duplicate_fallback_language") DUPLICATE_FALLBACK_LANGUAGE,
    @SerialName("empty_country") EMPTY_COUNTRY,
    @SerialName("empty_filter") EMPTY_FILTER,
}

@Serializable
data class ErrorDetails @JvmOverloads constructor(
    @SerialName("http_status") val httpStatus: Int? = null,
    @SerialName("retry_after_millis") @Serializable(with = UnsignedCountSerializer::class) val retryAfterMillis: BigInteger? = null,
    @SerialName("invalid_request") val invalidRequest: InvalidRequestReason? = null,
)

/** A structured failure safe to inspect without copying an upstream response. */
@Serializable
data class SDKError @JvmOverloads constructor(val code: ErrorCode, val details: ErrorDetails = ErrorDetails())

class SDKException(val error: SDKError) : RuntimeException(
    error.details.invalidRequest?.let { "OpenFood ${error.code.name.lowercase()} (${it.name.lowercase()})" }
        ?: "OpenFood ${error.code.name.lowercase()}"
) {
    @JvmOverloads
    constructor(code: ErrorCode, details: ErrorDetails = ErrorDetails()) : this(SDKError(code, details))

    val code: ErrorCode get() = error.code
    val details: ErrorDetails get() = error.details
}
