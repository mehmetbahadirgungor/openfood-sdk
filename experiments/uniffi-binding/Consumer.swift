import Foundation
import OpenFoodPocBinding

private final class SwiftProvider: Provider {
    func search(query: String) async throws -> String {
        await Task.yield()
        if query == "error" {
            throw SearchError.ProviderFailed(detail: "swift provider failure")
        }
        return "swift:\(query)"
    }
}

@main
struct Consumer {
    static func main() async throws {
        let first = Client()
        let second = Client()
        precondition(first.register(id: "test", provider: SwiftProvider()))
        precondition(!first.register(id: "test", provider: SwiftProvider()))
        precondition(second.register(id: "test", provider: SwiftProvider()))
        async let apple = first.search(id: "test", query: "apple")
        async let yogurt = first.search(id: "test", query: "süt")
        let values = try await [apple, yogurt]
        precondition(values == ["swift:apple", "swift:süt"])
        do {
            _ = try await first.search(id: "test", query: "error")
            fatalError("expected typed Swift callback error")
        } catch SearchError.ProviderFailed(let message) {
            precondition(message == "swift provider failure")
        }
        precondition(first.remove(id: "test"))
        do {
            _ = try await first.search(id: "test", query: "")
            fatalError("expected unknown provider")
        } catch SearchError.UnknownProvider {}
        let isolated = try await second.search(id: "test", query: "")
        precondition(isolated == "swift:")
        print("PASS Swift UniFFI async callbacks, typed errors and instance isolation")
    }
}
