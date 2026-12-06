public enum ErrorCode: String, Codable, Sendable {
    case network, timeout
    case rateLimit = "rate_limit"
    case authentication
    case providerUnavailable = "provider_unavailable"
    case unsupportedOperation = "unsupported_operation"
    case invalidRequest = "invalid_request"
    case parse, cancelled
    case clientClosed = "client_closed"
}

public enum InvalidRequestReason: String, Codable, Sendable {
    case emptyQuery = "empty_query"
    case emptyProviderSelection = "empty_provider_selection"
    case invalidProviderId = "invalid_provider_id"
    case duplicateProvider = "duplicate_provider"
    case conflictingProviderSelection = "conflicting_provider_selection"
    case unknownProvider = "unknown_provider"
    case disabledProvider = "disabled_provider"
    case noEligibleProvider = "no_eligible_provider"
    case invalidProviderDefaults = "invalid_provider_defaults"
    case missingCustomRanker = "missing_custom_ranker"
    case invalidExternalId = "invalid_external_id"
    case emptyBatch = "empty_batch"
    case invalidLanguage = "invalid_language"
    case duplicateFallbackLanguage = "duplicate_fallback_language"
    case emptyCountry = "empty_country"
    case emptyFilter = "empty_filter"
}

public struct ErrorDetails: Codable, Equatable, Sendable {
    public let httpStatus: UInt16?
    public let retryAfterMillis: UInt64?
    public let invalidRequest: InvalidRequestReason?

    public init(httpStatus: UInt16? = nil, retryAfterMillis: UInt64? = nil, invalidRequest: InvalidRequestReason? = nil) {
        self.httpStatus = httpStatus
        self.retryAfterMillis = retryAfterMillis
        self.invalidRequest = invalidRequest
    }

    private enum CodingKeys: String, CodingKey {
        case httpStatus = "http_status"
        case retryAfterMillis = "retry_after_millis"
        case invalidRequest = "invalid_request"
    }
}

/// A failure with an SDK error code and redacted, machine-readable details.
public struct SDKError: Error, Codable, Equatable, Sendable, CustomStringConvertible {
    public let code: ErrorCode
    public let details: ErrorDetails

    public init(_ code: ErrorCode, details: ErrorDetails = ErrorDetails()) {
        self.code = code
        self.details = details
    }

    public var description: String {
        if let reason = details.invalidRequest {
            return "OpenFood \(code.rawValue) (\(reason.rawValue))"
        }
        return "OpenFood \(code.rawValue)"
    }

    private enum CodingKeys: String, CodingKey { case code, details }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        code = try values.decode(ErrorCode.self, forKey: .code)
        details = try values.decodeIfPresent(ErrorDetails.self, forKey: .details) ?? ErrorDetails()
    }
}
