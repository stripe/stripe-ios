//
//  InstantMicrodepositsStub.swift
//  FinancialConnections Example
//
//  Created by Mat Schmid on 2026-12-07.
//  Copyright © 2026 Stripe, Inc. All rights reserved.
//

import Foundation
@_spi(InternalOnlyAPI) import StripeCore

/// Stubs the backend responses of the instant (RTP) microdeposit verification flow so the native
/// panes can be tested before the backend enables the flow for native SDKs.
///
/// When enabled, the Financial Connections sheet uses an `STPAPIClient` whose requests go through
/// `InstantMicrodepositsStubURLProtocol`:
/// - Manual entry (`attach_payment_account` with a bank account), `microdeposit_status`,
///   `verify_microdeposit`, `detach_payment_account`, and `complete` are answered locally.
/// - Every other Stripe API request is sent to the real backend. Any manifest in the response is
///   changed so that manual entry is allowed and uses microdeposits.
///
/// Enter `$0.32` and `$0.45` to verify. Any other amounts use up one of three attempts.
enum InstantMicrodepositsStub {

    enum Mode: String, CaseIterable, Identifiable, Hashable {
        case off = "off"
        case depositsArrive = "deposits_arrive"
        case depositsFailToArrive = "deposits_fail_to_arrive"

        var id: String {
            return rawValue
        }

        var displayName: String {
            switch self {
            case .off:
                return "Off"
            case .depositsArrive:
                return "Deposits arrive"
            case .depositsFailToArrive:
                return "Deposits fail"
            }
        }
    }

    /// The amounts, in cents, that verify the bank account.
    static let correctAmountsInCents = [32, 45]
    static let maxNumberOfAttempts = 3

    static var mode: Mode {
        get {
            let environment = ProcessInfo.processInfo.environment
            if environment["UITesting"] != nil {
                // UI tests choose the mode at launch so a value saved by an earlier run can't leak in.
                return environment["UITesting_instant_microdeposits_stub_mode"].flatMap(Mode.init(rawValue:)) ?? .off
            }
            return PlaygroundUserDefaults.instantMicrodepositsStubMode.flatMap(Mode.init(rawValue:)) ?? .off
        }
        set {
            PlaygroundUserDefaults.instantMicrodepositsStubMode = newValue.rawValue
        }
    }

    /// Returns an API client that stubs the instant microdeposit flow, or `nil` if the stub is off.
    static func makeAPIClientIfEnabled(publishableKey: String) -> STPAPIClient? {
        guard mode != .off else {
            return nil
        }
        InstantMicrodepositsStubURLProtocol.reset(mode: mode)

        let configuration = URLSessionConfiguration.default
        configuration.protocolClasses = [InstantMicrodepositsStubURLProtocol.self] + (configuration.protocolClasses ?? [])
        let apiClient = STPAPIClient(publishableKey: publishableKey)
        apiClient.urlSession = URLSession(configuration: configuration)
        return apiClient
    }
}

final class InstantMicrodepositsStubURLProtocol: URLProtocol {

    private enum Endpoint: String, CaseIterable {
        case attachPaymentAccount = "link_account_sessions/attach_payment_account"
        case microdepositStatus = "link_account_sessions/microdeposit_status"
        case verifyMicrodeposit = "link_account_sessions/verify_microdeposit"
        case detachPaymentAccount = "link_account_sessions/detach_payment_account"
        case complete = "link_account_sessions/complete"
    }

    /// State shared by every stubbed request in one presentation of the sheet.
    private struct State {
        var mode: InstantMicrodepositsStub.Mode = .off
        var manifest: [String: Any]?
        var bankAccount: (last4: String, routingNumber: String)?
        var remainingAttempts = InstantMicrodepositsStub.maxNumberOfAttempts
        var numberOfStatusChecks = 0
        var isVerified = false
    }

    private static let lock = NSLock()
    private static var state = State()
    // Sends forwarded requests without this protocol, so they reach the real backend.
    private static let forwardingSession = URLSession(configuration: .default)

    private var forwardingTask: URLSessionDataTask?
    private var isStopped = false

    static func reset(mode: InstantMicrodepositsStub.Mode) {
        withState { $0 = State(mode: mode) }
    }

    @discardableResult
    private static func withState<T>(_ block: (inout State) -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return block(&state)
    }

    // MARK: - URLProtocol

    override static func canInit(with request: URLRequest) -> Bool {
        // Handle every Stripe API request so manifests in real responses can be changed.
        return request.url?.host == "api.stripe.com"
    }

    override static func canonicalRequest(for request: URLRequest) -> URLRequest {
        return request
    }

    override func startLoading() {
        // The body can only be read once because `URLSession` provides it as a stream.
        let body = Self.body(of: request)
        guard let endpoint = Self.endpoint(for: request) else {
            forward(request, body: body)
            return
        }
        let parameters = Self.formParameters(of: request, body: body)

        switch endpoint {
        case .attachPaymentAccount:
            guard
                parameters.first(where: { $0.name == "type" })?.value == "bank_account",
                let accountNumber = parameters.first(where: { $0.name == "bank_account[account_number]" })?.value
            else {
                // Only manual entry is stubbed.
                forward(request, body: body)
                return
            }
            let routingNumber = parameters.first { $0.name == "bank_account[routing_number]" }?.value ?? ""
            Self.withState { $0.bankAccount = (String(accountNumber.suffix(4)), routingNumber) }
            // Attaching a bank account takes a moment on the real backend.
            respond(with: attachResponse(), afterDelay: 1)
        case .microdepositStatus:
            respond(with: microdepositStatusResponse(), afterDelay: 0.5)
        case .verifyMicrodeposit:
            let amounts = parameters
                .filter { $0.name.hasPrefix("amounts[amounts]") }
                .compactMap { $0.value.flatMap(Int.init) }
            respond(with: verifyResponse(amountsInCents: amounts), afterDelay: 1)
        case .detachPaymentAccount:
            Self.withState { state in
                state = State(mode: state.mode, manifest: state.manifest)
            }
            // Like the backend, wrap the manifest in a client update.
            respond(with: ["manifest": Self.manifest(nextPane: "manual_entry"), "visual": [:]], afterDelay: 0.5)
        case .complete:
            guard let completeResponse = completeResponse(parameters: parameters) else {
                // The customer didn't use manual entry, so complete the real session.
                forward(request, body: body)
                return
            }
            respond(with: completeResponse, afterDelay: 0.5)
        }
    }

    override func stopLoading() {
        isStopped = true
        forwardingTask?.cancel()
    }

    // MARK: - Responses

    private func attachResponse() -> [String: Any] {
        let businessName = Self.businessName
        let last4 = Self.withState { $0.bankAccount?.last4 } ?? "6789"
        return [
            "id": Self.withState { $0.manifest?["id"] as? String } ?? "las_stub",
            "next_pane": "manual_entry_sending_microdeposit_pane",
            "microdeposit_verification_method": "amounts",
            "display": [
                "manual_entry_sending_microdeposit_pane": [
                    "screen": [
                        "id": "manual_entry_sending_microdeposit_content",
                        "header": [
                            "title": "Sending deposits",
                            "alignment": "center",
                        ],
                        "body": [
                            "entries": [
                                Self.textEntry(
                                    id: "manual_entry_sending_microdeposit_text_body",
                                    text: "We're sending 2 small deposits to verify your bank account. This can take up to 2 minutes.",
                                    alignment: "center"
                                ),
                            ],
                        ],
                        "footer": [
                            "primary_cta": [
                                "id": "continue",
                                "label": "Continue",
                                "action": "manual_entry_amounts_verification_pane",
                            ],
                        ],
                    ],
                ],
                "manual_entry_amounts_verification_pane": [
                    "screen": [
                        "id": "manual_entry_verify_amounts_content",
                        "header": ["title": "Verify your bank account"],
                        "body": [
                            "entries": [
                                Self.textEntry(
                                    id: "manual_entry_verify_amounts_text_body",
                                    text: "We sent 2 small deposits to your bank account ending in \(last4). Confirm the amounts below."
                                ),
                                Self.textEntry(id: "manual_entry_verify_descriptor_code_drawer_heading", text: "Having trouble?"),
                                Self.textEntry(
                                    id: "manual_entry_verify_descriptor_code_drawer_body",
                                    text: "The deposits were sent at \(Self.formattedCurrentTime) and can take a couple of minutes to arrive. Try refreshing your transactions by signing out and back into your bank portal."
                                ),
                                Self.textEntry(id: "manual_entry_verify_descriptor_code_drawer_cta", text: "OK"),
                                Self.textEntry(id: "manual_entry_verify_descriptor_code_link_cta", text: "Having trouble?"),
                                Self.textEntry(id: "manual_entry_verify_descriptor_code_cta_after_first_click", text: "Still having trouble?"),
                                Self.textEntry(
                                    id: "manual_entry_verify_amounts_still_having_trouble_drawer_heading",
                                    text: "Still having trouble?"
                                ),
                                Self.textEntry(
                                    id: "manual_entry_verify_amounts_still_having_trouble_drawer_instructions",
                                    text: "Wait 1–2 minutes for 2 deposits to appear in your bank account. You may need to sign out and back into your bank portal to refresh your transactions."
                                ),
                                Self.textEntry(
                                    id: "manual_entry_verify_amounts_still_having_trouble_drawer_follow_up",
                                    text: "If you don't see the deposits, return to \(businessName) to finish up. You'll receive an email with instructions within 1-2 business days."
                                ),
                                Self.textEntry(
                                    id: "manual_entry_verify_amounts_still_having_trouble_drawer_cta",
                                    text: "Verify later"
                                ),
                            ],
                        ],
                        "footer": [
                            "primary_cta": ["id": "action", "label": "Verify"],
                        ],
                    ],
                ],
                "manual_entry_failed_pane": Self.failedPane(failureType: "deferred_verification"),
                "success_pane": Self.successPane,
            ],
        ]
    }

    private func microdepositStatusResponse() -> [String: Any] {
        let (mode, numberOfStatusChecks) = Self.withState { state -> (InstantMicrodepositsStub.Mode, Int) in
            state.numberOfStatusChecks += 1
            return (state.mode, state.numberOfStatusChecks)
        }
        // Fail on the second check, about 10 seconds after the amounts pane appears.
        if mode == .depositsFailToArrive && numberOfStatusChecks >= 2 {
            return Self.update(
                nextPane: "manual_entry_failed_pane",
                text: ["manual_entry_failed_pane": Self.failedPane(failureType: "sending_failure")]
            )
        }
        return Self.update(nextPane: "manual_entry_amounts_verification_pane", text: [:])
    }

    private func verifyResponse(amountsInCents: [Int]) -> [String: Any] {
        let isCorrect = amountsInCents.sorted() == InstantMicrodepositsStub.correctAmountsInCents.sorted()
        let remainingAttempts = Self.withState { state -> Int in
            if isCorrect {
                state.isVerified = true
            } else {
                state.remainingAttempts = max(0, state.remainingAttempts - 1)
            }
            return state.remainingAttempts
        }

        if isCorrect {
            return Self.update(nextPane: "manual_entry_success_pane", text: ["success_pane": Self.successPane])
        } else if remainingAttempts == 0 {
            return Self.update(
                nextPane: "manual_entry_failed_pane",
                text: ["manual_entry_failed_pane": Self.failedPane(failureType: "verification_failure")]
            )
        } else {
            let errorMessage = remainingAttempts == 1
                ? "Invalid amounts. 1 verification attempt remaining."
                : "Invalid amounts. \(remainingAttempts) verification attempts remaining."
            return Self.update(
                nextPane: "manual_entry_amounts_verification_pane",
                text: ["manual_entry_failed_verification_attempt": ["error_message": errorMessage]]
            )
        }
    }

    private func completeResponse(parameters: [URLQueryItem]) -> [String: Any]? {
        let (bankAccount, manifest) = Self.withState { ($0.bankAccount, $0.manifest) }
        guard let bankAccount else {
            return nil
        }
        return [
            "id": manifest?["id"] as? String ?? "fcsess_stub",
            "client_secret": parameters.first { $0.name == "client_secret" }?.value ?? "",
            "livemode": false,
            "status": "succeeded",
            "accounts": [
                "data": [],
                "has_more": false,
            ],
            "payment_account": [
                "id": "ba_stub_instant_microdeposits",
                "bank_name": "STRIPE TEST BANK",
                "last4": bankAccount.last4,
                "routing_number": bankAccount.routingNumber,
            ],
        ]
    }

    /// Allows manual entry with microdeposits in any manifest in a real response, for example
    /// from `synchronize` or `consent_acquired`, and remembers it for stubbed responses.
    private static func patchManifests(in json: [String: Any]) -> [String: Any] {
        func patch(_ manifest: [String: Any]) -> [String: Any] {
            var manifest = manifest
            manifest["allow_manual_entry"] = true
            manifest["manual_entry_uses_microdeposits"] = true
            withState { $0.manifest = manifest }
            return manifest
        }

        var json = json
        if json["allow_manual_entry"] != nil, json["next_pane"] != nil {
            // The response is a manifest.
            json = patch(json)
        } else if let manifest = json["manifest"] as? [String: Any] {
            json["manifest"] = patch(manifest)
        }
        return json
    }

    // MARK: - Content

    private static var businessName: String {
        withState { $0.manifest?["business_name"] as? String } ?? "the business"
    }

    private static var successPane: [String: Any] {
        [
            "caption": "Success",
            "sub_caption": "Your bank account was verified. Next, return to \(businessName) to finish up.",
        ]
    }

    private static func failedPane(failureType: String) -> [String: Any] {
        let title: String
        let body: String
        let ctaLabel: String
        let ctaAction: Any
        switch failureType {
        case "verification_failure":
            title = "We couldn't verify this account"
            body = "You've reached the maximum number of verification attempts. Connect a different bank account to continue."
            ctaLabel = "Connect another account"
            ctaAction = "manual_entry"
        default:
            title = "Verify your bank account later"
            body = "Return to \(businessName) to finish up. We'll send a small deposit to your bank account in 1-2 business days, then email you instructions to verify your account."
            ctaLabel = "Back to \(businessName)"
            ctaAction = NSNull()
        }
        return [
            "screen": [
                "id": "manual_entry_failed_content",
                "header": [
                    "title": title,
                    "alignment": "center",
                ],
                "body": [
                    "entries": [
                        textEntry(id: "manual_entry_failed_body", text: body, alignment: "center"),
                        textEntry(id: "manual_entry_failed_failure_type", text: failureType),
                    ],
                ],
                "footer": [
                    "primary_cta": [
                        "id": "try_again",
                        "label": ctaLabel,
                        "action": ctaAction,
                    ],
                ],
            ],
        ]
    }

    private static func textEntry(id: String, text: String, alignment: String? = nil) -> [String: Any] {
        var entry: [String: Any] = ["type": "text", "id": id, "text": text]
        entry["alignment"] = alignment
        return entry
    }

    private static var formattedCurrentTime: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "h:mm a zzz"
        return formatter.string(from: Date())
    }

    private static func manifest(nextPane: String) -> [String: Any] {
        var manifest = withState { $0.manifest } ?? [:]
        manifest["next_pane"] = nextPane
        return manifest
    }

    private static func update(nextPane: String, text: [String: Any]) -> [String: Any] {
        return [
            "manifest": manifest(nextPane: nextPane),
            "text": text,
            "visual": [:],
        ]
    }

    // MARK: - Networking

    private func respond(with json: [String: Any], afterDelay delay: TimeInterval) {
        DispatchQueue.global().asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, !self.isStopped, let url = self.request.url else { return }
            do {
                let data = try JSONSerialization.data(withJSONObject: json)
                let response = HTTPURLResponse(
                    url: url,
                    statusCode: 200,
                    httpVersion: "HTTP/1.1",
                    headerFields: [
                        "Content-Type": "application/json",
                        "Request-Id": "req_instant_microdeposits_stub",
                    ]
                )!
                self.client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                self.client?.urlProtocol(self, didLoad: data)
                self.client?.urlProtocolDidFinishLoading(self)
            } catch {
                self.client?.urlProtocol(self, didFailWithError: error)
            }
        }
    }

    /// Sends the request to the real backend and patches any manifest in a successful response.
    private func forward(_ request: URLRequest, body: Data?) {
        var forwardedRequest = request
        forwardedRequest.httpBodyStream = nil
        forwardedRequest.httpBody = body

        forwardingTask = Self.forwardingSession.dataTask(with: forwardedRequest) { [weak self] data, response, error in
            guard let self else { return }
            if let error {
                self.client?.urlProtocol(self, didFailWithError: error)
                return
            }
            guard let response = response as? HTTPURLResponse, var data else {
                self.client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
                return
            }
            var responseToDeliver: URLResponse = response
            if
                (200..<300).contains(response.statusCode),
                let url = response.url,
                let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                let transformedData = try? JSONSerialization.data(withJSONObject: Self.patchManifests(in: json))
            {
                data = transformedData
                var headerFields = response.allHeaderFields as? [String: String] ?? [:]
                // The body changed, so the original encoding and length no longer apply.
                headerFields = headerFields.filter { key, _ in
                    !["content-length", "content-encoding"].contains(key.lowercased())
                }
                responseToDeliver = HTTPURLResponse(
                    url: url,
                    statusCode: response.statusCode,
                    httpVersion: "HTTP/1.1",
                    headerFields: headerFields
                ) ?? response
            }
            self.client?.urlProtocol(self, didReceive: responseToDeliver, cacheStoragePolicy: .notAllowed)
            self.client?.urlProtocol(self, didLoad: data)
            self.client?.urlProtocolDidFinishLoading(self)
        }
        forwardingTask?.resume()
    }

    private static func endpoint(for request: URLRequest) -> Endpoint? {
        guard let path = request.url?.path else {
            return nil
        }
        return Endpoint.allCases.first { path.hasSuffix($0.rawValue) }
    }

    private static func formParameters(of request: URLRequest, body: Data?) -> [URLQueryItem] {
        if request.httpMethod == "GET" {
            return request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems } ?? []
        }
        guard let body, let bodyString = String(data: body, encoding: .utf8) else {
            return []
        }
        return URLComponents(string: "?\(bodyString)")?.queryItems ?? []
    }

    /// `URLSession` moves the body of a request into a stream before it reaches a `URLProtocol`.
    private static func body(of request: URLRequest) -> Data? {
        if let body = request.httpBody {
            return body
        }
        guard let stream = request.httpBodyStream else {
            return nil
        }
        stream.open()
        defer { stream.close() }
        var data = Data()
        let bufferSize = 4096
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
        defer { buffer.deallocate() }
        while stream.hasBytesAvailable {
            let numberOfBytesRead = stream.read(buffer, maxLength: bufferSize)
            guard numberOfBytesRead > 0 else { break }
            data.append(buffer, count: numberOfBytesRead)
        }
        return data
    }
}
