//
//  PayWithLinkViewControllerTests.swift
//  StripePaymentSheetTests
//
//  Created by David Estes on 1/6/25.
//

import Foundation
import OHHTTPStubs
import OHHTTPStubsSwift
@testable @_spi(InternalOnlyAPI) import StripeCore
@testable @_spi(InternalOnlyAPI) import StripeCoreTestUtils
@testable @_spi(InternalOnlyAPI) import StripePayments
@testable @_spi(InternalOnlyAPI) @_spi(CheckoutSessionPreview) import StripePaymentSheet
@_spi(InternalOnlyAPI) import StripeUICore
import XCTest
#if !os(visionOS)
class PayWithLinkViewControllerTests: XCTestCase {

    var paymentSheet: PayWithNativeLinkController!

    @MainActor
    func testSignupUsesCheckoutAnalyticsFromItsParentFlow() throws {
        // Given a native Link flow with Checkout context and an injected analytics client
        let analyticsClient = STPTestingAnalyticsClient()
        let session = CheckoutTestHelpers.makeSession().makePublicSession()
        let configuration = PaymentSheet.Configuration()
        let context = PayWithLinkViewController.Context(
            intent: .checkout(session),
            elementsSession: session.elementsSession,
            configuration: configuration,
            customerProvider: CustomerProvider(checkoutSession: session),
            linkBrand: .link,
            shouldOfferApplePay: false,
            shouldFinishOnClose: false,
            canContinueWithoutLink: false,
            initiallySelectedPaymentDetailsID: nil,
            callToAction: nil,
            supportedPaymentMethodTypes: [.card],
            analyticsHelper: PaymentSheetAnalyticsHelper(
                integrationShape: .complete,
                configuration: configuration,
                checkoutSessionID: session.id,
                analyticsClient: analyticsClient
            )
        )
        let parent = PayWithLinkViewController.SignUpViewController(linkAccount: nil, context: context)
        let signup = try XCTUnwrap(parent.children.compactMap { $0 as? LinkSignUpViewController }.first)

        // When signup appears
        signup.viewDidAppear(false)

        // Then the existing signup event reaches that client with the Checkout session ID
        let event = try XCTUnwrap(analyticsClient._testLogHistory.first { $0["event"] as? String == "link.signup.flow_presented" })
        XCTAssertEqual(event["checkout_session_id"] as? String, session.id)
    }

    @MainActor
    func testAddingBankSendsTheRightIntentTokenForEachIntentType() async throws {
        guard #available(iOS 26.0, *) else {
            throw XCTSkip("This test's URLComponents request-body parsing requires iOS 26 or later.")
        }
        let previousAccount = LinkAccountContext.shared.account
        defer { LinkAccountContext.shared.account = previousAccount }
        let checkoutSession = CheckoutTestHelpers.makeSession().makePublicSession()
        let cases: [(intent: Intent, elementsSession: STPElementsSession, expectedIntentToken: String)] = [
            // A Checkout Session sends its elements session ID, since the backend rejects its cs_ ID without a merchant token
            (.checkout(checkoutSession), checkoutSession.elementsSession, "es_test"),
            // A PaymentIntent sends its own ID
            (Intent._testPaymentIntent(paymentMethodTypes: [.card]), ._testValue(), "123"),
            // A deferred intent sends the elements session ID
            (Intent._testDeferredIntent(paymentMethodTypes: [.card]), ._testValue(), "test_123"),
        ]

        for (intent, elementsSession, expectedIntentToken) in cases {
            // Given a Link wallet coordinator for the intent, with a stubbed link account session request
            var sentIntentToken: String?
            let stubDescriptor = stub { request in
                request.url?.absoluteString.contains("consumers/link_account_sessions") ?? false
            } response: { request in
                let body = String(data: request.httpBodyOrBodyStream ?? Data(), encoding: .utf8) ?? ""
                sentIntentToken = URLComponents(string: "?" + body)?.queryItems?.first { $0.name == "intent_token" }?.value
                // Reject the request so the flow ends before Financial Connections opens
                return HTTPStubsResponse(
                    jsonObject: ["error": ["type": "invalid_request_error", "message": "Rejected by the test"]],
                    statusCode: 400,
                    headers: nil
                )
            }
            defer { HTTPStubs.removeStub(stubDescriptor) }
            let apiClient = STPAPIClient(publishableKey: "pk_test_abc123")
            apiClient.stripeAttest = StripeAttest(
                appAttestService: MockAppAttestService(),
                appAttestBackend: MockAttestBackend(),
                apiClient: apiClient
            )
            var configuration = PaymentSheet.Configuration._testValue_MostPermissive()
            configuration.apiClient = apiClient
            let coordinator = PayWithLinkViewController(
                intent: intent,
                linkAccount: nil,
                elementsSession: elementsSession,
                configuration: configuration,
                customerProvider: CustomerProvider(customer: configuration.customer),
                analyticsHelper: ._testValue()
            )
            // ...and a logged-in Link account. The coordinator reads it from the shared context, so setting it
            // after init skips the verification screen and the requests it would make.
            LinkAccountContext.shared.account = LinkStubs.account()

            // When the customer starts adding a bank
            let finished = expectation(description: "Add bank flow finished")
            coordinator.startFinancialConnections { _ in finished.fulfill() }
            await fulfillment(of: [finished], timeout: 3)

            // Then the link account session request sends the expected intent token
            XCTAssertEqual(sentIntentToken, expectedIntentToken)
        }
    }

    @MainActor
    func testPaymentMethodSelectionTreatsWebFallbackEndingsAsClosingLink() throws {
        // Given each way the web fallback can end a payment method selection
        let error = NSError(domain: "test", code: 1)
        let failed = PayWithNativeLinkController.paymentMethodSelectionValues(
            for: .full(result: .failed(error: error), deferredIntentConfirmationType: nil, didFinish: true)
        )
        let canceled = PayWithNativeLinkController.paymentMethodSelectionValues(
            for: .full(result: .canceled, deferredIntentConfirmationType: nil, didFinish: false)
        )
        let completed = PayWithNativeLinkController.paymentMethodSelectionValues(
            for: .full(result: .completed, deferredIntentConfirmationType: nil, didFinish: true)
        )
        let selected = PayWithNativeLinkController.paymentMethodSelectionValues(
            for: .paymentMethodSelection(confirmOption: .wallet(brand: .link), shouldReturnToPaymentSheet: false)
        )

        // Then failures report the error, other endings behave like closing Link, and selections pass through
        XCTAssertEqual(try XCTUnwrap(failed.error) as NSError, error)
        XCTAssertNil(failed.confirmOption)
        XCTAssertNil(canceled.confirmOption)
        XCTAssertNil(canceled.error)
        XCTAssertFalse(canceled.shouldReturnToPaymentSheet)
        XCTAssertNil(completed.confirmOption)
        XCTAssertNil(completed.error)
        XCTAssertNotNil(selected.confirmOption)
    }

    @MainActor
    func testPaymentMethodSelectionReleasesControllerAfterSelecting() async throws {
        // Given a payment method selection presented from a window
        let sceneConnected = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            UIApplication.shared.connectedScenes.contains { $0 is UIWindowScene }
        }, object: nil)
        await fulfillment(of: [sceneConnected], timeout: 5)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let presenter = UIViewController()
        let window = UIWindow(windowScene: scene)
        window.frame = scene.coordinateSpace.bounds
        window.rootViewController = presenter
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let configuration = PaymentSheet.Configuration()
        var controller: PayWithNativeLinkController? = PayWithNativeLinkController(
            mode: .paymentMethodSelection,
            intent: ._testValue(),
            elementsSession: ._testValue(intent: ._testValue()),
            configuration: configuration,
            customerProvider: CustomerProvider(customer: configuration.customer),
            paymentHandler: STPPaymentHandler(apiClient: configuration.apiClient),
            analyticsHelper: ._testValue()
        )
        weak var weakController = controller
        let selected = expectation(description: "selection reported")
        controller?.presentForPaymentMethodSelection(from: presenter, initiallySelectedPaymentDetailsID: nil) { confirmOption, _, _ in
            XCTAssertNotNil(confirmOption)
            selected.fulfill()
        }
        let presented = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in presenter.presentedViewController != nil }, object: nil)
        await fulfillment(of: [presented], timeout: 3)

        // When the wallet reports a selection
        let wallet = PayWithLinkViewController(intent: ._testValue(), linkAccount: nil, elementsSession: ._testValue(intent: ._testValue()), configuration: configuration, customerProvider: CustomerProvider(customer: configuration.customer), analyticsHelper: ._testValue())
        controller?.payWithLinkViewControllerDidFinish(wallet, confirmOption: .wallet(brand: .link))
        await fulfillment(of: [selected], timeout: 3)

        // Then the controller no longer keeps itself alive
        controller = nil
        XCTAssertNil(weakController)
    }

    @MainActor
    func testNativeWalletResizesWhenPaymentPickerExpandsAndCollapses() async throws {
        // Given a presented wallet with two saved cards and a collapsed payment picker
        let (window, wallet, sheet, picker) = try await presentNativeWallet()
        defer {
            window.rootViewController?.dismiss(animated: false)
            window.isHidden = true
        }
        let collapsedHeight = sheet.view.bounds.height
        let collapsedContentHeight = NativeSheetLayoutTestHelper.fittedHeight(of: wallet.view, in: sheet)

        for animated in [true, false] {
            // When the payment row expands, including without an animation
            picker.setExpanded(true, animated: animated)
            try await NativeSheetLayoutTestHelper.waitForContentToFit(in: sheet, content: wallet.view, minimumContentHeight: collapsedContentHeight + 1)

            // Then the sheet grows by the measured height of the saved cards and Add button
            let pickerHeight = NativeSheetLayoutTestHelper.fittedHeight(of: wallet.view, in: sheet) - collapsedContentHeight
            XCTAssertEqual(sheet.view.bounds.height - collapsedHeight, pickerHeight, accuracy: 1)

            // When the row collapses, the sheet returns to its original height
            picker.setExpanded(false, animated: animated)
            try await NativeSheetLayoutTestHelper.waitForContentToFit(in: sheet, content: wallet.view, expectedContentHeight: collapsedContentHeight)
            XCTAssertEqual(sheet.view.bounds.height, collapsedHeight, accuracy: 1)
        }
    }

    @MainActor
    func testNativeWalletResizesWhenErrorTextChanges() async throws {
        // Given a presented wallet with no error
        let (window, wallet, sheet, _) = try await presentNativeWallet()
        defer {
            window.rootViewController?.dismiss(animated: false)
            window.isHidden = true
        }
        let originalHeight = sheet.view.bounds.height
        let originalContentHeight = NativeSheetLayoutTestHelper.fittedHeight(of: wallet.view, in: sheet)

        // When an error appears
        wallet.updateErrorLabel(for: NSError(domain: "test", code: 0, userInfo: [NSLocalizedDescriptionKey: "Try again."]))
        try await NativeSheetLayoutTestHelper.waitForContentToFit(in: sheet, content: wallet.view, minimumContentHeight: originalContentHeight + 1)
        let shortErrorHeight = sheet.view.bounds.height
        let shortErrorContentHeight = NativeSheetLayoutTestHelper.fittedHeight(of: wallet.view, in: sheet)
        XCTAssertEqual(shortErrorHeight - originalHeight, shortErrorContentHeight - originalContentHeight, accuracy: 1)

        // Then replacing a visible error with wrapping text also grows the sheet
        let longMessage = String(repeating: "Please check your payment details and try again. ", count: 8)
        wallet.updateErrorLabel(for: NSError(domain: "test", code: 0, userInfo: [NSLocalizedDescriptionKey: longMessage]))
        try await NativeSheetLayoutTestHelper.waitForContentToFit(in: sheet, content: wallet.view, minimumContentHeight: shortErrorContentHeight + 1)
        let longErrorContentHeight = NativeSheetLayoutTestHelper.fittedHeight(of: wallet.view, in: sheet)
        XCTAssertEqual(sheet.view.bounds.height - shortErrorHeight, longErrorContentHeight - shortErrorContentHeight, accuracy: 1)

        // ...and clearing the error restores the original height
        wallet.updateErrorLabel(for: nil)
        try await NativeSheetLayoutTestHelper.waitForContentToFit(in: sheet, content: wallet.view, expectedContentHeight: originalContentHeight)
        XCTAssertEqual(sheet.view.bounds.height, originalHeight, accuracy: 1)
    }

    @MainActor
    func testOpeningTheNativeWalletToChangeThePaymentMethodDoesNotBreakConstraints() async throws {
        // Fail on any constraint UIKit breaks, using the callback behind the example app's broken-constraint alerts
        let selector = NSSelectorFromString("engine:willBreakConstraint:dueToMutuallyExclusiveConstraints:")
        let method = try XCTUnwrap(class_getInstanceMethod(UIView.self, selector))
        let originalImplementation = method_getImplementation(method)
        typealias ConstraintCallback = @convention(c) (UIView, Selector, AnyObject, NSLayoutConstraint, NSArray) -> Void
        let originalCallback = unsafeBitCast(originalImplementation, to: ConstraintCallback.self)
        let callback: @convention(block) (UIView, AnyObject, NSLayoutConstraint, NSArray) -> Void = { view, engine, constraint, conflicts in
            XCTFail("Broken constraint: \(constraint)\nConflicting constraints: \(conflicts)")
            originalCallback(view, selector, engine, constraint, conflicts)
        }
        let implementation = imp_implementationWithBlock(callback)
        method_setImplementation(method, implementation)
        defer {
            method_setImplementation(method, originalImplementation)
            imp_removeBlock(implementation)
        }

        // Given a customer with more saved cards than fit on screen
        let cards = (0..<12).map { _ in LinkStubs.paymentMethods()[LinkStubs.PaymentMethodIndices.card] }

        // When the wallet opens to change the selected one, which expands the list as it loads
        let (window, _, sheet, _) = try await presentNativeWallet(
            paymentMethods: cards,
            initiallySelectedPaymentDetailsID: cards[0].stripeID,
            waitsForContentToFit: false
        )
        // The list is taller than the sheet can be, so it scrolls instead of fitting
        sheet.view.layoutIfNeeded()
        defer {
            window.rootViewController?.dismiss(animated: false)
            window.isHidden = true
        }

        // Then no constraint breaks (checked by the callback above)
    }

    @MainActor
    private func presentNativeWallet(
        paymentMethods: [ConsumerPaymentDetails] = Array(LinkStubs.paymentMethods().prefix(2)),
        initiallySelectedPaymentDetailsID: String? = nil,
        waitsForContentToFit: Bool = true
    ) async throws -> (
        UIWindow, PayWithLinkViewController.WalletViewController,
        NativeSheetContainerViewController, LinkPaymentMethodPicker
    ) {
        guard #available(iOS 16.0, *) else { throw XCTSkip("Content-sized detents require iOS 16.") }
        let (intent, elementsSession) = try PayWithLinkTestHelpers.makePaymentIntentAndElementsSession()
        let wallet = PayWithLinkViewController.WalletViewController(
            linkAccount: LinkStubs.account(),
            context: .init(
                intent: intent,
                elementsSession: elementsSession,
                configuration: PaymentSheet.Configuration(),
                customerProvider: CustomerProvider(customer: nil),
                linkBrand: .link,
                shouldOfferApplePay: false,
                shouldFinishOnClose: false,
                canContinueWithoutLink: false,
                initiallySelectedPaymentDetailsID: initiallySelectedPaymentDetailsID,
                callToAction: nil,
                supportedPaymentMethodTypes: [.card],
                analyticsHelper: ._testValue()
            ),
            paymentMethods: paymentMethods
        )
        let sheet = LinkNativeSheetContainerViewController(
            contentViewController: wallet,
            appearance: LinkUI.appearance,
            didCancelNative3DS2: {}
        )
        // A cold test-host launch may still be connecting its window scene.
        let sceneConnected = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            UIApplication.shared.connectedScenes.contains { $0 is UIWindowScene }
        }, object: nil)
        await fulfillment(of: [sceneConnected], timeout: 5)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let presenter = UIViewController()
        let window = UIWindow(windowScene: scene)
        window.frame = scene.coordinateSpace.bounds
        window.rootViewController = presenter
        window.makeKeyAndVisible()
        let presented = expectation(description: "Native Link wallet presented")
        presenter.presentAsSheet(sheet) { presented.fulfill() }
        await fulfillment(of: [presented], timeout: 3)
        if waitsForContentToFit {
            try await NativeSheetLayoutTestHelper.waitForContentToFit(in: sheet, content: wallet.view)
        }

        // Find the actual wallet picker without adding a production accessor for the test.
        var pending = [wallet.view!]
        var picker: LinkPaymentMethodPicker?
        while let view = pending.popLast() {
            if let paymentPicker = view as? LinkPaymentMethodPicker {
                picker = paymentPicker
                break
            }
            pending.append(contentsOf: view.subviews)
        }
        let paymentPicker = try XCTUnwrap(picker)
        XCTAssertTrue(paymentPicker.collapsable)
        return (window, wallet, sheet, paymentPicker)
    }

    @MainActor
    func testWalletPushesConfigureLinkNavigationInBothContainers() async throws {
        guard UIDevice.current.userInterfaceIdiom == .phone, !SheetImplementationResolver.isRequiredForDevice else {
            throw XCTSkip("Both container implementations require a non-Duo phone.")
        }
        await AddressSpecProvider.shared.loadAddressSpecs()
        let previousAccount = LinkAccountContext.shared.account
        defer { LinkAccountContext.shared.account = previousAccount }

        for usesNativeSheet in [false, true] {
            for entryPoint in ["addCard", "editCard", "billingDetails"] {
                // Given a Link wallet in each sheet implementation
                let intent = Intent._testPaymentIntent(paymentMethodTypes: [.card])
                let elementsSession = STPElementsSession._testValue(
                    flags: ["elements_mobile_ios_native_sheet_enabled": usesNativeSheet]
                )
                let apiClient = STPAPIClient(publishableKey: "pk_test_abc123")
                apiClient.stripeAttest = StripeAttest(
                    appAttestService: MockAppAttestService(),
                    appAttestBackend: MockAttestBackend(),
                    apiClient: apiClient
                )
                var configuration = PaymentSheet.Configuration._testValue_MostPermissive()
                configuration.apiClient = apiClient
                if entryPoint == "billingDetails" {
                    configuration.billingDetailsCollectionConfiguration.address = .full
                }
                let coordinator = PayWithLinkViewController(
                    intent: intent,
                    linkAccount: nil,
                    elementsSession: elementsSession,
                    configuration: configuration,
                    customerProvider: CustomerProvider(customer: configuration.customer),
                    nativeSheetPresentation: SheetImplementationResolver(elementsSession: elementsSession),
                    analyticsHelper: ._testValue(),
                    supportedPaymentMethodTypes: [.card]
                )
                let sheet = coordinator.sheetContainer
                XCTAssertEqual(sheet is NativeSheetContainerViewController, usesNativeSheet)
                let initialContent = try XCTUnwrap(sheet.contentStack.first as? PayWithLinkViewController.BaseViewController)
                let paymentMethod = LinkStubs.paymentMethods()[LinkStubs.PaymentMethodIndices.card]
                let wallet = PayWithLinkViewController.WalletViewController(
                    linkAccount: LinkStubs.account(),
                    context: initialContent.context,
                    paymentMethods: [paymentMethod]
                )
                coordinator.setViewControllers([wallet])
                let walletVisible = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                    wallet.parent === sheet && wallet.view.alpha == 1
                }, object: nil)
                await fulfillment(of: [walletVisible], timeout: 3)

                // When the wallet opens Add Card, Edit Card, or missing billing details through its real entry point
                switch entryPoint {
                case "addCard":
                    wallet.paymentDetailsPickerDidTapOnAddPayment(LinkPaymentMethodPicker(), sourceRect: .zero)
                case "editCard":
                    let editAction = try XCTUnwrap(wallet.paymentMethodPicker(LinkPaymentMethodPicker(), menuActionsForItemAt: 0).first {
                        $0.title == String.Localized.update_card
                    })
                    editAction.action()
                default:
                    wallet.confirm()
                    let billingDetailsPushed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                        sheet.contentStack.first !== wallet
                    }, object: nil)
                    await fulfillment(of: [billingDetailsPushed], timeout: 3)
                }

                // Then the pushed screen has Link actions and an enabled Back button before it is displayed
                let pushedContent = try XCTUnwrap(sheet.contentStack.first as? PayWithLinkViewController.BaseViewController)
                XCTAssertFalse(pushedContent === wallet, entryPoint)
                XCTAssertIdentical(pushedContent.coordinator, coordinator, entryPoint)
                XCTAssertIdentical(pushedContent.navigationBar.delegate, coordinator, entryPoint)
                let backButton = try XCTUnwrap(pushedContent.navigationBar.leadingElement.subviews.first {
                    $0.accessibilityIdentifier == "UIButton.Back"
                } as? UIButton)
                XCTAssertFalse(backButton.isHidden, entryPoint)
                XCTAssertTrue(backButton.isEnabled, entryPoint)
                let pushedVisible = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                    pushedContent.parent === sheet && pushedContent.view.alpha == 1
                }, object: nil)
                await fulfillment(of: [pushedVisible], timeout: 3)

                // When Back is tapped, its delegate restores the wallet and detaches the pushed controller
                backButton.sendActions(for: .touchUpInside)
                XCTAssertIdentical(sheet.contentStack.first, wallet, entryPoint)
                let popped = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                    pushedContent.parent == nil && wallet.view.alpha == 1
                }, object: nil)
                await fulfillment(of: [popped], timeout: 3)
            }
        }
    }

    @MainActor
    func testAuthenticationAcceptsInputWhileWalletConfirmsInBothContainers() async throws {
        guard UIDevice.current.userInterfaceIdiom == .phone, !SheetImplementationResolver.isRequiredForDevice else {
            throw XCTSkip("Both container implementations require a non-Duo phone.")
        }
        let previousAccount = LinkAccountContext.shared.account
        defer { LinkAccountContext.shared.account = previousAccount }

        // A view only receives touches when it and every ancestor allow interaction.
        func acceptsInput(_ view: UIView) -> Bool {
            sequence(first: view, next: { $0.superview }).allSatisfy { $0.isUserInteractionEnabled }
        }

        for usesNativeSheet in [false, true] {
            // Given a Link wallet in each sheet implementation
            let intent = Intent._testPaymentIntent(paymentMethodTypes: [.card])
            let elementsSession = STPElementsSession._testValue(
                flags: ["elements_mobile_ios_native_sheet_enabled": usesNativeSheet]
            )
            let apiClient = STPAPIClient(publishableKey: "pk_test_abc123")
            apiClient.stripeAttest = StripeAttest(
                appAttestService: MockAppAttestService(),
                appAttestBackend: MockAttestBackend(),
                apiClient: apiClient
            )
            var configuration = PaymentSheet.Configuration._testValue_MostPermissive()
            configuration.apiClient = apiClient
            let coordinator = PayWithLinkViewController(
                intent: intent,
                linkAccount: nil,
                elementsSession: elementsSession,
                configuration: configuration,
                customerProvider: CustomerProvider(customer: configuration.customer),
                nativeSheetPresentation: SheetImplementationResolver(elementsSession: elementsSession),
                analyticsHelper: ._testValue(),
                supportedPaymentMethodTypes: [.card]
            )
            let delegate = ConfirmationCapturingLinkDelegate()
            coordinator.payWithLinkDelegate = delegate
            let sheet = coordinator.sheetContainer
            XCTAssertEqual(sheet is NativeSheetContainerViewController, usesNativeSheet)
            let initialContent = try XCTUnwrap(sheet.contentStack.first as? PayWithLinkViewController.BaseViewController)
            let paymentMethod = LinkStubs.paymentMethods()[LinkStubs.PaymentMethodIndices.card]
            let wallet = PayWithLinkViewController.WalletViewController(
                linkAccount: LinkStubs.account(),
                context: initialContent.context,
                paymentMethods: [paymentMethod]
            )
            coordinator.setViewControllers([wallet])
            let walletVisible = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                wallet.parent === sheet && wallet.view.alpha == 1
            }, object: nil)
            await fulfillment(of: [walletVisible], timeout: 3)

            // When the wallet starts confirming and the payment handler presents a 3DS challenge in the sheet
            wallet.confirm(for: intent, with: paymentMethod, confirmationExtras: nil)
            let confirmCompletion = try XCTUnwrap(delegate.confirmCompletion)
            let challenge = UIViewController()
            sheet.present(challenge, completion: {})
            let threeDS = try XCTUnwrap(sheet.contentStack.first as? BottomSheet3DS2ViewController)
            let challengeVisible = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                threeDS.parent === sheet && threeDS.view.alpha == 1
            }, object: nil)
            await fulfillment(of: [challengeVisible], timeout: 3)

            // Then the challenge accepts input
            XCTAssertTrue(acceptsInput(challenge.view), "usesNativeSheet: \(usesNativeSheet)")

            // When the challenge is dismissed before the confirmation result arrives
            sheet.dismiss(challenge, completion: nil)
            let walletRestored = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                threeDS.parent == nil && wallet.parent === sheet && wallet.view.alpha == 1
            }, object: nil)
            await fulfillment(of: [walletRestored], timeout: 3)

            // Then the wallet stays locked while confirmation finishes
            XCTAssertFalse(acceptsInput(wallet.view), "usesNativeSheet: \(usesNativeSheet)")
            XCTAssertFalse(acceptsInput(wallet.navigationBar), "usesNativeSheet: \(usesNativeSheet)")

            // When confirmation is canceled
            confirmCompletion(.canceled, nil)

            // Then the wallet accepts input again
            XCTAssertTrue(acceptsInput(wallet.view), "usesNativeSheet: \(usesNativeSheet)")
            XCTAssertTrue(acceptsInput(wallet.navigationBar), "usesNativeSheet: \(usesNativeSheet)")
        }
    }

    @MainActor
    func testAuthenticationReturnsVerifiedAccountWithoutPresenting() {
        let previousAccount = LinkAccountContext.shared.account
        defer { LinkAccountContext.shared.account = previousAccount }
        let account = verifiedAccount()
        LinkAccountContext.shared.account = account
        let host = TestViewController(onPresentChild: { _ in XCTFail("Verified authentication must not present a sheet") })
        let controller = PayWithNativeLinkController(
            mode: .authentication,
            intent: ._testValue(),
            elementsSession: ._testValue(intent: ._testValue()),
            configuration: PaymentSheet.Configuration._testValue_MostPermissive(),
            customerProvider: CustomerProvider(customer: nil),
            paymentHandler: STPPaymentHandler.shared(),
            analyticsHelper: ._testValue()
        )
        var completionCount = 0

        controller.presentForAuthentication(
            from: host,
            content: .init(title: "Continue with Link", subtitle: "Sign in", consentAction: .clicked_button_mobile_v1),
            requestSurface: .cryptoOnramp
        ) { result in
            completionCount += 1
            guard case .success(let authenticated) = result else { return XCTFail("Expected authenticated account") }
            XCTAssertTrue(authenticated === account)
        }

        XCTAssertEqual(completionCount, 1)
    }

    @MainActor
    func testAuthenticationFailsWithMissingAppAttestationInsteadOfFallingBackToTheWeb() async {
        let previousAccount = LinkAccountContext.shared.account
        defer { LinkAccountContext.shared.account = previousAccount }
        LinkAccountContext.shared.account = nil
        let configuration = await authenticationConfiguration()
        let controller = PayWithLinkViewController(
            intent: ._testValue(),
            linkAccount: nil,
            elementsSession: ._testValue(intent: ._testValue()),
            configuration: configuration,
            customerProvider: CustomerProvider(customer: nil),
            analyticsHelper: ._testValue(),
            authenticationContent: .init(title: "Continue with Link", subtitle: "Sign in", consentAction: .clicked_button_mobile_v1)
        )
        let delegate = AuthenticationDelegate()
        controller.payWithLinkDelegate = delegate

        controller.bailToWebFlow()

        XCTAssertEqual(delegate.results.count, 1)
        guard case .failed(let error)? = delegate.results.first else { return XCTFail("Expected authentication failure") }
        XCTAssertEqual(error as? LinkController.IntegrationError, .missingAppAttestation)
    }

    @MainActor
    func testAuthenticationReportsTheMissingAppAttestationOnce() async {
        let previousAccount = LinkAccountContext.shared.account
        defer { LinkAccountContext.shared.account = previousAccount }
        LinkAccountContext.shared.account = nil
        let configuration = await authenticationConfiguration()
        let controller = PayWithLinkViewController(
            intent: ._testValue(),
            linkAccount: nil,
            elementsSession: ._testValue(intent: ._testValue()),
            configuration: configuration,
            customerProvider: CustomerProvider(customer: nil),
            analyticsHelper: ._testValue(),
            authenticationContent: .init(title: "Continue with Link", subtitle: "Sign in", consentAction: .clicked_button_mobile_v1)
        )
        let delegate = AuthenticationDelegate()
        controller.payWithLinkDelegate = delegate
        controller.bailToWebFlow()
        XCTAssertEqual(delegate.results.count, 1)

        controller.bailToWebFlow()

        XCTAssertEqual(delegate.results.count, 1)
    }

    @MainActor
    func testAuthenticationFinishesWithTheVerifiedAccountInsteadOfLoadingTheWallet() async {
        // Given Link's sheet is open for authentication
        let previousAccount = LinkAccountContext.shared.account
        defer { LinkAccountContext.shared.account = previousAccount }
        LinkAccountContext.shared.account = nil
        let controller = PayWithLinkViewController(
            intent: ._testValue(),
            linkAccount: nil,
            elementsSession: ._testValue(intent: ._testValue()),
            configuration: await authenticationConfiguration(),
            customerProvider: CustomerProvider(customer: nil),
            analyticsHelper: ._testValue(),
            authenticationContent: .init(title: "Continue with Link", subtitle: "Sign in", consentAction: .clicked_button_mobile_v1)
        )
        let delegate = AuthenticationDelegate()
        controller.payWithLinkDelegate = delegate

        // When the user's session is verified
        let account = verifiedAccount()
        controller.accountUpdated(account)

        // Then it reports the authenticated account and stops taking input
        XCTAssertEqual(delegate.authenticatedAccounts.count, 1)
        XCTAssertTrue(delegate.authenticatedAccounts.first === account)
        XCTAssertTrue(delegate.results.isEmpty)
        XCTAssertFalse(controller.sheetContainer.view.isUserInteractionEnabled)
    }

    private func verifiedAccount() -> PaymentSheetLinkAccount {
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

    @MainActor
    private func authenticationConfiguration() async -> PaymentSheet.Configuration {
        let apiClient = STPAPIClient(publishableKey: "pk_test_authentication")
        let attestService = MockAppAttestService()
        await attestService.setShouldFailKeygenWithError(NSError(domain: "test", code: 1))
        apiClient.stripeAttest = StripeAttest(
            appAttestService: attestService,
            appAttestBackend: MockAttestBackend(),
            apiClient: apiClient
        )
        var configuration = PaymentSheet.Configuration._testValue_MostPermissive()
        configuration.apiClient = apiClient
        return configuration
    }

    @MainActor
    func testBailsToWebFlowWhenAttestationFails() async {
        // Set up a mock STPAPIClient with a mocked attestation backend
        let apiClient = STPAPIClient(publishableKey: "pk_live_abc123")
        var config = PaymentSheet.Configuration._testValue_MostPermissive()
        let mockAttestBackend = MockAttestBackend()
        let mockAttestService = MockAppAttestService()
        let mockStripeAttest = StripeAttest(appAttestService: mockAttestService, appAttestBackend: mockAttestBackend, apiClient: apiClient)
        apiClient.stripeAttest = mockStripeAttest
        config.apiClient = apiClient

        // Always fail attestation, forcing us back to the web flow
        await mockAttestService.setShouldFailKeygenWithError(NSError(domain: "test", code: 1))

        let exp = expectation(description: "SFAuthenticationViewController presented")
        // Create a TestViewController, which will call our custom block when a child VC is presented.
        let hostVC = TestViewController(onPresentChild: { vc in
            // Ensure the SFWebAuthenticationSession view controller is being presented over us.
            // SFAuthenticationViewController is private, so this is a bit hacky.
            // Should be okay for a test — if it breaks, we'd just need to replace it with the new name for SFAuthenticationViewController.
            if String(describing: type(of: vc)) == "SFAuthenticationViewController" {
                exp.fulfill()
            }
        })
        // We need a real window to present the test VC
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = hostVC
        window.makeKeyAndVisible()

        let payWithNativeLinkController = PayWithNativeLinkController(
            mode: .full,
            intent: ._testValue(),
            elementsSession: ._testValue(intent: ._testValue()),
            configuration: config,
            customerProvider: CustomerProvider(customer: config.customer),
            paymentHandler: STPPaymentHandler(apiClient: config.apiClient),
            analyticsHelper: ._testValue()
        )

        // Now make the fake PayWithLinkViewController and present it
        let vc = PayWithLinkViewController(intent: ._testValue(), linkAccount: nil, elementsSession: ._testValue(intent: ._testValue()), configuration: config, customerProvider: CustomerProvider(customer: config.customer), analyticsHelper: ._testValue())
        vc.payWithLinkDelegate = paymentSheet
        hostVC.present(vc.sheetContainer, animated: true, completion: {})

        payWithNativeLinkController.presentAsSheet(from: vc.sheetContainer, shouldOfferApplePay: false, shouldFinishOnClose: false, completion: { _, _, _ in })

        // Wait a bit: Attestation should be attempted, but immediately fail.
        await fulfillment(of: [exp], timeout: 2.0)
    }
}

@MainActor
private final class AuthenticationDelegate: PayWithLinkViewControllerDelegate {
    var results: [PaymentSheetResult] = []
    var authenticatedAccounts: [PaymentSheetLinkAccount] = []

    func payWithLinkViewControllerDidFinish(_ payWithLinkViewController: PayWithLinkViewController, result: PaymentSheetResult, deferredIntentConfirmationType: STPAnalyticsClient.DeferredIntentConfirmationType?) {
        results.append(result)
    }

    func payWithLinkViewControllerDidConfirm(_ payWithLinkViewController: PayWithLinkViewController, intent: Intent, elementsSession: STPElementsSession, with paymentOption: PaymentOption, completion: @escaping (PaymentSheetResult, STPAnalyticsClient.DeferredIntentConfirmationType?) -> Void) {
        XCTFail("Authentication must not confirm a payment")
    }

    func payWithLinkViewControllerDidCancel(_ payWithLinkViewController: PayWithLinkViewController, shouldReturnToPaymentSheet: Bool) {
        XCTFail("Authentication must not cancel on its own")
    }

    func payWithLinkViewControllerDidFinish(_ payWithLinkViewController: PayWithLinkViewController, confirmOption: PaymentSheet.LinkConfirmOption) {
        XCTFail("Authentication must not select a payment method")
    }

    func payWithLinkViewControllerShouldCancel3DS2ChallengeFlow(_ payWithLinkViewController: PayWithLinkViewController) {
        XCTFail("Authentication must not start a payment challenge")
    }

    func payWithLinkViewControllerDidAuthenticate(_ payWithLinkViewController: PayWithLinkViewController, linkAccount: PaymentSheetLinkAccount) {
        authenticatedAccounts.append(linkAccount)
    }
}

// This just exists for the above test, it calls a block when a VC is presented
class TestViewController: UIViewController {

    let onPresentChild: (UIViewController) -> Void

    init(onPresentChild: @escaping (UIViewController) -> Void) {
        self.onPresentChild = onPresentChild
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func present(_ viewControllerToPresent: UIViewController, animated flag: Bool, completion: (() -> Void)? = nil) {
        onPresentChild(viewControllerToPresent)
        super.present(viewControllerToPresent, animated: flag, completion: completion)
    }
}

/// Holds the wallet's confirmation completion so a test can finish confirmation after authentication.
@MainActor
private final class ConfirmationCapturingLinkDelegate: PayWithLinkViewControllerDelegate {

    private(set) var confirmCompletion: ((PaymentSheetResult, STPAnalyticsClient.DeferredIntentConfirmationType?) -> Void)?

    func payWithLinkViewControllerDidConfirm(
        _ payWithLinkViewController: PayWithLinkViewController,
        intent: Intent,
        elementsSession: STPElementsSession,
        with paymentOption: PaymentOption,
        completion: @escaping (PaymentSheetResult, STPAnalyticsClient.DeferredIntentConfirmationType?) -> Void
    ) {
        confirmCompletion = completion
    }

    func payWithLinkViewControllerDidCancel(_ payWithLinkViewController: PayWithLinkViewController, shouldReturnToPaymentSheet: Bool) {}
    func payWithLinkViewControllerDidFinish(
        _ payWithLinkViewController: PayWithLinkViewController,
        result: PaymentSheetResult,
        deferredIntentConfirmationType: STPAnalyticsClient.DeferredIntentConfirmationType?
    ) {}
    func payWithLinkViewControllerDidFinish(_ payWithLinkViewController: PayWithLinkViewController, confirmOption: PaymentSheet.LinkConfirmOption) {}
    func payWithLinkViewControllerShouldCancel3DS2ChallengeFlow(_ payWithLinkViewController: PayWithLinkViewController) {}
    func payWithLinkViewControllerDidAuthenticate(_ payWithLinkViewController: PayWithLinkViewController, linkAccount: PaymentSheetLinkAccount) {}
}
#endif
