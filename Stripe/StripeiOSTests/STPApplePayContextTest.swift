//
//  STPApplePayContextTest.swift
//  StripeiOS Tests
//
//  Created by Yuki Tokuhiro on 2/20/20.
//  Copyright © 2020 Stripe, Inc. All rights reserved.
//

@_spi(InternalOnlyAPI) import StripePayments

@testable@_spi(InternalOnlyAPI) import Stripe
@testable@_spi(InternalOnlyAPI) import StripeApplePay
@testable@_spi(InternalOnlyAPI) import StripeCore
@testable@_spi(InternalOnlyAPI) import StripePaymentSheet
@testable@_spi(InternalOnlyAPI) import StripePaymentsUI

class STPApplePayTestDelegateiOS11: NSObject, STPApplePayContextDelegate {
    var didChangeCouponCodeCalled: Bool = false
    func applePayContext(
        _ context: STPApplePayContext,
        didSelectShippingContact contact: PKContact,
        handler completion: @escaping (PKPaymentRequestShippingContactUpdate) -> Void
    ) {
        completion(PKPaymentRequestShippingContactUpdate())
    }

    func applePayContext(
        _ context: STPApplePayContext,
        didSelect shippingMethod: PKShippingMethod,
        handler completion: @escaping (PKPaymentRequestShippingMethodUpdate) -> Void
    ) {
        completion(PKPaymentRequestShippingMethodUpdate())
    }

    func applePayContext(
        _ context: STPApplePayContext,
        didChangeCouponCode couponCode: String,
        handler completion: @escaping (PKPaymentRequestCouponCodeUpdate) -> Void
    ) {
        didChangeCouponCodeCalled = true
        completion(.init(errors: nil, paymentSummaryItems: [], shippingMethods: []))
    }

    var didSelectPaymentMethodCalled: Bool = false
    func applePayContext(
        _ context: STPApplePayContext,
        didSelectPaymentMethod paymentMethod: PKPaymentMethod,
        handler completion: @escaping (PKPaymentRequestPaymentMethodUpdate) -> Void
    ) {
        didSelectPaymentMethodCalled = true
        completion(PKPaymentRequestPaymentMethodUpdate(paymentSummaryItems: []))
    }

    func applePayContext(
        _ context: STPApplePayContext,
        didCompleteWith status: STPPaymentStatus,
        error: Error?
    ) {
    }

    func applePayContext(
        _ context: STPApplePayContext,
        didCreatePaymentMethod paymentMethod: STPPaymentMethod,
        paymentInformation: PKPayment,
        completion: STPIntentClientSecretCompletionBlock
    ) {
    }
}

private class PresentationTestDelegate: NSObject, ApplePayContextDelegate {
    var didComplete: ((STPApplePayContext.PaymentStatus, Error?) -> Void)?

    func applePayContext(
        _ context: STPApplePayContext,
        didCreatePaymentMethod paymentMethod: StripeAPI.PaymentMethod,
        paymentInformation: PKPayment
    ) async throws -> String {
        XCTFail("No payment method should be created")
        return ""
    }

    func applePayContext(
        _ context: STPApplePayContext,
        didCompleteWith status: STPApplePayContext.PaymentStatus,
        error: Error?
    ) {
        didComplete?(status, error)
    }
}

private class PresentationTestAuthorizationController: PKPaymentAuthorizationController {
    var presentationSucceeds = true

    override func present(completion: (@Sendable (Bool) -> Void)? = nil) {
        // PassKit doesn't document which queue it calls back on
        let presentationSucceeds = presentationSucceeds
        DispatchQueue.global().async {
            completion?(presentationSucceeds)
        }
    }
}

class STPApplePayContextTest: XCTestCase {
    func testInvalidPaymentRequest() {
        // An invalid request (missing payment summary items)...
        let request = StripeAPI.paymentRequest(
            withMerchantIdentifier: "foo",
            country: "US",
            currency: "USD"
        )
        // ...should cause ApplePayContext to be nil
        let applePayContext = STPApplePayContext(paymentRequest: request, delegate: STPApplePayTestDelegateiOS11())
        XCTAssertNil(applePayContext)
    }

    // MARK: - STPApplePayTestDelegateiOS11
    func testiOS11ApplePayDelegateMethodsForwarded() {
        // With a user that only implements iOS 11 delegate methods...
        let delegate = STPApplePayTestDelegateiOS11()
        let request = StripeAPI.paymentRequest(
            withMerchantIdentifier: "foo",
            country: "US",
            currency: "USD"
        )
        request.paymentSummaryItems = [
            PKPaymentSummaryItem(label: "bar", amount: NSDecimalNumber(string: "1.00")),
        ]
        let context = STPApplePayContext(paymentRequest: request, delegate: delegate)!

        // ...the context should respondToSelector appropriately...
        XCTAssertTrue(
            context.responds(
                to: #selector(
                    PKPaymentAuthorizationControllerDelegate.paymentAuthorizationController(
                        _:
                        didSelectShippingContact:
                        handler:
                    ))
            )
        )
        XCTAssertFalse(
            context.responds(
                to: #selector(
                    PKPaymentAuthorizationControllerDelegate.paymentAuthorizationController(
                        _:
                        didSelectShippingContact:
                        completion:
                    ))
            )
        )

        // ...and forward the PassKit delegate method to its delegate
        let vc: PKPaymentAuthorizationController = PKPaymentAuthorizationController()
        // 1) ..didSelectShippingContact.. delegate method
        let contact = PKContact()
        let shippingContactExpectation = expectation(
            description: "didSelectShippingContact forwarded"
        )
        context.paymentAuthorizationController(
            vc,
            didSelectShippingContact: contact,
            handler: { _ in
                shippingContactExpectation.fulfill()
            }
        )

        // 2) ..didSelectShippingMethod.. delegate method
        let method = PKShippingMethod()
        let shippingMethodExpectation = expectation(
            description: "didSelectShippingMethod forwarded"
        )
        context.paymentAuthorizationController(
            vc,
            didSelectShippingMethod: method,
            handler: { _ in
                shippingMethodExpectation.fulfill()
            }
        )

        // 3) ..didChangeCouponCode.. delegate method
        XCTAssertFalse(delegate.didChangeCouponCodeCalled)
        let couponCodeExpectation = expectation(description: "didChangeCouponCode forwarded")
        context.paymentAuthorizationController(vc, didChangeCouponCode: "coupon_123") { _ in
            couponCodeExpectation.fulfill()
        }
        wait(for: [couponCodeExpectation], timeout: 1)
        XCTAssertTrue(delegate.didChangeCouponCodeCalled)

        // 4) ..didSelectPaymentMethod.. delegate method
        XCTAssertTrue(
            context.responds(
                to: #selector(
                    PKPaymentAuthorizationControllerDelegate.paymentAuthorizationController(
                        _:
                        didSelectPaymentMethod:
                        handler:
                    ))
            )
        )
        XCTAssertFalse(delegate.didSelectPaymentMethodCalled)
        let paymentMethodExpectation = expectation(description: "didSelectPaymentMethod forwarded")
        context.paymentAuthorizationController(vc, didSelectPaymentMethod: PKPaymentMethod()) { _ in
            paymentMethodExpectation.fulfill()
        }
        wait(for: [paymentMethodExpectation], timeout: 1)
        XCTAssertTrue(delegate.didSelectPaymentMethodCalled)

        waitForExpectations(timeout: 2, handler: nil)
    }

    func testConvertsShippingDetails() {
        let delegate = STPApplePayTestDelegateiOS11()
        let request = StripeAPI.paymentRequest(
            withMerchantIdentifier: "foo",
            country: "US",
            currency: "USD"
        )
        request.paymentSummaryItems = [
            PKPaymentSummaryItem(label: "bar", amount: NSDecimalNumber(string: "1.00")),
        ]
        let context = STPApplePayContext(paymentRequest: request, delegate: delegate)

        let payment = STPFixtures.simulatorApplePayPayment()
        let shipping = PKContact()
        shipping.name = PersonNameComponentsFormatter().personNameComponents(from: "Jane Doe")
        shipping.phoneNumber = CNPhoneNumber(stringValue: "555-555-5555")
        let address = CNMutablePostalAddress()
        address.street = "510 Townsend St"
        address.city = "San Francisco"
        address.state = "CA"
        address.isoCountryCode = "US"
        address.postalCode = "94105"
        shipping.postalAddress = address
        payment.perform(#selector(setter: PKPaymentRequest.shippingContact), with: shipping)

        let shippingParams = context!._shippingDetails(from: payment)
        XCTAssertNotNil(shippingParams)
        XCTAssertEqual(shippingParams?.name, "Jane Doe")
        XCTAssertNil(shippingParams?.carrier)
        XCTAssertEqual(shippingParams?.phone, "555-555-5555")
        XCTAssertNil(shippingParams?.trackingNumber)

        XCTAssertEqual(shippingParams?.address.line1, "510 Townsend St")
        XCTAssertNil(shippingParams?.address.line2)
        XCTAssertEqual(shippingParams?.address.city, "San Francisco")
        XCTAssertEqual(shippingParams?.address.state, "CA")
        XCTAssertEqual(shippingParams?.address.country, "US")
        XCTAssertEqual(shippingParams?.address.postalCode, "94105")
    }

    // Tests stp_tokenParameters in StripeApplePay, not StripePayments
    func testStpTokenParameters() {
        let applePay = STPFixtures.applePayPayment()
        let applePayDict = applePay.stp_tokenParameters(apiClient: .shared)
        XCTAssertNotNil(applePayDict["pk_token"])
        XCTAssertEqual((applePayDict["card"] as! NSDictionary)["name"] as! String, "Test Testerson")
        XCTAssertEqual(applePayDict["pk_token_instrument_name"] as! String, "Master Charge")
    }

    // MARK: - Presentation

    func testFailedPresentationCompletesWithErrorAndReleasesContext() {
        // Given a context whose Apple Pay sheet can't be presented
        let delegate = PresentationTestDelegate()
        let analyticsClient = STPAnalyticsClient()
        weak var weakContext: STPApplePayContext?
        let presentCompletionCalled = expectation(description: "Present completion is called")
        let delegateCalled = expectation(description: "Delegate is told that the payment failed")
        delegate.didComplete = { status, error in
            XCTAssertTrue(Thread.isMainThread)
            XCTAssertEqual(status, .error)
            guard case .presentationFailed = error as? STPApplePayContext.Error else {
                XCTFail("Expected a presentation error, got \(String(describing: error))")
                return
            }
            delegateCalled.fulfill()
        }

        // When presenting it
        autoreleasepool {
            let context = makePresentationTestContext(delegate: delegate, presentationSucceeds: false)
            context.analyticsClient = analyticsClient
            weakContext = context
            context.presentApplePay(from: nil) {
                XCTAssertTrue(Thread.isMainThread)
                presentCompletionCalled.fulfill()
            }
        }

        // Then the present completion is called, followed by exactly one delegate callback
        wait(for: [presentCompletionCalled, delegateCalled], timeout: 2, enforceOrder: true)

        // ...and the context no longer retains itself
        XCTAssertNil(weakContext)

        // ...and the failure is logged
        XCTAssertEqual(analyticsClient._testLogHistory.last?["event"] as? String, "stripeios.applepaycontext.confirm.finished")
        XCTAssertEqual(analyticsClient._testLogHistory.last?["status"] as? String, "error")
    }

    func testSuccessfulPresentationDoesNotComplete() {
        // Given a context whose Apple Pay sheet can be presented
        let delegate = PresentationTestDelegate()
        delegate.didComplete = { status, _ in
            XCTFail("Delegate should not be called while the sheet is presented, got \(status)")
        }
        let context = makePresentationTestContext(delegate: delegate, presentationSucceeds: true)
        let presentCompletionCalled = expectation(description: "Present completion is called")

        // When presenting it
        context.presentApplePay(from: nil) {
            presentCompletionCalled.fulfill()
        }

        // Then only the present completion is called, and the context stays usable
        wait(for: [presentCompletionCalled], timeout: 2)
        XCTAssertFalse(context.didFinish)
        context._end()
    }

    private func makePresentationTestContext(
        delegate: ApplePayContextDelegate,
        presentationSucceeds: Bool
    ) -> STPApplePayContext {
        let request = StripeAPI.paymentRequest(
            withMerchantIdentifier: "foo",
            country: "US",
            currency: "USD"
        )
        request.paymentSummaryItems = [
            PKPaymentSummaryItem(label: "bar", amount: NSDecimalNumber(string: "1.00")),
        ]
        let context = STPApplePayContext(paymentRequest: request, delegate: delegate)!
        let controller = PresentationTestAuthorizationController()
        controller.presentationSucceeds = presentationSucceeds
        context.authorizationController = controller
        return context
    }
}
