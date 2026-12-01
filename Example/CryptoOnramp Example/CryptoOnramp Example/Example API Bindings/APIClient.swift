//
//  APIClient.swift
//  CryptoOnramp Example
//
//  Created by Michael Liberatore on 8/19/25.
//

import Combine
import Foundation

/// Client for the [Crypto Onramp example backend](https://github.com/stripe-samples/crypto-embedded-components-onramp/tree/main/crypto-onramp/backend).
@MainActor
final class APIClient: ObservableObject {
    static let shared = APIClient()

    @Published private(set) var backendSession: BackendSession?

    private(set) var sessionRejectionError: APIError?

    private let session: URLSession
    private let baseURL = URL(string: "https://crypto-onramp-backend.vercelapp.stripe.dev")
    private let jsonDecoder: JSONDecoder
    private let jsonEncoder: JSONEncoder

    /// The session used for protected customer and Onramp requests.
    var authenticatedSession: BackendSession {
        get throws {
            guard let backendSession else { throw APIError.missingSession }

            return backendSession
        }
    }

    private init(session: URLSession = .shared) {
        self.session = session

        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .secondsSince1970
        self.jsonDecoder = decoder

        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.dateEncodingStrategy = .secondsSince1970
        self.jsonEncoder = encoder

        // Discard credentials from the previous demo backend.
        UserDefaults.standard.removeObject(forKey: "seamlessSignInDetails")

        if ProcessInfo.processInfo.environment["ResetBackendSessionOnLaunch"] == "true" {
            // UI tests request a clean session on their first launch.
            clearAuthState()
        } else {
            backendSession = BackendSessionStore.load()
        }
    }

    enum HTTPMethod: String {
        case GET
        case POST
    }

    enum APIError: Error, LocalizedError {
        case httpError(status: Int, message: String, code: String?)
        case missingSession

        var errorDescription: String? {
            switch self {
            case .httpError(let status, let message, let code):
                return "HTTP \(status), code: \(code ?? "unknown"), message: \(message)"
            case .missingSession:
                return "Sign in with Link to continue."
            }
        }
    }

    func setBackendSession(_ backendSession: BackendSession) {
        sessionRejectionError = nil
        self.backendSession = backendSession
        BackendSessionStore.save(backendSession)
    }

    func clearAuthState(sessionRejectionError: APIError? = nil) {
        self.sessionRejectionError = sessionRejectionError
        backendSession = nil
        BackendSessionStore.remove()
    }

    func request<T: Decodable, Body: Encodable>(
        _ path: String,
        method: HTTPMethod = .GET,
        body: Body? = nil,
        bearerToken: String? = nil,
        headers: [String: String] = [:],
        queryItems: [URLQueryItem]? = nil
    ) async throws -> T {
        let data = try body.map { try jsonEncoder.encode($0) }
        return try await performRequest(
            path,
            method: method,
            bodyData: data,
            bearerToken: bearerToken,
            headers: headers,
            queryItems: queryItems
        )
    }

    func request<T: Decodable>(
        _ path: String,
        method: HTTPMethod = .GET,
        bearerToken: String? = nil,
        headers: [String: String] = [:],
        queryItems: [URLQueryItem]? = nil
    ) async throws -> T {
        try await performRequest(
            path,
            method: method,
            bodyData: nil,
            bearerToken: bearerToken,
            headers: headers,
            queryItems: queryItems
        )
    }

    private func performRequest<T: Decodable>(
        _ path: String,
        method: HTTPMethod,
        bodyData: Data?,
        bearerToken: String?,
        headers: [String: String],
        queryItems: [URLQueryItem]?
    ) async throws -> T {
        guard let baseURL = baseURL, var components = URLComponents(url: baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false) else {
            throw URLError(.badURL)
        }

        if let queryItems {
            components.queryItems = queryItems
        }

        guard let url = components.url else {
            throw URLError(.badURL)
        }

        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = method.rawValue
        urlRequest.addValue("application/json", forHTTPHeaderField: "Accept")

        if let bodyData {
            urlRequest.httpBody = bodyData
            urlRequest.addValue("application/json", forHTTPHeaderField: "Content-Type")
        }

        headers.forEach { key, value in
            urlRequest.addValue(value, forHTTPHeaderField: key)
        }

        if let bearerToken {
            urlRequest.addValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization")
        }

        let (data, response) = try await session.data(for: urlRequest)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }

        guard (200...299).contains(httpResponse.statusCode) else {
            if let apiErrorBody = try? jsonDecoder.decode(APIErrorBody.self, from: data) {
                let backendError = apiErrorBody.error
                let error = APIError.httpError(
                    status: httpResponse.statusCode,
                    message: backendError.message,
                    code: backendError.code
                )

                // An earlier request can fail after the user signs in to a new session.
                if backendError.requiresLinkAuthorization, let bearerToken, bearerToken == backendSession?.sessionToken {
                    clearAuthState(sessionRejectionError: error)
                }

                throw error
            } else {
                let message = String(data: data, encoding: .utf8) ?? "Unknown error"
                throw APIError.httpError(status: httpResponse.statusCode, message: message, code: nil)
            }
        }

        return try jsonDecoder.decode(T.self, from: data)
    }
}

/// Decodable structure for parsing demo-backend errors in their expected format.
private struct APIErrorBody: Decodable {
    struct BackendError: Decodable {
        let code: String
        let message: String

        var requiresLinkAuthorization: Bool {
            code == "invalid_session_token"
                || code == "link_authorization_required"
                || code == "link_reauthorization_required"
                || code == "link_sso_unavailable"
        }
    }

    let error: BackendError
}
