using System.Text.Json;
using System.Text.Json.Serialization;

namespace OpenFood;

public enum LogLevel { None, Error, Warning, Info, Debug }
public sealed record CachePolicy(bool? Enabled = null, ulong? MaxEntries = null, TimeSpan? Ttl = null);
public sealed record RetryPolicy(uint? MaxRetries = null, TimeSpan? InitialBackoff = null, TimeSpan? MaxBackoff = null);
public sealed record CircuitBreakerPolicy(uint? FailureThreshold = null, TimeSpan? Cooldown = null);
public sealed record RequestQuota(uint MaxAttempts, TimeSpan Window);
public sealed record ResiliencePolicy(TimeSpan? Timeout = null, RetryPolicy? Retry = null,
    CircuitBreakerPolicy? CircuitBreaker = null, RequestQuota? RateLimit = null);
public sealed record ClientConfiguration(QueryOptions? Defaults = null, ulong? MaxConcurrentProviders = null,
    CachePolicy? Cache = null, ResiliencePolicy? Resilience = null, LogLevel? LogLevel = null);
public sealed record ProviderPolicy(bool? Enabled = null, int? Priority = null, QueryOptions? Defaults = null,
    TimeSpan? CacheTtl = null, ResiliencePolicy? Resilience = null);
public sealed record HostProviderLimits(TimeSpan? MaxCacheTtl = null, RequestQuota? Quota = null);

internal sealed class DurationConverter : JsonConverter<TimeSpan>
{
    public override TimeSpan Read(ref Utf8JsonReader reader, Type typeToConvert, JsonSerializerOptions options)
    {
        using var parsed = JsonDocument.ParseValue(ref reader);
        var root = parsed.RootElement;
        if (root.ValueKind != JsonValueKind.Object || !root.TryGetProperty("secs", out var seconds)
            || !seconds.TryGetInt64(out long secs) || secs < 0 || !root.TryGetProperty("nanos", out var nanoseconds)
            || !nanoseconds.TryGetInt32(out int nanos) || nanos < 0 || nanos >= 1_000_000_000 || nanos % 100 != 0)
            throw new JsonException("Invalid OpenFood policy duration");
        try { return TimeSpan.FromTicks(checked(secs * TimeSpan.TicksPerSecond + nanos / 100)); }
        catch (OverflowException error) { throw new JsonException("OpenFood policy duration is out of range", error); }
    }

    public override void Write(Utf8JsonWriter writer, TimeSpan value, JsonSerializerOptions options)
    {
        if (value.Ticks < 0) throw new JsonException("OpenFood policy duration must be nonnegative");
        writer.WriteStartObject();
        writer.WriteNumber("secs", value.Ticks / TimeSpan.TicksPerSecond);
        writer.WriteNumber("nanos", value.Ticks % TimeSpan.TicksPerSecond * 100);
        writer.WriteEndObject();
    }
}
