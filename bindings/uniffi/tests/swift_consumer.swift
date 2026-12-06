import Foundation
import OpenFoodBridge

private struct CheckFailure: Error {
    let message: String
}

private func check(_ condition: Bool, _ message: String) throws {
    if !condition { throw CheckFailure(message: message) }
}

private func decode<T: Decodable>(_ type: T.Type, _ text: String) throws -> T {
    try JSONDecoder().decode(type, from: Data(text.utf8))
}

private struct Food: Codable {
    struct Identity: Codable {
        let provider_id: String
        let external_id: String
        let gtin: String?
    }
    struct Provenance: Codable { let retrieved_at: String }
    let identity: Identity
    let name: String
    let provenance: Provenance
}

private struct QueryPacket: Decodable {
    struct Call: Decodable {
        let operation: String
        let query: String?
        let cursor: String?
        let external_id: String?
    }
    let call: Call
}

private struct SearchReply: Encodable {
    struct Outcome: Encodable {
        struct Page: Encodable {
            let operation = "search"
            let foods: [Food]
            let total_count: UInt64
            let next_cursor: String?
        }
        let status = "success"
        let reply: Page
    }
    let version = 1
    let outcome: Outcome
}

private struct SearchPage: Decodable {
    struct Group: Decodable { let primary: Food }
    let items: [Group]
    let total_count: UInt64?
    let has_next_page: Bool
}

private struct Lookup: Decodable {
    struct Outcome: Decodable { let error: ErrorCode }
    struct Provider: Decodable { let provider_id: String; let outcome: Outcome }
    let provider_results: [Provider]
}

private struct ErrorCode: Decodable { let code: String }

private actor Event {
    private var fired = false
    private var pending: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if !fired {
            await withCheckedContinuation { pending.append($0) }
        }
    }

    func signal() {
        fired = true
        for continuation in pending { continuation.resume() }
        pending.removeAll()
    }
}

private final class Pantry: HostCallback, Sendable {
    let started = Event()
    let stopped = Event()

    func call(packet: String, cancellation: Cancellation) async throws -> String {
        let request = try decode(QueryPacket.self, packet).call
        try check(request.operation == "search", "expected native search dispatch")
        if request.query == "hold" {
            await started.signal()
            await cancellation.whenCancelled()
            await stopped.signal()
            throw BridgeError.Failure(payload: #"{"code":"cancelled"}"#)
        }
        if request.query == "fail" { throw CheckFailure(message: "private callback text") }
        let food = Food(
            identity: .init(provider_id: "pantry", external_id: request.cursor ?? "one", gtin: "036000291452"),
            name: "Pantry oats",
            provenance: .init(retrieved_at: "2026-01-01T00:00:00.123456789Z")
        )
        let page = SearchReply.Outcome.Page(
            foods: [food], total_count: .max, next_cursor: request.cursor == nil ? "two" : nil
        )
        return String(decoding: try JSONEncoder().encode(SearchReply(outcome: .init(reply: page))), as: UTF8.self)
    }
}

private final class Ranker: HostCallback, Sendable {
    private struct Request: Decodable {
        let query: String
        let candidates: [Candidate]
        struct Candidate: Decodable { let food: Food; let priority: Int32 }
    }
    private struct Reply: Encodable {
        let status = "success"
        let scores: [Int64]
    }

    func call(packet: String, cancellation: Cancellation) async throws -> String {
        let request = try decode(Request.self, packet)
        try check(!cancellation.isCancelled(), "ranker received a cancelled attempt")
        try check(request.query == "oats" && request.candidates[0].priority == 7, "ranker query and priority")
        return String(decoding: try JSONEncoder().encode(Reply(scores: [.min])), as: UTF8.self)
    }
}

@main
private struct Consumer {
    private static let capabilities = #"{"text_search":true,"barcode_lookup":false,"id_lookup":false,"batch_lookup":false,"pagination":true,"upstream_field_selection":false,"filters":{"brand":false,"category":false,"country":false},"localization":{"language":false,"country":false},"restrictions":{"allow_caching":false,"allow_raw_data":false,"allow_extensions":false}}"#

    static func main() async throws {
        let pantry = Pantry()
        let client = try BridgeClient(configuration: #"{"log_level":"none"}"#, ranker: Ranker())
        try check(client.lifecycle() == "created", "initial lifecycle")
        try client.registerHost(id: "pantry", capabilities: capabilities, callback: pantry, policy: #"{"priority":7}"#)
        let options = #"{"ranking":"custom","deduplicate":false}"#
        let page = try await client.search(query: "oats", queryOptions: options, cancellation: nil)
        let first = try decode(SearchPage.self, page.resultJson())
        try check(first.total_count == .max && first.has_next_page, "exact page count and continuation")
        try check(first.items[0].primary.identity.gtin == "00036000291452", "canonical GTIN")
        try check(first.items[0].primary.provenance.retrieved_at == "2026-01-01T00:00:00.123456789Z", "exact provenance timestamp")
        guard let next = try await page.nextPage(cancellation: nil) else { throw CheckFailure(message: "missing second page") }
        let second = try decode(SearchPage.self, next.resultJson())
        try check(second.items[0].primary.identity.external_id == "two", "pagination cursor")
        try check(try await next.nextPage(cancellation: nil) == nil, "exhausted cursor")

        let failure = try await client.search(query: "fail", queryOptions: nil, cancellation: nil).resultJson()
        try check(try decode(Lookup.self, failure).provider_results[0].outcome.error.code == "parse", "typed callback error")
        try check(!failure.contains("private callback text"), "callback error leaked its text")
        try check(try convertUnit(amount: 2, source: "kg", target: "g") == 2_000, "Rust unit conversion")

        let cancellation = Cancellation()
        let pending = Task { try await client.search(query: "hold", queryOptions: nil, cancellation: cancellation) }
        await pantry.started.wait()
        try client.removeProvider(id: "pantry")
        cancellation.cancel()
        do {
            _ = try await pending.value
            throw CheckFailure(message: "cancelled search resolved")
        } catch BridgeError.Failure(let payload) {
            try check(try decode(ErrorCode.self, payload).code == "cancelled", "explicit request cancellation")
        }
        await pantry.stopped.wait()

        let environment = ProcessInfo.processInfo.environment
        for id in ["off", "usda"] {
            guard let library = environment["OPENFOOD_\(id.uppercased())_LIBRARY"] else {
                throw CheckFailure(message: "provider fixture library missing")
            }
            let configuration = id == "off"
                ? #"{"user_agent":"OpenFood fixture/0.1 (contact@example.invalid)","endpoints":{"product_base":"https://127.0.0.1:9","search_base":"https://127.0.0.1:9"}}"#
                : #"{"access":"proxy","base_url":"https://127.0.0.1:9/fdc/v1"}"#
            try client.registerNative(id: id, path: library, configuration: configuration, policy: nil)
            let lookup = try await client.getById(providerId: id, externalId: "fixture.invalid", queryOptions: nil, cancellation: nil)
            let result = try decode(Lookup.self, lookup).provider_results[0]
            try check(result.provider_id == id && result.outcome.error.code == "invalid_request", "installed provider dispatch")
        }
        await client.shutdown()
        try check(client.lifecycle() == "closed", "closed lifecycle")
        print("PASS OpenFood Swift UniFFI bridge")
    }
}
