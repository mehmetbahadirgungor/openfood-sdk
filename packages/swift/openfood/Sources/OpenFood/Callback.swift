import OpenFoodBridge

final class ProviderCallback: HostCallback {
    let provider: any FoodProvider

    init(_ provider: any FoodProvider) { self.provider = provider }

    func call(packet: String, cancellation: Cancellation) async throws -> String {
        do {
            let request = try BridgeCodec.decode(ProviderPacket.self, packet)
            guard request.version == 1 else { throw SDKError(.parse) }
            let signal = RequestCancellation(native: cancellation)
            try signal.checkCancellation()
            let context = request.options.context(signal)
            switch request.call {
            case .search(let search):
                let page = try await provider.search(search, context: context)
                return try response(SearchReply(page: page))
            case .barcode(let gtin):
                let result = try await provider.getByBarcode(gtin, context: context)
                return try response(BarcodeReply(result: result))
            case .id(let externalId):
                let food = try await provider.getById(externalId, context: context)
                return try response(IdReply(food: food))
            case .batch(let ids):
                let items = try await provider.getBatch(ids, context: context)
                return try response(BatchReply(items: items))
            }
        } catch {
            throw BridgeCodec.callbackError(error)
        }
    }

    private func response<T: Encodable>(_ payload: T) throws -> String {
        try BridgeCodec.encode(ProviderResponse(outcome: ProviderSuccess(reply: payload)))
    }
}

final class RankerCallback: HostCallback {
    let rank: Ranker

    init(_ rank: @escaping Ranker) { self.rank = rank }

    func call(packet: String, cancellation: Cancellation) async throws -> String {
        do {
            let request = try BridgeCodec.decode(RankRequest.self, packet)
            let signal = RequestCancellation(native: cancellation)
            try signal.checkCancellation()
            let scores = try await rank(request.candidates, request.query, signal)
            return try BridgeCodec.encode(RankReply(scores: scores))
        } catch {
            throw BridgeCodec.callbackError(error)
        }
    }

    private struct RankRequest: Decodable {
        let query: String
        let candidates: [RankingCandidate]
    }

    private struct RankReply: Encodable {
        let status = "success"
        let scores: [Int64]
    }
}

private struct ProviderPacket: Decodable {
    let version: UInt16
    let call: ProviderCall
    let options: ProviderOptions
}

private enum ProviderCall: Decodable {
    case search(ProviderSearchRequest)
    case barcode(String)
    case id(String)
    case batch([String])

    private enum Operation: String, Decodable { case search, barcode, id, batch }
    private enum CodingKeys: String, CodingKey {
        case operation, query, cursor, filters, gtin
        case pageSize = "page_size"
        case externalId = "external_id"
        case externalIds = "external_ids"
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        switch try values.decode(Operation.self, forKey: .operation) {
        case .search:
            self = .search(ProviderSearchRequest(
                query: try values.decode(String.self, forKey: .query),
                pageSize: try values.decode(UInt32.self, forKey: .pageSize),
                cursor: try values.decodeIfPresent(String.self, forKey: .cursor),
                filters: try values.decode(SearchFilters.self, forKey: .filters)
            ))
        case .barcode: self = .barcode(try values.decode(String.self, forKey: .gtin))
        case .id: self = .id(try values.decode(String.self, forKey: .externalId))
        case .batch: self = .batch(try values.decode([String].self, forKey: .externalIds))
        }
    }
}

private struct ProviderOptions: Decodable {
    let projection: FoodProjection
    let language: String?
    let country: String?
    let languageFallback: LanguageFallback
    let fallbackLanguages: [String]

    func context(_ cancellation: RequestCancellation) -> ProviderContext {
        ProviderContext(
            projection: projection, language: language, country: country,
            languageFallback: languageFallback, fallbackLanguages: fallbackLanguages, cancellation: cancellation
        )
    }

    private enum CodingKeys: String, CodingKey {
        case projection, language, country
        case languageFallback = "language_fallback"
        case fallbackLanguages = "fallback_languages"
    }
}

private struct ProviderResponse<T: Encodable>: Encodable {
    let version: UInt16 = 1
    let outcome: ProviderSuccess<T>
}

private struct ProviderSuccess<T: Encodable>: Encodable {
    let status = "success"
    let reply: T
}

private struct SearchReply: Encodable {
    let operation = "search"
    let foods: [Food]
    let totalCount: UInt64?
    let nextCursor: String?
    let partialError: SDKError?

    init(page: ProviderSearchPage) {
        foods = page.foods
        totalCount = page.totalCount
        nextCursor = page.nextCursor
        partialError = page.partialError
    }

    private enum CodingKeys: String, CodingKey {
        case operation, foods
        case totalCount = "total_count"
        case nextCursor = "next_cursor"
        case partialError = "partial_error"
    }
}

private struct BarcodeReply: Encodable {
    let operation = "barcode"
    let foods: [Food]
    let partialError: SDKError?

    init(result: ProviderBarcodeResult) {
        foods = result.foods
        partialError = result.partialError
    }

    private enum CodingKeys: String, CodingKey {
        case operation, foods
        case partialError = "partial_error"
    }
}

private struct IdReply: Encodable {
    let operation = "id"
    let food: Food?
}

private struct BatchReply: Encodable {
    let operation = "batch"
    let items: [BatchItem]
}
