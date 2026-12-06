import Foundation
import OpenFood
import OpenFoodOffNative

public struct OpenFoodFacts: Sendable {
    public struct Endpoints: Encodable, Sendable {
        let productBase: URL
        let searchBase: URL

        public init(productBase: URL, searchBase: URL) {
            self.productBase = productBase
            self.searchBase = searchBase
        }

        private enum CodingKeys: String, CodingKey {
            case productBase = "product_base"
            case searchBase = "search_base"
        }
    }

    private struct Configuration: Encodable, Sendable {
        let userAgent: String
        let endpoints: Endpoints?

        private enum CodingKeys: String, CodingKey {
            case userAgent = "user_agent"
            case endpoints
        }
    }

    private let configuration: Configuration

    /// Supply the application name, version and contact information in the user agent.
    public init(userAgent: String, endpoints: Endpoints? = nil) {
        configuration = Configuration(userAgent: userAgent, endpoints: endpoints)
    }

    public func register(with client: OpenFoodClient, policy: ProviderPolicy? = nil) throws {
        guard let location = openfood_off_native_path_v1(),
              let path = String(validatingCString: location), !path.isEmpty else {
            throw SDKError(.providerUnavailable)
        }
        try client.registerNativeProvider(
            id: "off", libraryURL: URL(fileURLWithPath: path), configuration: configuration, policy: policy
        )
    }
}
