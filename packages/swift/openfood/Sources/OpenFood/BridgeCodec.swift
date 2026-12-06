import Foundation
import OpenFoodBridge

enum BridgeCodec {
    static func encode(_ value: some Encodable) throws -> String {
        do {
            return String(decoding: try JSONEncoder().encode(value), as: UTF8.self)
        } catch {
            throw SDKError(.invalidRequest)
        }
    }

    static func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        do {
            return try JSONDecoder().decode(type, from: Data(json.utf8))
        } catch {
            throw SDKError(.parse)
        }
    }

    static func call<T>(_ operation: () throws -> T) throws -> T {
        do {
            return try operation()
        } catch let error as BridgeError {
            throw sdkError(error)
        }
    }

    static func cancellable<T: Sendable>(_ operation: @Sendable (Cancellation) async throws -> T) async throws -> T {
        let cancellation = Cancellation()
        do {
            return try await withTaskCancellationHandler {
                try await operation(cancellation)
            } onCancel: {
                cancellation.cancel()
            }
        } catch let error as BridgeError {
            throw sdkError(error)
        } catch is CancellationError {
            throw SDKError(.cancelled)
        }
    }

    static func callbackError(_ error: any Error) -> BridgeError {
        let failure = error as? SDKError ?? SDKError(error is CancellationError ? .cancelled : .parse)
        let safePayload = (try? encode(failure)) ?? #"{"code":"parse"}"#
        return .Failure(payload: safePayload)
    }

    private static func sdkError(_ error: BridgeError) -> SDKError {
        switch error {
        case .Failure(let payload): return (try? decode(SDKError.self, payload)) ?? SDKError(.parse)
        }
    }
}
