//
//  LinkControllerAuthenticationTests.swift
//  StripePaymentSheetTests
//

import OHHTTPStubs
import OHHTTPStubsSwift
@testable @_spi(InternalOnlyAPI) import StripeCore
@testable @_spi(InternalOnlyAPI) import StripeCoreTestUtils
@testable @_spi(InternalOnlyAPI) import StripePaymentSheet
import XCTest

#if !os(visionOS)
@MainActor
final class LinkControllerAuthenticationTests: APIStubbedTestCase {
    private let content = LinkController.AuthenticationContent(
        title: "Continue with Link",
        subtitle: "Sign in",
        // Not the consent that Link's payment sign-up records, so a test fails if this one gets lost.
        consentAction: .entered_phone_number_email_clicked_save_with_link_identity
    )
    private var window: UIWindow?

    override func setUp() {
        super.setUp()
        PaymentSheet.LinkFeatureFlags.nativeLinkEnabledOverride = true
        // Link's screens start verification and attestation on their own; only the requests a test stubs succeed.
        stub { _ in true } response: { _ in
            HTTPStubsResponse(data: Data(), statusCode: 400, headers: nil)
        }
        StubbedBackend.stubSessions(paymentMethods: "\"card\", \"link\"")
        addTeardownBlock { @MainActor [weak self] in
            self?.window?.rootViewController?.dismiss(animated: false)
            self?.window?.isHidden = true
            self?.window = nil
            LinkAccountContext.shared.account = nil
            PaymentSheet.LinkFeatureFlags.nativeLinkEnabledOverride = nil
        }
    }

    func testVerifiedAccountForTheSameEmailAuthenticatesWithoutPresenting() async throws {
        // Given Link already has a verified session for the user
        let controller = try await makeController()
        await share(verifiedAccount())
        let host = TestViewController(onPresentChild: { _ in XCTFail("A verified session must not present Link") })

        // When Identity asks for the same email, in any case
        var result: Result<LinkController.AuthenticationResult, Error>?
        controller.presentForAuthentication(email: "USER@example.com", content: content, from: host) { result = $0 }

        // Then it's authenticated right away
        guard case .success(.authenticated) = result else {
            return XCTFail("Expected an immediate authentication, got \(String(describing: result))")
        }
    }

    func testAccountThatTheLookupReturnsVerifiedAuthenticatesWithoutPresenting() async throws {
        // Given Link's lookup returns a session that's already verified
        let controller = try await makeController()
        stub { $0.url?.path == "/v1/consumers/sessions/lookup" } response: { _ in
            HTTPStubsResponse(jsonObject: [
                "exists": true,
                "publishable_key": "pk_test_abc123",
                "consumer_session": [
                    "client_secret": "client_secret",
                    "email_address": "foo@bar.com",
                    "redacted_formatted_phone_number": "(***) *** **55",
                    "verification_sessions": [],
                    "current_authentication_level": "2FA",
                    "minimum_authentication_level": "1FA",
                ] as [String: Any],
            ], statusCode: 200, headers: nil)
        }
        let host = TestViewController(onPresentChild: { _ in XCTFail("A verified session must not present Link") })

        // When Identity signs in with that email
        let result = await withCheckedContinuation { continuation in
            controller.presentForAuthentication(email: "foo@bar.com", content: content, from: host) {
                continuation.resume(returning: $0)
            }
        }

        // Then it's authenticated without showing Link
        guard case .success(.authenticated) = result else {
            return XCTFail("Expected an authentication, got \(result)")
        }
        XCTAssertEqual(controller.linkAccount?.sessionState, .verified)
    }

    func testWithoutAnEmailLinksSheetAsksForOne() async throws {
        // Given another account's verified session is shared
        let controller = try await makeController()
        await share(verifiedAccount())
        let presented = expectation(description: "Link's sheet is presented")
        let host = makeHost { if $0 is any PaymentSheetContainer { presented.fulfill() } }

        // When Identity has no email to sign in with
        var result: Result<LinkController.AuthenticationResult, Error>?
        controller.presentForAuthentication(email: nil, content: content, from: host) { result = $0 }

        // Then that session isn't reused and Link's sheet asks for an email
        XCTAssertNil(LinkAccountContext.shared.account)
        await fulfillment(of: [presented], timeout: 5)
        XCTAssertNil(result)
    }

    func testTappingOutsideLinksSheetCancels() async throws {
        // Given Link's sheet is asking for an email
        var results: [Result<LinkController.AuthenticationResult, Error>] = []
        let sheet = try await presentSheet(of: makeController(), email: nil) { results.append($0) }

        // When the user taps outside the sheet
        sheet.didTapOrSwipeToDismiss()

        // Then the caller learns that the user canceled
        await waitUntil { !results.isEmpty }
        XCTAssertEqual(results.count, 1)
        guard case .success(.canceled)? = results.first else {
            return XCTFail("Expected a cancellation, got \(String(describing: results.first))")
        }
    }

    func testCancelDuringDismissalKeepsTheAuthentication() async throws {
        // Given Link's sheet is asking for an email
        var results: [Result<LinkController.AuthenticationResult, Error>] = []
        let sheet = try await presentSheet(of: makeController(), email: nil) { results.append($0) }
        let coordinator = try XCTUnwrap((sheet.contentStack.first as? PayWithLinkViewController.SignUpViewController)?.coordinator)

        // When the user is authenticated and a cancel arrives while the sheet is dismissing
        coordinator.accountUpdated(verifiedAccount())
        coordinator.cancel(shouldReturnToPaymentSheet: false)
        await waitUntil { sheet.presentingViewController == nil && !results.isEmpty }

        // Then only the authentication is reported
        XCTAssertEqual(results.count, 1, "\(results)")
        guard case .success(.authenticated)? = results.first else {
            return XCTFail("Expected an authentication, got \(results)")
        }
    }

    func testSigningUpSendsTheCallersConsentAndRequestSurface() async throws {
        // Given Identity opened Link's sheet without an email
        var signUpBody: String?
        stub { $0.url?.path == "/v1/consumers/sessions/lookup" } response: { _ in
            HTTPStubsResponse(jsonObject: ["exists": false, "error_message": "No consumer found"], statusCode: 200, headers: nil)
        }
        stub { $0.url?.path == "/v1/consumers/accounts/sign_up" } response: { request in
            signUpBody = String(data: request.httpBodyOrBodyStream ?? Data(), encoding: .utf8)
            return HTTPStubsResponse(data: Data(), statusCode: 400, headers: nil)
        }
        let controller = try await makeController(requestSurface: .identityProduct)
        let sheet = try await presentSheet(of: controller, email: nil, phoneNumber: "+15555555555")
        let signUp = try XCTUnwrap(sheet.contentStack.first?.children.compactMap { $0 as? LinkSignUpViewController }.first)

        // When the user enters an email that has no Link account and signs up
        let emailField = try XCTUnwrap(firstTextField(in: signUp.view))
        emailField.text = "new@example.com"
        emailField.sendActions(for: .editingChanged)
        let signUpButton = try XCTUnwrap(signUp.stackView.arrangedSubviews.last as? UIControl)
        await waitUntil { signUpButton.isEnabled }
        signUpButton.sendActions(for: .touchUpInside)

        // Then the new account records Identity's consent, not the one for payments
        await waitUntil { signUpBody != nil }
        let fields = try XCTUnwrap(signUpBody).components(separatedBy: "&")
        XCTAssertTrue(fields.contains("consent_action=entered_phone_number_email_clicked_save_with_link_identity"), "\(fields)")
        // ...and the account that the sheet looked up belongs to Identity's surface
        XCTAssertTrue(fields.contains("request_surface=ios_identity_product"), "\(fields)")
    }

    func testExistingAccountIsVerifiedInLinksDialog() async throws {
        // Given the email belongs to an account that needs a code
        let controller = try await makeController()
        StubbedBackend.stubLookup()
        let presented = expectation(description: "Verification dialog is presented")
        let host = makeHost { if $0 is LinkAuthFlowViewController { presented.fulfill() } }

        // When Identity signs in with that email
        controller.presentForAuthentication(email: "foo@bar.com", content: content, from: host) { _ in }

        // Then Link's verification dialog asks for the code
        await fulfillment(of: [presented], timeout: 5)
    }

    func testSwitchingAccountContinuesInLinksSheet() async throws {
        // Given Link's verification dialog is asking for a code
        let controller = try await makeController()
        StubbedBackend.stubLookup()
        var verificationViewController: LinkAuthFlowViewController?
        let verificationPresented = expectation(description: "Verification dialog is presented")
        let sheetPresented = expectation(description: "Link's sheet is presented")
        let host = makeHost { viewController in
            if let viewController = viewController as? LinkAuthFlowViewController {
                verificationViewController = viewController
                verificationPresented.fulfill()
            } else if viewController is any PaymentSheetContainer {
                sheetPresented.fulfill()
            }
        }
        var result: Result<LinkController.AuthenticationResult, Error>?
        controller.presentForAuthentication(email: "foo@bar.com", content: content, from: host) { result = $0 }
        await fulfillment(of: [verificationPresented], timeout: 5)
        let dialog = try XCTUnwrap(verificationViewController)
        await waitUntil { !dialog.isBeingPresented }
        XCTAssertNotNil(LinkAccountContext.shared.account)

        // When the user says it isn't their account
        dialog.coordinator.cancel(switchAccount: true)

        // Then Link's sheet asks for another email
        await fulfillment(of: [sheetPresented], timeout: 5)
        XCTAssertNil(LinkAccountContext.shared.account)
        XCTAssertNil(result)
    }
}

private extension LinkControllerAuthenticationTests {
    func makeController(requestSurface: LinkRequestSurface = .cryptoOnramp) async throws -> LinkController {
        let apiClient = stubbedAPIClient()
        // A test-mode key keeps Link from leaving for the web when the simulator can't attest.
        apiClient.publishableKey = "pk_test_123"
        return try await LinkController.create(apiClient: apiClient, mode: .setup, requestSurface: requestSurface)
    }

    /// Starts authentication and returns Link's sheet once it's fully presented.
    func presentSheet(
        of controller: LinkController,
        email: String?,
        phoneNumber: String? = nil,
        completion: @escaping (Result<LinkController.AuthenticationResult, Error>) -> Void = { _ in }
    ) async throws -> any PaymentSheetContainer {
        var sheet: (any PaymentSheetContainer)?
        let presented = expectation(description: "Link's sheet is presented")
        let host = makeHost {
            guard let container = $0 as? any PaymentSheetContainer else { return }
            sheet = container
            presented.fulfill()
        }
        controller.presentForAuthentication(email: email, phoneNumber: phoneNumber, content: content, from: host, completion: completion)
        await fulfillment(of: [presented], timeout: 5)
        let container = try XCTUnwrap(sheet)
        await waitUntil { !container.isBeingPresented }
        return container
    }

    func verifiedAccount() -> PaymentSheetLinkAccount {
        LinkStubs.account(
            session: .make(
                clientSecret: "client_secret",
                emailAddress: "user@example.com",
                redactedFormattedPhoneNumber: "(***) *** **55",
                unredactedPhoneNumber: nil,
                phoneNumberCountry: "US",
                verificationSessions: [],
                supportedPaymentDetailsTypes: [],
                mobileFallbackWebviewParams: nil,
                currentAuthenticationLevel: .twoFactorAuth,
                minimumAuthenticationLevel: .oneFactorAuth
            )
        )
    }

    /// Shares `account` with every `LinkController`, which picks it up on the main queue.
    func share(_ account: PaymentSheetLinkAccount) async {
        LinkAccountContext.shared.account = account
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }

    func makeHost(onPresentChild: @escaping (UIViewController) -> Void) -> UIViewController {
        let host = TestViewController(onPresentChild: onPresentChild)
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = host
        window.makeKeyAndVisible()
        self.window = window
        return host
    }

    func firstTextField(in view: UIView) -> UITextField? {
        for subview in view.subviews {
            if let textField = subview as? UITextField ?? firstTextField(in: subview) {
                return textField
            }
        }
        return nil
    }

    func waitUntil(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<100 {
            if condition() { return }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        if !condition() {
            XCTFail("Timed out waiting for the condition", file: file, line: line)
        }
    }
}
#endif
