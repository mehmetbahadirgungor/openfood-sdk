package org.openfood.sdk

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

@Serializable
@ConsistentCopyVisibility
data class PolicyDuration private constructor(
    @SerialName("secs") val seconds: Long,
    @SerialName("nanos") val nanoseconds: Int,
) {
    init {
        require(seconds >= 0 && nanoseconds in 0 until 1_000_000_000) { "Invalid OpenFood policy duration" }
    }

    companion object {
        @JvmStatic fun seconds(value: Long) = PolicyDuration(value, 0)
        @JvmStatic fun milliseconds(value: Long) = PolicyDuration(value / 1_000, (value % 1_000).toInt() * 1_000_000)
    }
}

@Serializable
enum class LogLevel {
    @SerialName("none") NONE,
    @SerialName("error") ERROR,
    @SerialName("warning") WARNING,
    @SerialName("info") INFO,
    @SerialName("debug") DEBUG,
}

@Serializable
data class CachePolicy @JvmOverloads constructor(
    val enabled: Boolean? = null,
    @SerialName("max_entries") val maxEntries: Long? = null,
    val ttl: PolicyDuration? = null,
)

@Serializable
data class RetryPolicy @JvmOverloads constructor(
    @SerialName("max_retries") val maxRetries: Long? = null,
    @SerialName("initial_backoff") val initialBackoff: PolicyDuration? = null,
    @SerialName("max_backoff") val maxBackoff: PolicyDuration? = null,
)

@Serializable
data class CircuitBreakerPolicy @JvmOverloads constructor(
    @SerialName("failure_threshold") val failureThreshold: Long? = null,
    val cooldown: PolicyDuration? = null,
)

@Serializable
data class RequestQuota(@SerialName("max_attempts") val maxAttempts: Long, val window: PolicyDuration)

@Serializable
data class ResiliencePolicy @JvmOverloads constructor(
    val timeout: PolicyDuration? = null,
    val retry: RetryPolicy? = null,
    @SerialName("circuit_breaker") val circuitBreaker: CircuitBreakerPolicy? = null,
    @SerialName("rate_limit") val rateLimit: RequestQuota? = null,
)

@Serializable
data class ClientConfiguration @JvmOverloads constructor(
    val defaults: QueryOptions? = null,
    @SerialName("max_concurrent_providers") val maxConcurrentProviders: Long? = null,
    val cache: CachePolicy? = null,
    val resilience: ResiliencePolicy? = null,
    @SerialName("log_level") val logLevel: LogLevel? = null,
)

@Serializable
data class ProviderPolicy @JvmOverloads constructor(
    val enabled: Boolean? = null,
    val priority: Int? = null,
    val defaults: QueryOptions? = null,
    @SerialName("cache_ttl") val cacheTtl: PolicyDuration? = null,
    val resilience: ResiliencePolicy? = null,
)

@Serializable
data class HostProviderLimits @JvmOverloads constructor(
    @SerialName("max_cache_ttl") val maxCacheTtl: PolicyDuration? = null,
    val quota: RequestQuota? = null,
)
