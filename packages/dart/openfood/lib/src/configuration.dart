part of '../openfood.dart';

/// The minimum severity of diagnostics written by a client.
enum LogLevel { none, error, warning, info, debug }

/// Client-wide settings. Omitted values use the SDK defaults.
final class ClientConfig {
  const ClientConfig({
    this.defaults,
    this.maxConcurrentProviders,
    this.cacheEnabled,
    this.cacheMaxEntries,
    this.cacheTtl,
    this.resilience,
    this.logLevel,
    this.ranker,
  });

  /// Query options applied when a request does not override them.
  final QueryOptions? defaults;
  final int? maxConcurrentProviders;
  final bool? cacheEnabled;
  final int? cacheMaxEntries;

  /// How long cached responses stay valid.
  final Duration? cacheTtl;
  final ResilienceConfig? resilience;
  final LogLevel? logLevel;

  /// Scores candidates when [RankingStrategy.custom] is selected.
  final FoodRanker? ranker;

  wire.BridgeClientConfig _toWire() => wire.BridgeClientConfig(
    defaultsJson: _optionsJson(defaults),
    maxConcurrentProviders: _u32(
      maxConcurrentProviders,
      'maxConcurrentProviders',
    ),
    cacheEnabled: cacheEnabled,
    cacheMaxEntries: _u32(cacheMaxEntries, 'cacheMaxEntries'),
    cacheTtlMillis: _millis(cacheTtl, 'cacheTtl'),
    resilience: resilience?._toWire(),
    logLevel: switch (logLevel) {
      null => null,
      LogLevel.none => wire.BridgeLogLevel.none,
      LogLevel.error => wire.BridgeLogLevel.error,
      LogLevel.warning => wire.BridgeLogLevel.warning,
      LogLevel.info => wire.BridgeLogLevel.info,
      LogLevel.debug => wire.BridgeLogLevel.debug,
    },
  );
}

/// Settings for one provider. Omitted values inherit client settings.
final class ProviderConfig {
  const ProviderConfig({
    this.enabled,
    this.priority,
    this.defaults,
    this.cacheTtl,
    this.resilience,
    this.maxCacheTtl,
    this.quota,
  });

  final bool? enabled;
  final int? priority;
  final QueryOptions? defaults;
  final Duration? cacheTtl;
  final ResilienceConfig? resilience;

  /// Source restriction for Dart-defined providers.
  final Duration? maxCacheTtl;

  /// Source quota for Dart-defined providers. Use resilience for consumer limits.
  final RateLimit? quota;

  wire.BridgeProviderConfig _toWire() => wire.BridgeProviderConfig(
    enabled: enabled,
    priority: priority == null ? null : _i32(priority!, 'priority'),
    defaultsJson: _optionsJson(defaults),
    cacheTtlMillis: _millis(cacheTtl, 'cacheTtl'),
    resilience: resilience?._toWire(),
    maxCacheTtlMillis: _millis(maxCacheTtl, 'maxCacheTtl'),
    quota: quota?._toWire(),
  );
}

/// Timeout, retry, circuit breaker and rate limit settings.
final class ResilienceConfig {
  const ResilienceConfig({
    this.timeout,
    this.maxRetries,
    this.initialBackoff,
    this.maxBackoff,
    this.failureThreshold,
    this.cooldown,
    this.rateLimit,
  });

  /// The time allowed for a provider operation.
  final Duration? timeout;
  final int? maxRetries;
  final Duration? initialBackoff;
  final Duration? maxBackoff;
  final int? failureThreshold;
  final Duration? cooldown;
  final RateLimit? rateLimit;

  wire.BridgeResilienceConfig _toWire() => wire.BridgeResilienceConfig(
    timeoutMillis: _millis(timeout, 'timeout'),
    maxRetries: _u32(maxRetries, 'maxRetries'),
    initialBackoffMillis: _millis(initialBackoff, 'initialBackoff'),
    maxBackoffMillis: _millis(maxBackoff, 'maxBackoff'),
    failureThreshold: _u32(failureThreshold, 'failureThreshold'),
    cooldownMillis: _millis(cooldown, 'cooldown'),
    rateLimit: rateLimit?._toWire(),
  );
}

/// A limit of [maxAttempts] within each [window].
final class RateLimit {
  const RateLimit({required this.maxAttempts, required this.window});

  final int maxAttempts;
  final Duration window;

  wire.BridgeRateLimit _toWire() => wire.BridgeRateLimit(
    maxAttempts: _u32(maxAttempts, 'maxAttempts')!,
    windowMillis: _millis(window, 'window')!,
  );
}

int _i32(int value, String name) =>
    RangeError.checkValueInInterval(value, -0x80000000, 0x7fffffff, name);

int? _u32(int? value, String name) => value == null
    ? null
    : RangeError.checkValueInInterval(value, 0, 0xffffffff, name);

BigInt? _millis(Duration? value, String name) {
  if (value == null) return null;
  if (value.isNegative ||
      value.inMicroseconds % Duration.microsecondsPerMillisecond != 0) {
    throw ArgumentError.value(
      value,
      name,
      'Expected a nonnegative whole number of milliseconds.',
    );
  }
  return BigInt.from(value.inMilliseconds);
}
