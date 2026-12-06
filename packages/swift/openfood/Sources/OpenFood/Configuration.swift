/// An exact, nonnegative duration used by client and provider policies.
public struct PolicyDuration: Encodable, Equatable, Sendable {
    public let seconds: UInt64
    public let nanoseconds: UInt32

    public static func seconds(_ value: UInt64) -> Self {
        Self(seconds: value, nanoseconds: 0)
    }

    public static func milliseconds(_ value: UInt64) -> Self {
        Self(seconds: value / 1_000, nanoseconds: UInt32(value % 1_000) * 1_000_000)
    }

    private enum CodingKeys: String, CodingKey {
        case seconds = "secs"
        case nanoseconds = "nanos"
    }
}

public enum LogLevel: String, Encodable, Sendable {
    case none, error, warning, info, debug
}

public struct CachePolicy: Encodable, Sendable {
    public var enabled: Bool?
    public var maxEntries: UInt64?
    public var ttl: PolicyDuration?

    public init(enabled: Bool? = nil, maxEntries: UInt64? = nil, ttl: PolicyDuration? = nil) {
        self.enabled = enabled
        self.maxEntries = maxEntries
        self.ttl = ttl
    }

    private enum CodingKeys: String, CodingKey {
        case enabled, ttl
        case maxEntries = "max_entries"
    }
}

public struct RetryPolicy: Encodable, Sendable {
    public var maxRetries: UInt32?
    public var initialBackoff: PolicyDuration?
    public var maxBackoff: PolicyDuration?

    public init(maxRetries: UInt32? = nil, initialBackoff: PolicyDuration? = nil, maxBackoff: PolicyDuration? = nil) {
        self.maxRetries = maxRetries
        self.initialBackoff = initialBackoff
        self.maxBackoff = maxBackoff
    }

    private enum CodingKeys: String, CodingKey {
        case maxRetries = "max_retries"
        case initialBackoff = "initial_backoff"
        case maxBackoff = "max_backoff"
    }
}

public struct CircuitBreakerPolicy: Encodable, Sendable {
    public var failureThreshold: UInt32?
    public var cooldown: PolicyDuration?

    public init(failureThreshold: UInt32? = nil, cooldown: PolicyDuration? = nil) {
        self.failureThreshold = failureThreshold
        self.cooldown = cooldown
    }

    private enum CodingKeys: String, CodingKey {
        case failureThreshold = "failure_threshold"
        case cooldown
    }
}

public struct RequestQuota: Encodable, Sendable {
    public var maxAttempts: UInt32
    public var window: PolicyDuration

    public init(maxAttempts: UInt32, window: PolicyDuration) {
        self.maxAttempts = maxAttempts
        self.window = window
    }

    private enum CodingKeys: String, CodingKey {
        case maxAttempts = "max_attempts"
        case window
    }
}

public struct ResiliencePolicy: Encodable, Sendable {
    public var timeout: PolicyDuration?
    public var retry: RetryPolicy?
    public var circuitBreaker: CircuitBreakerPolicy?
    public var rateLimit: RequestQuota?

    public init(
        timeout: PolicyDuration? = nil, retry: RetryPolicy? = nil,
        circuitBreaker: CircuitBreakerPolicy? = nil, rateLimit: RequestQuota? = nil
    ) {
        self.timeout = timeout
        self.retry = retry
        self.circuitBreaker = circuitBreaker
        self.rateLimit = rateLimit
    }

    private enum CodingKeys: String, CodingKey {
        case timeout, retry
        case circuitBreaker = "circuit_breaker"
        case rateLimit = "rate_limit"
    }
}

public struct ClientConfiguration: Encodable, Sendable {
    public var defaults: QueryOptions?
    public var maxConcurrentProviders: UInt64?
    public var cache: CachePolicy?
    public var resilience: ResiliencePolicy?
    public var logLevel: LogLevel?

    public init(
        defaults: QueryOptions? = nil, maxConcurrentProviders: UInt64? = nil,
        cache: CachePolicy? = nil, resilience: ResiliencePolicy? = nil, logLevel: LogLevel? = nil
    ) {
        self.defaults = defaults
        self.maxConcurrentProviders = maxConcurrentProviders
        self.cache = cache
        self.resilience = resilience
        self.logLevel = logLevel
    }

    private enum CodingKeys: String, CodingKey {
        case defaults, cache, resilience
        case maxConcurrentProviders = "max_concurrent_providers"
        case logLevel = "log_level"
    }
}

public struct ProviderPolicy: Encodable, Sendable {
    public var enabled: Bool?
    public var priority: Int32?
    public var defaults: QueryOptions?
    public var cacheTtl: PolicyDuration?
    public var resilience: ResiliencePolicy?

    public init(
        enabled: Bool? = nil, priority: Int32? = nil, defaults: QueryOptions? = nil,
        cacheTtl: PolicyDuration? = nil, resilience: ResiliencePolicy? = nil
    ) {
        self.enabled = enabled
        self.priority = priority
        self.defaults = defaults
        self.cacheTtl = cacheTtl
        self.resilience = resilience
    }

    private enum CodingKeys: String, CodingKey {
        case enabled, priority, defaults, resilience
        case cacheTtl = "cache_ttl"
    }
}

/// Source limits apply independently of the application's provider policy.
public struct HostProviderLimits: Sendable {
    public var maxCacheTtl: PolicyDuration?
    public var quota: RequestQuota?

    public init(maxCacheTtl: PolicyDuration? = nil, quota: RequestQuota? = nil) {
        self.maxCacheTtl = maxCacheTtl
        self.quota = quota
    }
}
