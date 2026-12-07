//
//  IBPBlockSimulation.swift
//  CryptoOnramp Example
//

import Foundation

@_spi(InternalOnlyAPI) import StripeCore
@_spi(InternalOnlyAPI) import StripePaymentSheet

/// Simulates a consumer with bank payments disabled on Link's legacy sheet.
final class IBPBlockSimulation: URLProtocol {
    private var forwardingTask: URLSessionDataTask?

    static func configure(on apiClient: STPAPIClient) {
        let configuration = apiClient.urlSession.configuration
        let protocolClasses = configuration.protocolClasses ?? []
        let isInstalled = protocolClasses.contains { $0 == IBPBlockSimulation.self }

        guard isInstalled != apiClient.isTestmode else { return }

        if apiClient.isTestmode {
            // Use the legacy Link sheet from the blocked-bank reproduction.
            PaymentSheet.NativeSheetFeatureFlags.nativeSheetEnabledOverride = false
            configuration.protocolClasses = [IBPBlockSimulation.self] + protocolClasses
        } else {
            PaymentSheet.NativeSheetFeatureFlags.nativeSheetEnabledOverride = nil
            configuration.protocolClasses = protocolClasses.filter { $0 != IBPBlockSimulation.self }
        }

        apiClient.urlSession = URLSession(configuration: configuration)
    }

    override class func canInit(with request: URLRequest) -> Bool {
        guard let url = request.url, url.host == "api.stripe.com", url.path.hasPrefix("/v1/consumers/") else {
            return false
        }

        return ["lookup", "start_verification", "confirm_verification"].contains(url.lastPathComponent)
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        // Only the SDK's session installs this protocol. The shared session sends the original request.
        forwardingTask = URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
            guard let self else { return }

            guard error == nil, let response = response as? HTTPURLResponse, let url = response.url else {
                client?.urlProtocol(self, didFailWithError: error ?? URLError(.badServerResponse))

                return
            }

            var body = data ?? Data()

            if (200..<300).contains(response.statusCode) {
                do {
                    body = try Self.fixtureBody(for: url.lastPathComponent, liveData: body)
                } catch {
                    client?.urlProtocol(self, didFailWithError: error)

                    return
                }
            }

            // URLSession delivers decoded bytes. The original length and encoding can describe a different body.
            let headers = (response.allHeaderFields as? [String: String] ?? [:]).filter {
                !["content-length", "content-encoding"].contains($0.key.lowercased())
            }

            let reply = HTTPURLResponse(url: url, statusCode: response.statusCode, httpVersion: nil, headerFields: headers) ?? response
            client?.urlProtocol(self, didReceive: reply, cacheStoragePolicy: .notAllowed)

            client?.urlProtocol(self, didLoad: body)

            client?.urlProtocolDidFinishLoading(self)
        }

        forwardingTask?.resume()
    }

    override func stopLoading() {
        forwardingTask?.cancel()
    }

    /// Uses the entire recorded response, substituting JSON values tied to this sign-in.
    private static func fixtureBody(for endpoint: String, liveData: Data) throws -> Data {
        guard let live = (try? JSONSerialization.jsonObject(with: liveData)) as? [String: Any],
              let consumer = live["consumer_session"] as? [String: Any] else {
            return liveData
        }

        let name: String
        switch endpoint {
        case "lookup":
            if live["link_auth_intent"] is [String: Any] {
                name = "IBPBlockedAuthIntentLookup"
            } else if let sessions = consumer["verification_sessions"] as? [[String: Any]], !sessions.isEmpty {
                name = "IBPBlockedReturningLookup"
            } else {
                name = "IBPBlockedLookup"
            }

        case "start_verification":
            name = "IBPBlockedStartVerification"
        case "confirm_verification":
            name = "IBPBlockedConfirmVerification"
        default:
            return liveData
        }

        guard let url = Bundle.main.url(forResource: name, withExtension: "json") else {
            throw CocoaError(.fileReadNoSuchFile)
        }

        let template = try String(contentsOf: url, encoding: .utf8)
        let body = try template.replacing(#/"\{\{([a-z0-9_.]+)\}\}"/#) { match in
            var value: Any? = live
            for key in match.1.split(separator: ".") {
                if let index = Int(key), let array = value as? [Any], array.indices.contains(index) {
                    value = array[index]
                } else {
                    value = (value as? [String: Any])?[String(key)]
                }
            }

            let data = try JSONSerialization.data(withJSONObject: value ?? NSNull(), options: .fragmentsAllowed)

            return String(decoding: data, as: UTF8.self)
        }

        NSLog("[IBP simulation] Using %@.json", name)

        return Data(body.utf8)
    }
}
