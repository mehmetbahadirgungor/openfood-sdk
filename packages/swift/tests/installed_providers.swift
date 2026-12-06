import Foundation
import OpenFood
#if canImport(OpenFoodOff)
import OpenFoodOff
#endif
#if canImport(OpenFoodUsda)
import OpenFoodUsda
#endif

private struct CheckFailure: Error {
    let message: String
}

private func check(_ condition: Bool, _ message: String) throws {
    if !condition { throw CheckFailure(message: message) }
}

@main
struct InstalledProviders {
    static func main() async throws {
        let client = try OpenFoodClient(configuration: ClientConfiguration(
            resilience: ResiliencePolicy(timeout: .seconds(2), retry: RetryPolicy(maxRetries: 0)),
            logLevel: LogLevel.none
        ))
        var installed: [String] = []
        guard let endpoint = ProcessInfo.processInfo.environment["OPENFOOD_FIXTURE_HTTPS_URL"],
              let base = URL(string: endpoint) else { throw CheckFailure(message: "missing loopback fixture URL") }
        #if canImport(OpenFoodOff)
        let userAgent = "OpenFood Swift fixture/0.1 (contact@example.invalid)"
        let endpoints = OpenFoodFacts.Endpoints(productBase: base, searchBase: base)
        try OpenFoodFacts(userAgent: userAgent, endpoints: endpoints).register(with: client)
        installed.append("off")

        var insecure = URLComponents(url: base, resolvingAgainstBaseURL: false)!
        insecure.scheme = "http"
        let invalidBase = insecure.url!
        let invalidEndpoints = OpenFoodFacts.Endpoints(productBase: invalidBase, searchBase: base)
        do {
            let rejected = try OpenFoodClient()
            try OpenFoodFacts(userAgent: userAgent, endpoints: invalidEndpoints).register(with: rejected)
            throw CheckFailure(message: "OFF accepted an insecure endpoint")
        } catch let error as SDKError {
            try check(error.code == .invalidRequest, "OFF validates HTTPS")
        }
        #endif

        #if canImport(OpenFoodUsda)
        let key = "synthetic_fixture_token"
        let credentialed = USDAProvider(apiKey: key)
        try check(!String(reflecting: credentialed).contains(key), "USDA debug redaction")
        try check(Mirror(reflecting: credentialed).children.isEmpty, "USDA mirror redaction")
        let proxy = USDAProvider(proxyBaseURL: base.appending(path: "fdc/v1"))
        try proxy.register(with: client, policy: ProviderPolicy(priority: 5))
        installed.append("usda")
        try check(try client.provider(id: "usda")?.priority == 5, "native registration policy")
        #endif

        try check(!installed.isEmpty, "provider fixture has no dependencies")
        try check(try client.providers().map(\.id).sorted() == installed.sorted(), "installed provider isolation")
        for id in installed {
            let result = try await client.getById(providerId: id, externalId: "fixture.invalid")
            try check(result.providerResults.first?.outcome.error?.code == .invalidRequest, "native provider dispatch")
        }
        if installed.contains("usda") {
            let result = try await client.getById(providerId: "usda", externalId: "90001")
            try check(result.providerResults.first?.outcome.error?.code == .network, "native HTTPS transport attempted a loopback connection")
        }
        await client.close()
        print("PASS SwiftPM installed providers \(installed.joined(separator: ","))")
    }
}
