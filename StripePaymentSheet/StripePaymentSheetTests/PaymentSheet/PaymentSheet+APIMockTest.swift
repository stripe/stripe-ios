//
//  PaymentSheet+APIMockTest.swift
//  StripePaymentSheet
//

import StripeCoreTestUtils
import XCTest

@testable@_spi(InternalOnlyAPI) import StripeCore
@testable@_spi(InternalOnlyAPI) import StripePayments
@testable@_spi(InternalOnlyAPI) import StripePaymentSheet
@testable@_spi(InternalOnlyAPI) import StripePaymentsTestUtils
@testable@_spi(InternalOnlyAPI) import StripeUICore

import OHHTTPStubs
import OHHTTPStubsSwift

@MainActor
final class PaymentSheetAPIMockTest: APIStubbedTestCase {
    enum MockJson {
        static let cardPaymentMethod = STPTestUtils.jsonNamed("CardPaymentMethod")!
        static let paymentIntent = STPTestUtils.jsonNamed("PaymentIntent")!
        static let setupIntent = STPTestUtils.jsonNamed("SetupIntent")!
    }

    enum MockParams {
        static let paymentIntentClientSecret = "pi_xxx_secret_xxx"
        static let publicKey = "pk_xxx"

        static func configuration(pk: String) -> PaymentSheet.Configuration {
            var config = PaymentSheet.Configuration()
            config.apiClient = STPAPIClient(publishableKey: pk)
            config.allowsDelayedPaymentMethods = true
            config.shippingDetails = {
                return .init(
                    address: .init(
                        country: "US",
                        line1: "Line 1"
                    ),
                    name: "Jane Doe",
                    phone: "5551234567"
                )
            }
            config.savePaymentMethodOptInBehavior = .requiresOptOut
            return config
        }

        static func configurationWithCustomer(pk: String) -> PaymentSheet.Configuration {
            var configuration = self.configuration(pk: pk)
            configuration.customer = .init(id: "id", ephemeralKeySecret: "ek")
            return configuration
        }

        static let cardPaymentMethod = STPPaymentMethod.decodedObject(fromAPIResponse: MockJson.cardPaymentMethod)!

        static func deferredPaymentIntentConfiguration(clientSecret: String) -> PaymentSheet.IntentConfiguration {
            .init(mode: .payment(amount: 123, currency: "USD", captureMethod: .automatic), paymentMethodTypes: ["card"]) { _, _ in return clientSecret }
        }
    }

    override func setUp() {
        super.setUp()

        stub { urlRequest in
            urlRequest.url?.absoluteString.contains("payment_methods") ?? false
        } response: { _ in
            return HTTPStubsResponse(jsonObject: MockJson.cardPaymentMethod, statusCode: 200, headers: nil)
        }

        stub { urlRequest in
            guard let pathComponents = urlRequest.url?.pathComponents, pathComponents.count >= 3 else { return false }
            return pathComponents[2] == "payment_intents" && pathComponents.last != "confirm"
        } response: { request in
            var json = MockJson.paymentIntent

            // Mock that the PI requires confirmation if it's being fetched for a deferred PI
            if request.httpMethod == "GET" {
                json["status"] = "requires_confirmation"
                json["capture_method"] = "automatic"
            }

            return HTTPStubsResponse(jsonObject: json, statusCode: 200, headers: nil)
        }

        stub { urlRequest in
            guard let pathComponents = urlRequest.url?.pathComponents, pathComponents.count >= 3 else { return false }
            return pathComponents[2] == "setup_intents" && pathComponents.last != "confirm"
        } response: { request in
            var json = MockJson.setupIntent
            // Mock that the PI requires confirmation if it's being fetched for a deferred PI
            if request.httpMethod == "GET" {
                json["status"] = "requires_confirmation"
            }

            return HTTPStubsResponse(jsonObject: json, statusCode: 200, headers: nil)
        }
    }

    func testPassthroughModeCallsSharePaymentDetails() {
        stubConfirmPaymentExpecting(isPaymentIntent: true, paymentMethodId: MockParams.cardPaymentMethod.stripeId)
        stubLinkShareExpecting(consumerSessionClientSecret: "cs_xxx", paymentMethodID: "pd1")
        stubLinkLogout(consumerSessionClientSecret: "cs_xxx")

        let configuration = MockParams.configurationWithCustomer(pk: MockParams.publicKey)
        let exp = expectation(description: "confirm completed")
        let paymentHandler = STPPaymentHandler(apiClient: configuration.apiClient)
        let elementsSession = STPElementsSession.linkPassthroughElementsSession
        PaymentSheet.confirm(
            configuration: configuration,
            customerProvider: CustomerProvider(customer: configuration.customer),
            authenticationContext: self,
            intent: .deferredIntent(intentConfig: MockParams.deferredPaymentIntentConfiguration(clientSecret: MockParams.paymentIntentClientSecret)),
            elementsSession: elementsSession,
            paymentOption: .link(
                option: .withPaymentDetails(
                    brand: .link,
                    account: .init(
                        email: "test@example.com",
                        session: .make(
                            clientSecret: "cs_xxx",
                            emailAddress: "test@example.com",
                            redactedFormattedPhoneNumber: "(***) *** **55",
                            unredactedPhoneNumber: "(555) 555-5555",
                            phoneNumberCountry: "US",
                            verificationSessions: [.init(type: .sms, state: .verified)],
                            supportedPaymentDetailsTypes: [ParsedEnum(.card)],
                            mobileFallbackWebviewParams: nil
                        ),
                        publishableKey: MockParams.publicKey,
                        displayablePaymentDetails: nil,
                        useMobileEndpoints: false,
                        canSyncAttestationState: false
                    ),
                    paymentDetails: .init(
                        stripeID: "pd1",
                        details: .card(card: .init(
                            expiryYear: 2055,
                            expiryMonth: 12,
                            brand: "visa",
                            networks: ["visa"],
                            last4: "1234",
                            funding: .credit,
                            checks: nil
                        )),
                        billingAddress: nil,
                        billingEmailAddress: nil,
                        nickname: nil,
                        isDefault: true
                    ),
                    confirmationExtras: nil,
                    shippingAddress: nil
                )
            ),
            paymentHandler: paymentHandler,
            analyticsHelper: ._testValue(),
            completion: { _, _ in
                exp.fulfill()
            }
        )

        waitForExpectations(timeout: 10)
    }

    func testPassthroughModeSharesDefaultBillingDetailsMissingFromLink() {
        // Given the merchant attaches default billing details, and the Link card only has a billing country
        var configuration = MockParams.configurationWithCustomer(pk: MockParams.publicKey)
        configuration.billingDetailsCollectionConfiguration.address = .never
        configuration.billingDetailsCollectionConfiguration.attachDefaultsToPaymentMethod = true
        configuration.defaultBillingDetails = .init(
            address: .init(city: "South San Francisco", country: "US", line1: "354 Oyster Point Blvd", postalCode: "94080", state: "CA"),
            name: "Jane Doe",
            phone: "+15555555555"
        )
        stubConfirmPaymentExpecting(isPaymentIntent: true, paymentMethodId: MockParams.cardPaymentMethod.stripeId)
        stubLinkLogout(consumerSessionClientSecret: "cs_xxx")
        let share = expectation(description: "share payment method requested")
        stub { urlRequest in
            urlRequest.url?.pathComponents.last == "share"
        } response: { [self] request in
            // Then the share request sends the defaults Link is missing
            let params = bodyParams(from: request, line: #line)
            assertParam(params, named: "billing_name", is: "Jane Doe", line: #line)
            assertParam(params, named: "billing_phone", is: "+15555555555", line: #line)
            assertParam(params, named: "billing_address[line_1]", is: "354 Oyster Point Blvd", line: #line)
            assertParam(params, named: "billing_address[locality]", is: "South San Francisco", line: #line)
            assertParam(params, named: "billing_address[administrative_area]", is: "CA", line: #line)
            assertParam(params, named: "billing_address[postal_code]", is: "94080", line: #line)
            assertParam(params, named: "billing_address[country_code]", is: "US", line: #line)
            defer { share.fulfill() }
            return HTTPStubsResponse(jsonObject: ["payment_method": MockJson.cardPaymentMethod], statusCode: 200, headers: nil)
        }

        // When the customer pays with the Link card in passthrough mode
        let exp = expectation(description: "confirm completed")
        let paymentHandler = STPPaymentHandler(apiClient: configuration.apiClient)
        PaymentSheet.confirm(
            configuration: configuration,
            customerProvider: CustomerProvider(customer: configuration.customer),
            authenticationContext: self,
            intent: .deferredIntent(intentConfig: MockParams.deferredPaymentIntentConfiguration(clientSecret: MockParams.paymentIntentClientSecret)),
            elementsSession: .linkPassthroughElementsSession,
            paymentOption: makeLinkPaymentDetailsOption(billingAddress: BillingAddress(countryCode: "US")),
            paymentHandler: paymentHandler,
            analyticsHelper: ._testValue(),
            completion: { _, _ in
                exp.fulfill()
            }
        )

        waitForExpectations(timeout: 10)
    }

    func testPaymentMethodModeAttachesDefaultBillingDetailsMissingFromLink() {
        // Given the merchant attaches default billing details, and the Link card only has a billing country
        var configuration = MockParams.configurationWithCustomer(pk: MockParams.publicKey)
        configuration.billingDetailsCollectionConfiguration.address = .never
        configuration.billingDetailsCollectionConfiguration.attachDefaultsToPaymentMethod = true
        configuration.defaultBillingDetails = .init(
            address: .init(country: "US", postalCode: "94080"),
            name: "Jane Doe"
        )
        stubLinkLogout(consumerSessionClientSecret: "cs_xxx")
        let confirm = expectation(description: "confirm payment requested")
        stub { urlRequest in
            urlRequest.url?.pathComponents.last == "confirm"
        } response: { [self] request in
            // Then the Link PaymentMethod carries the defaults Link is missing
            let params = bodyParams(from: request, line: #line)
            assertParam(params, named: "payment_method_data[type]", is: "link", line: #line)
            assertParam(params, named: "payment_method_data[billing_details][name]", is: "Jane Doe", line: #line)
            assertParam(params, named: "payment_method_data[billing_details][address][postal_code]", is: "94080", line: #line)
            assertParam(params, named: "payment_method_data[billing_details][address][country]", is: "US", line: #line)
            defer { confirm.fulfill() }
            var json = MockJson.paymentIntent
            json["status"] = "succeeded"
            return HTTPStubsResponse(jsonObject: json, statusCode: 200, headers: nil)
        }

        // When the customer pays with the Link card outside passthrough mode
        var paymentIntentJSON = MockJson.paymentIntent
        paymentIntentJSON["payment_method_types"] = ["card", "link"]
        let paymentIntent = STPPaymentIntent.decodedObject(fromAPIResponse: paymentIntentJSON)!
        let exp = expectation(description: "confirm completed")
        let paymentHandler = STPPaymentHandler(apiClient: configuration.apiClient)
        PaymentSheet.confirm(
            configuration: configuration,
            customerProvider: CustomerProvider(customer: configuration.customer),
            authenticationContext: self,
            intent: .paymentIntent(paymentIntent),
            elementsSession: .linkElementsSession,
            paymentOption: makeLinkPaymentDetailsOption(billingAddress: BillingAddress(countryCode: "US")),
            paymentHandler: paymentHandler,
            analyticsHelper: ._testValue(),
            completion: { _, _ in
                exp.fulfill()
            }
        )

        waitForExpectations(timeout: 10)
    }

    func testLinkInlineSignupInPaymentMethodModePassesCorrectAllowRedisplay() {
        stubLinkSignup()
        stubLinkCreatePaymentDetails()
        stubConfirmPaymentExpecting(isPaymentIntent: true, type: "link", setupFutureUsage: "off_session", allowRedisplay: "always")
        stubLinkLogout(consumerSessionClientSecret: "pscs_abc123")

        let exp = expectation(description: "confirm completed")

        var configuration = MockParams.configuration(pk: MockParams.publicKey)
        configuration.customer = .init(id: "cus_123", customerSessionClientSecret: "cuss_123")

        let paymentHandler = STPPaymentHandler(apiClient: configuration.apiClient)
        let elementsSession = STPElementsSession.linkElementsSessionWithCustomerSession

        var paymentIntentJSON = MockJson.paymentIntent
        paymentIntentJSON["payment_method_types"] = ["card", "link"]

        let paymentIntent = STPPaymentIntent.decodedObject(fromAPIResponse: paymentIntentJSON)!

        let confirmParams = IntentConfirmParams(type: .stripe(.card))
        confirmParams.paymentMethodParams.card = STPPaymentMethodCardParams()
        confirmParams.paymentMethodParams.card?.number = "4242424242424242"
        confirmParams.paymentMethodParams.card?.expMonth = NSNumber(value: 12)
        confirmParams.paymentMethodParams.card?.expYear = 2040
        confirmParams.paymentMethodParams.card?.cvc = "123"

        // User selected to save the payment method
        confirmParams.saveForFutureUseCheckboxState = .selected

        // We're in payment method mode, so the PaymentOption is Link
        let paymentOption: PaymentOption = .link(
            option: .signUp(
                brand: .link,
                account: .init(
                    email: "email@email.com",
                    session: nil,
                    publishableKey: "pk_123",
                    displayablePaymentDetails: nil,
                    useMobileEndpoints: false,
                    canSyncAttestationState: false
                ),
                phoneNumber: PhoneNumber(number: "5555555555", countryCode: "US")!,
                consentAction: .implied_v0_0,
                legalName: nil,
                intentConfirmParams: confirmParams
            )
        )

        PaymentSheet.confirm(
            configuration: configuration,
            customerProvider: CustomerProvider(customer: configuration.customer),
            authenticationContext: self,
            intent: .paymentIntent(paymentIntent),
            elementsSession: elementsSession,
            paymentOption: paymentOption,
            paymentHandler: paymentHandler,
            analyticsHelper: ._testValue(),
            completion: { _, _ in
                exp.fulfill()
            }
        )

        waitForExpectations(timeout: 10)
    }

    func testServerDrivenPaymentMethodConfirmsWithItsTypeAndFollowsRedirect() throws {
        // Given a described PayPal entry, and a confirm that returns a redirect_to_url next action
        let redirectURL = URL(string: "https://hooks.stripe.com/redirect/authenticate/src_123")!
        let confirmRequested = expectation(description: "confirm requested")
        stub { urlRequest in
            urlRequest.url?.pathComponents.last == "confirm"
        } response: { [self] request in
            let params = bodyParams(from: request, line: #line)
            assertParam(params, named: "payment_method_data[type]", is: "paypal", line: #line)
            assertParam(params, named: "return_url", is: "foo://bar", line: #line)
            assertParam(params, named: "mandate_data[customer_acceptance][type]", is: nil, line: #line)
            confirmRequested.fulfill()
            var json = MockJson.paymentIntent
            json["status"] = "requires_action"
            json["next_action"] = [
                "type": "redirect_to_url",
                "redirect_to_url": ["url": redirectURL.absoluteString, "return_url": "foo://bar"],
            ] as [String: Any]
            return HTTPStubsResponse(jsonObject: json, statusCode: 200, headers: nil)
        }
        // ...and the intent has succeeded when it's fetched after the redirect
        stub { urlRequest in
            urlRequest.httpMethod == "GET" && urlRequest.url?.pathComponents.contains("payment_intents") == true
        } response: { _ in
            var json = MockJson.paymentIntent
            json["status"] = "succeeded"
            return HTTPStubsResponse(jsonObject: json, statusCode: 200, headers: nil)
        }
        var configuration = MockParams.configuration(pk: MockParams.publicKey)
        configuration.returnURL = "foo://bar"
        let paymentHandler = STPPaymentHandler(apiClient: configuration.apiClient)
        var redirectedURL: URL?
        paymentHandler._redirectShim = { url, _, _ in
            redirectedURL = url
            // Simulate the customer returning to the app
            DispatchQueue.main.async {
                paymentHandler._handleWillForegroundNotification()
            }
        }
        var paymentIntentJSON = MockJson.paymentIntent
        paymentIntentJSON["payment_method_types"] = ["card", "paypal"]
        let paymentIntent = STPPaymentIntent.decodedObject(fromAPIResponse: paymentIntentJSON)!
        let paymentMethod = try ServerDrivenPaymentMethodFixtures.serverDrivenPaymentMethod(ServerDrivenPaymentMethodFixtures.json(type: "paypal"))

        // When it's confirmed
        let confirmed = expectation(description: "confirm completed")
        var result: PaymentSheetResult?
        PaymentSheet.confirm(
            configuration: configuration,
            customerProvider: CustomerProvider(customer: configuration.customer),
            authenticationContext: self,
            intent: .paymentIntent(paymentIntent),
            elementsSession: ._testValue(paymentMethodTypes: ["card", "paypal"]),
            paymentOption: .new(confirmParams: IntentConfirmParams(type: .serverDriven(paymentMethod))),
            paymentHandler: paymentHandler,
            analyticsHelper: ._testValue(),
            completion: { confirmResult, _ in
                result = confirmResult
                confirmed.fulfill()
            }
        )
        wait(for: [confirmRequested, confirmed], timeout: 10)

        // Then STPPaymentHandler's default handling follows the redirect and completes once the intent succeeds
        XCTAssertEqual(redirectedURL, redirectURL)
        guard case .completed = result else {
            return XCTFail("Expected .completed, got \(String(describing: result))")
        }
    }

}

extension PaymentSheetAPIMockTest: STPAuthenticationContext {
    func authenticationPresentingViewController() -> UIViewController {
        return UIViewController()
    }
}

// MARK: - Helpers

private extension PaymentSheetAPIMockTest {
    func stubConfirmPaymentExpecting(
        isPaymentIntent: Bool,
        paymentMethodId: String,
        setupFutureUsage: String? = nil,
        line: UInt = #line
    ) {
        let exp = expectation(description: "confirm payment requested")

        stub { urlRequest in
            guard let pathComponents = urlRequest.url?.pathComponents else { return false }
            return pathComponents.last == "confirm"
        } response: { [self] request in
            let params = bodyParams(from: request, line: line)

            assertParam(params, named: "payment_method_data[type]", is: nil, line: line)
            assertParam(params, named: "payment_method_data[card][number]", is: nil, line: line)
            assertParam(params, named: "payment_method", is: paymentMethodId, line: line)

            // Payment Method Options
            assertParam(params, named: "payment_method_options[card][setup_future_usage]", is: setupFutureUsage, line: line)

            defer { exp.fulfill() }
            var json = isPaymentIntent ? MockJson.paymentIntent : MockJson.setupIntent
            json["status"] = "succeeded"

            return HTTPStubsResponse(jsonObject: json, statusCode: 200, headers: nil)
        }
    }

    func stubConfirmPaymentExpecting(
        isPaymentIntent: Bool,
        type: String,
        setupFutureUsage: String? = nil,
        allowRedisplay: String? = nil,
        line: UInt = #line
    ) {
        let exp = expectation(description: "confirm payment requested")

        stub { urlRequest in
            guard let pathComponents = urlRequest.url?.pathComponents else { return false }
            return pathComponents.last == "confirm"
        } response: { [self] request in
            let params = bodyParams(from: request, line: line)

            assertParam(params, named: "payment_method_data[type]", is: type, line: line)
            assertParam(params, named: "payment_method_data[allow_redisplay]", is: allowRedisplay, line: line)

            // Payment Method Options
            assertParam(params, named: "payment_method_options[link][setup_future_usage]", is: setupFutureUsage, line: line)

            defer { exp.fulfill() }
            var json = isPaymentIntent ? MockJson.paymentIntent : MockJson.setupIntent
            json["status"] = "succeeded"

            return HTTPStubsResponse(jsonObject: json, statusCode: 200, headers: nil)
        }
    }

    func stubLinkShareExpecting(
        consumerSessionClientSecret: String,
        paymentMethodID: String,
        line: UInt = #line
    ) {
        let exp = expectation(description: "share payment method requested")

        stub { urlRequest in
            guard let pathComponents = urlRequest.url?.pathComponents else { return false }
            return pathComponents.last == "share"
        } response: { [self] request in
            let params = bodyParams(from: request, line: line)

            assertParam(params, named: "credentials[consumer_session_client_secret]", is: consumerSessionClientSecret, line: line)
            assertParam(params, named: "request_surface", is: "ios_payment_element", line: line)
            assertParam(params, named: "expand[0]", is: "payment_method", line: line)
            assertParam(params, named: "id", is: paymentMethodID, line: line)

            defer { exp.fulfill() }
            let json = ["payment_method": MockJson.cardPaymentMethod]

            return HTTPStubsResponse(jsonObject: json, statusCode: 200, headers: nil)
        }
    }

    @discardableResult
    func stubLinkLogout(
        consumerSessionClientSecret: String,
        line: UInt = #line
    ) -> XCTestExpectation {
        let exp = expectation(description: "Link logout")

        stub { urlRequest in
            guard let pathComponents = urlRequest.url?.pathComponents else { return false }
            return pathComponents.last == "log_out"
        } response: { [self] request in
            let params = bodyParams(from: request, line: line)

            assertParam(params, named: "credentials[consumer_session_client_secret]", is: consumerSessionClientSecret, line: line)
            assertParam(params, named: "request_surface", is: "ios_payment_element", line: line)

            defer { exp.fulfill() }

            return HTTPStubsResponse(jsonObject: [], statusCode: 200, headers: nil)
        }
        return exp
    }

    func stubLinkSignup(
        line: UInt = #line
    ) {
        let exp = expectation(description: "Link signup")

        stub { urlRequest in
            guard let pathComponents = urlRequest.url?.pathComponents else { return false }
            return pathComponents.last == "sign_up"
        } response: {_ in
            defer { exp.fulfill() }

            let responseJSON = """
              {
                "publishable_key" : "pk_123",
                "consumer_session": {
                  "client_secret": "pscs_abc123",
                  "email_address": "foo@bar.com",
                  "redacted_formatted_phone_number": "(***) *** **12",
                  "verification_sessions": [
                    {
                      "state" : "STARTED",
                      "type" : "SIGNUP"
                    }
                  ],
                  "support_paymnet_details_types": ["CARD"],
                }
              }
            """

            let response = try! JSONSerialization.jsonObject(
                with: responseJSON.data(using: .utf8)!,
                options: []
            ) as! [AnyHashable: Any]

            return HTTPStubsResponse(jsonObject: response, statusCode: 200, headers: nil)
        }
    }

    func stubLinkCreatePaymentDetails(
        line: UInt = #line
    ) {
        let exp = expectation(description: "Link signup")

        stub { urlRequest in
            guard let pathComponents = urlRequest.url?.pathComponents else { return false }
            return pathComponents.last == "payment_details"
        } response: { _ in
            defer { exp.fulfill() }

            let responseJSON = """
              {
                "redacted_payment_details" : {
                  "card_details" : {
                    "brand_enum" : "visa",
                    "checks" : {
                      "address_postal_code_check" : "STATE_INVALID",
                      "cvc_check" : "STATE_INVALID",
                      "address_line1_check" : "STATE_INVALID"
                    },
                    "country" : "COUNTRY_US",
                    "exp_month" : 12,
                    "funding" : "CREDIT",
                    "preferred_network" : null,
                    "program_details" : {
                      "card_art_network_id" : "",
                      "height" : 0,
                      "program_name" : "",
                      "width" : 0,
                      "background_color" : "",
                      "foreground_color" : "",
                      "card_art_url" : ""
                    },
                    "brand" : "VISA",
                    "last4" : "4242",
                    "networks" : [
                      "VISA"
                    ],
                    "exp_year" : 2030
                  },
                  "is_default" : false,
                  "id" : "csmrpd_test_61QrpvXKaugSBvBsB41C40Oy4de1NQS8",
                  "backup_ids" : [

                  ],
                  "is_us_debit_prepaid_or_bank_payment" : false,
                  "billing_address" : {
                    "line_1" : null,
                    "line_2" : null,
                    "locality" : null,
                    "postal_code" : "55555",
                    "sorting_code" : null,
                    "country_code" : "US",
                    "dependent_locality" : null,
                    "administrative_area" : null,
                    "name" : "Payments SDK CI"
                  },
                  "nickname" : "",
                  "bank_account_details" : null,
                  "type" : "CARD",
                  "billing_email_address" : "mobile-payments-sdk-ci+874e9b29-df47-4a14-be39-be257a89dccb@stripe.com"
                }
              }
            """

            let response = try! JSONSerialization.jsonObject(
                with: responseJSON.data(using: .utf8)!,
                options: []
            ) as! [AnyHashable: Any]

            return HTTPStubsResponse(jsonObject: response, statusCode: 200, headers: nil)
        }
    }

    func makeLinkPaymentDetailsOption(billingAddress: BillingAddress?) -> PaymentOption {
        return .link(
            option: .withPaymentDetails(
                brand: .link,
                account: .init(
                    email: "test@example.com",
                    session: .make(
                        clientSecret: "cs_xxx",
                        emailAddress: "test@example.com",
                        redactedFormattedPhoneNumber: "(***) *** **55",
                        unredactedPhoneNumber: "(555) 555-5555",
                        phoneNumberCountry: "US",
                        verificationSessions: [.init(type: .sms, state: .verified)],
                        supportedPaymentDetailsTypes: [ParsedEnum(.card)],
                        mobileFallbackWebviewParams: nil
                    ),
                    publishableKey: MockParams.publicKey,
                    displayablePaymentDetails: nil,
                    useMobileEndpoints: false,
                    canSyncAttestationState: false
                ),
                paymentDetails: .init(
                    stripeID: "pd1",
                    details: .card(card: .init(
                        expiryYear: 2055,
                        expiryMonth: 12,
                        brand: "visa",
                        networks: ["visa"],
                        last4: "1234",
                        funding: .credit,
                        checks: nil
                    )),
                    billingAddress: billingAddress,
                    billingEmailAddress: nil,
                    nickname: nil,
                    isDefault: true
                ),
                confirmationExtras: nil,
                shippingAddress: nil
            )
        )
    }

    func assertParam(_ params: [String: String], named name: String, is value: String?, line: UInt) {
        XCTAssertEqual(params[name], value, name, line: line)
    }

    func bodyParams(from request: URLRequest, line: UInt) -> [String: String] {
        return RequestBodyTestHelpers.formEncodedBodyParams(from: request, omittingEmptyValues: true, line: line)
    }
}
