import Foundation
import OpenFood
import OpenFoodUsdaNative

public struct USDAProvider: Sendable, CustomReflectable, CustomStringConvertible {
    private enum Configuration: Sendable, Encodable {
        case apiKey(String)
        case proxy(URL)

        private enum CodingKeys: String, CodingKey {
            case access
            case apiKey = "api_key"
            case baseUrl = "base_url"
        }

        func encode(to encoder: Encoder) throws {
            var values = encoder.container(keyedBy: CodingKeys.self)
            switch self {
            case .apiKey(let key):
                try values.encode("api_key", forKey: .access)
                try values.encode(key, forKey: .apiKey)
            case .proxy(let url):
                try values.encode("proxy", forKey: .access)
                try values.encode(url, forKey: .baseUrl)
            }
        }
    }

    private let configuration: Configuration

    public init(apiKey: String) { configuration = .apiKey(apiKey) }
    public init(proxyBaseURL: URL) { configuration = .proxy(proxyBaseURL) }

    public var description: String { "USDAProvider" }
    public var customMirror: Mirror { Mirror(self, children: [:]) }

    public func register(with client: OpenFoodClient, policy: ProviderPolicy? = nil) throws {
        guard let location = openfood_usda_native_path_v1(),
              let path = String(validatingCString: location), !path.isEmpty else {
            throw SDKError(.providerUnavailable)
        }
        try client.registerNativeProvider(
            id: "usda", libraryURL: URL(fileURLWithPath: path), configuration: configuration, policy: policy
        )
    }
}
