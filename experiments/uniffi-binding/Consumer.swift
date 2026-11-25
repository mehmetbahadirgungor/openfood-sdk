import Dispatch
import Foundation
import OpenFoodPocBinding
#if canImport(OpenFoodOff) && canImport(OpenFoodUsda)
import OpenFoodOff
import OpenFoodUsda
#endif

private final class SwiftProvider: Provider {
    func search(query: String) async throws -> String {
        await Task.yield()
        if query == "error" {
            throw SearchError.ProviderFailed(detail: "swift provider failure")
        }
        return "swift:\(query)"
    }
}

private actor Gate {
    private var entered = false
    private var waiting: CheckedContinuation<Void, Never>?
    private var release: CheckedContinuation<Void, Never>?

    func pause() async {
        await withCheckedContinuation { continuation in
            release = continuation
            markEntered()
        }
    }

    func markEntered() {
        entered = true
        waiting?.resume()
        waiting = nil
    }

    func waitUntilEntered() async {
        if !entered {
            await withCheckedContinuation { waiting = $0 }
        }
    }

    func resume() {
        release?.resume()
        release = nil
    }
}

private final class PausedProvider: Provider {
    let gate: Gate

    init(gate: Gate) {
        self.gate = gate
    }

    func search(query: String) async throws -> String {
        await gate.pause()
        return "paused:\(query)"
    }
}

private final class CancellableProvider: Provider {
    let entered = Gate()
    let stopped = Gate()

    func search(query: String) async throws -> String {
        await entered.markEntered()
        do {
            try await Task.sleep(for: .seconds(10))
            return query
        } catch {
            await stopped.markEntered()
            throw error
        }
    }
}

private func verifyCancellation(_ client: Client, deadline: Duration?) async throws {
    let provider = CancellableProvider()
    precondition(client.register(id: "cancel", provider: provider))
    defer { _ = client.remove(id: "cancel") }
    let cancellation = Cancellation()
    let operation = Task {
        try await withTaskCancellationHandler {
            try await client.searchCancellable(id: "cancel", query: "apple", cancellation: cancellation)
        } onCancel: {
            cancellation.cancel()
        }
    }
    await provider.entered.waitUntilEntered()
    if let deadline { try await Task.sleep(for: deadline) }
    operation.cancel()
    do {
        _ = try await operation.value
        fatalError("Cancelled Swift operation completed successfully")
    } catch SearchError.Cancelled {
        await provider.stopped.waitUntilEntered()
    }
}

#if os(macOS)
private func onFourThreads(_ operation: @escaping @Sendable (Int) -> Void) {
    let ready = DispatchSemaphore(value: 0)
    let go = DispatchSemaphore(value: 0)
    let group = DispatchGroup()
    for index in 0..<4 {
        group.enter()
        Thread.detachNewThread {
            ready.signal()
            precondition(go.wait(timeout: .now() + 5) == .success)
            operation(index)
            group.leave()
        }
    }
    for _ in 0..<4 { precondition(ready.wait(timeout: .now() + 5) == .success) }
    for _ in 0..<4 { go.signal() }
    precondition(group.wait(timeout: .now() + 5) == .success)
}

private func verifyThreadedRegistry(_ client: Client) async throws {
    onFourThreads { index in
        precondition(client.register(id: "thread-\(index)", provider: SwiftProvider()))
    }
    try await withThrowingTaskGroup(of: String.self) { group in
        for index in 0..<4 {
            group.addTask { try await client.search(id: "thread-\(index)", query: "\(index)") }
        }
        var results = Set<String>()
        for try await result in group { results.insert(result) }
        precondition(results == Set((0..<4).map { "swift:\($0)" }))
    }
    onFourThreads { index in
        precondition(client.remove(id: "thread-\(index)"))
    }
    print("PASS Swift shared UniFFI registry on four OS threads")
}

#endif

@main
struct Consumer {
    static func main() async throws {
        let first = Client()
        let second = Client()
        #if os(macOS)
        try await verifyThreadedRegistry(first)
        #endif
        #if canImport(OpenFoodOff) && canImport(OpenFoodUsda)
        precondition(first.register(id: "off", provider: OffProvider()))
        precondition(first.register(id: "usda", provider: UsdaProvider()))
        let off = try await first.search(id: "off", query: "apple")
        let usda = try await first.search(id: "usda", query: "rice")
        precondition(off == "off:apple" && usda == "usda:rice")
        print("PASS independent SwiftPM provider packages share one UniFFI client")
        #endif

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
        let gate = Gate()
        var paused: PausedProvider? = PausedProvider(gate: gate)
        weak var retained = paused
        precondition(first.register(id: "test", provider: paused!))
        paused = nil
        async let pending = first.search(id: "test", query: "rice")
        await gate.waitUntilEntered()
        precondition(first.remove(id: "test"))
        precondition(retained != nil)
        precondition(first.register(id: "test", provider: SwiftProvider()))
        let replacement = try await first.search(id: "test", query: "rice")
        precondition(replacement == "swift:rice")
        await gate.resume()
        let completed = try await pending
        precondition(completed == "paused:rice")
        for _ in 0..<100 {
            if retained == nil { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        precondition(retained == nil)
        try await verifyCancellation(first, deadline: nil)
        try await verifyCancellation(first, deadline: .milliseconds(50))
        print("PASS Swift cancellation and timeout reached the provider")
        print("PASS Swift callback replacement and release after in-flight operation")
        print("PASS Swift UniFFI async callbacks, typed errors and instance isolation")
    }
}
