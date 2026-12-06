namespace OpenFood;

public enum ErrorCode
{
    Network, Timeout, RateLimit, Authentication, ProviderUnavailable, UnsupportedOperation, InvalidRequest, Parse,
    Cancelled, ClientClosed,
}

public enum InvalidRequestReason
{
    EmptyQuery, EmptyProviderSelection, InvalidProviderId, DuplicateProvider, ConflictingProviderSelection, UnknownProvider,
    DisabledProvider, NoEligibleProvider, InvalidProviderDefaults, MissingCustomRanker, InvalidExternalId, EmptyBatch,
    InvalidLanguage, DuplicateFallbackLanguage, EmptyCountry, EmptyFilter,
}

public sealed record ErrorDetails(ushort? HttpStatus = null, ulong? RetryAfterMillis = null,
    InvalidRequestReason? InvalidRequest = null);

/// <summary>An error that can be shown without the source response or credentials.</summary>
public sealed record SdkError(ErrorCode Code, ErrorDetails? Details = null);

public sealed class OpenFoodException(SdkError error) : Exception(FormatMessage(error))
{
    public OpenFoodException(ErrorCode code, ErrorDetails? details = null) : this(new SdkError(code, details)) { }

    public SdkError Error { get; } = error ?? throw new ArgumentNullException(nameof(error));
    public ErrorCode Code => Error.Code;
    public ErrorDetails? Details => Error.Details;

    private static string FormatMessage(SdkError error) =>
        error?.Details?.InvalidRequest is { } reason
            ? $"OpenFood {error.Code} ({reason})"
            : $"OpenFood {error?.Code}";
}
