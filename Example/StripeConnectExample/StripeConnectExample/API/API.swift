//
//  API.swift
//  StripeConnect Example
//
//  Created by Chris Mays on 8/23/24.
//

import Foundation

struct API {
    static func appInfo(baseURL: String = AppSettings.shared.selectedServerBaseURL) async -> Result<AppInfo, APIError> {
        await apiRequest(path: "app_info", baseURL: baseURL)
    }

    static func accountSession(merchantId: String? = nil,
                               requireStripeUserAuthentication: Bool = AppSettings.shared.requireStripeUserAuthentication,
                               baseURL: String = AppSettings.shared.selectedServerBaseURL) async -> Result<AccountSessionResponse, APIError> {
        var body: [String: Any]?
        if requireStripeUserAuthentication {
            body = ["components": requireStripeUserAuthenticationComponents]
            body?["accountId"] = merchantId
        }
        return await apiRequest(path: "account_session",
                                method: "POST",
                                headers: merchantId.map { ["account": $0] } ?? [:],
                                body: body,
                                baseURL: baseURL)
    }

    // The backend replaces its default components with these, so they mirror its defaults with sign-in required.
    private static let requireStripeUserAuthenticationComponents: [String: Any] = {
        let accountFeatures: [String: Any] = [
            "external_account_collection": true,
            "disable_stripe_user_authentication": false,
        ]
        let payoutFeatures: [String: Any] = accountFeatures.merging([
            "instant_payouts": true,
            "standard_payouts": true,
            "edit_payout_schedule": true,
        ]) { $1 }
        return [
            "account_onboarding": ["enabled": true, "features": accountFeatures],
            "payouts": ["enabled": true, "features": payoutFeatures],
            "payments": ["enabled": true],
            "check_scanning": ["enabled": true],
            "notification_banner": ["enabled": true, "features": accountFeatures],
            "account_management": ["enabled": true, "features": accountFeatures],
            "balances": ["enabled": true, "features": payoutFeatures],
        ]
    }()

    static func apiRequest<Response: Codable>(path: String,
                                              method: String = "GET",
                                              headers: [String: String] = [:],
                                              body: [String: Any]? = nil,
                                              baseURL: String = AppSettings.shared.selectedServerBaseURL) async -> Result<Response, APIError> {
        guard let baseUrl = URL(string: baseURL) else {
            return .failure(.invalidURL)
        }
        let url = baseUrl.appendingPathComponent(path)
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.allHTTPHeaderFields = headers
        do {
            if let body {
                request.httpBody = try JSONSerialization.data(withJSONObject: body)
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            }
            let decoder = JSONDecoder()
            decoder.keyDecodingStrategy = .convertFromSnakeCase
            let (data, response)  = try await URLSession.shared.data(for: request)
            guard let httpResponse = response as? HTTPURLResponse,
                  httpResponse.statusCode == 200 else {
                do {
                    return .failure(.responseError(response: try decoder.decode(APIErrorResponse.self, from: data)))
                } catch {
                    return .failure(.failedToParse(error: error))
                }
            }
            do {
                return .success(try decoder.decode(Response.self, from: data))
            } catch {
                return .failure(.failedToParse(error: error))
            }
        } catch {
            return .failure(.networkError(error: error))
        }
    }
}
