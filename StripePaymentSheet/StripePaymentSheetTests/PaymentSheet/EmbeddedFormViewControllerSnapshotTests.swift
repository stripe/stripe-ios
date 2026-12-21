//
//  EmbeddedFormViewControllerSnapshotTests.swift
//  StripePaymentSheetTests
//
//  Created by Nick Porter on 10/17/24.
//

@_spi(InternalOnlyAPI) import StripeCore
@_spi(InternalOnlyAPI) import StripeCoreTestUtils
@_spi(InternalOnlyAPI) import StripePayments
@_spi(InternalOnlyAPI) @testable import StripePaymentSheet
@_spi(InternalOnlyAPI) import StripeUICore
import XCTest

@MainActor
final class EmbeddedFormViewControllerSnapshotTests: STPSnapshotTestCase {
    private var testWindows: [UIWindow] = []

    override func setUp() async throws {
        await PaymentSheetLoader.loadMiscellaneousSingletons()
    }

    // MARK: - Helper Methods

    func makeEmbeddedFormViewController(
        configuration: EmbeddedPaymentElement.Configuration,
        paymentMethodType: STPPaymentMethodType,
        previousPaymentOption: PaymentOption? = nil,
        savedPaymentMethods: [STPPaymentMethod] = []
    ) -> EmbeddedFormViewController {
        let loadResult = PaymentSheetLoader.LoadResult(
            intent: ._testPaymentIntent(paymentMethodTypes: [paymentMethodType]),
            elementsSession: ._testValue(paymentMethodTypes: [paymentMethodType.identifier]),
            savedPaymentMethods: savedPaymentMethods,
            paymentMethodTypes: [.stripe(paymentMethodType)],
            paymentMethodMessagingPromotionsHelper: ._testValue(),
            paymentMethodOrientation: .vertical,
            customerProvider: CustomerProvider(customer: nil)
        )

        return EmbeddedFormViewController(
            configuration: configuration,
            customerProvider: CustomerProvider(customer: configuration.customer),
            intent: loadResult.intent,
            elementsSession: loadResult.elementsSession,
            shouldUseNewCardNewCardHeader: loadResult.savedPaymentMethods.first?.type == .card,
            paymentMethodType: .stripe(paymentMethodType),
            previousPaymentOption: previousPaymentOption,
            analyticsHelper: ._testValue(),
            delegate: self
        )
    }

    func makeBottomSheetAndLayout(
        _ sut: EmbeddedFormViewController,
        traits: UITraitCollection? = nil
    ) -> BottomSheetViewController {
        let bottomSheet = BottomSheetViewController(
            contentViewController: sut,
            appearance: .default,
            didCancelNative3DS2: {}
        )
        if let traits {
            let host = UIViewController()
            host.addChild(bottomSheet)
            host.setOverrideTraitCollection(traits, forChild: bottomSheet)
            host.view.addSubview(bottomSheet.view)
            bottomSheet.didMove(toParent: host)

            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 375, height: 1_000))
            window.rootViewController = host
            window.isHidden = false
            testWindows.append(window)
        }
        bottomSheet.view.setNeedsLayout()
        bottomSheet.view.layoutIfNeeded()
        let height = bottomSheet.view.systemLayoutSizeFitting(
            CGSize(width: 375, height: UIView.noIntrinsicMetric)
        ).height
        bottomSheet.view.frame = CGRect(origin: .zero, size: CGSize(width: 375, height: height))
        return bottomSheet
    }

    func verify(
        _ sut: EmbeddedFormViewController,
        identifier: String? = nil,
        rightToLeft: Bool = false,
        darkMode: Bool = false,
        file: StaticString = #file,
        line: UInt = #line
    ) {
        let traitOverrides = [
            rightToLeft ? UITraitCollection(layoutDirection: .rightToLeft) : nil,
            darkMode ? UITraitCollection(userInterfaceStyle: .dark) : nil,
        ].compactMap { $0 }
        let traits = traitOverrides.isEmpty ? nil : UITraitCollection(traitsFrom: traitOverrides)
        let bottomSheet = makeBottomSheetAndLayout(sut, traits: traits)
        STPSnapshotVerifyView(bottomSheet.view, identifier: identifier, file: file, line: line)
    }

    // MARK: - Tests

    func testDisplayCard_confirmFormSheetAction() {
        var configuration = EmbeddedPaymentElement.Configuration()
        configuration.formSheetAction = .confirm(completion: { _ in })
        let sut = makeEmbeddedFormViewController(
            configuration: configuration,
            paymentMethodType: .card
        )
        verify(sut)
    }

    func testDisplayCard_continueFormSheetAction() {
        let configuration = EmbeddedPaymentElement.Configuration()
        let sut = makeEmbeddedFormViewController(
            configuration: configuration,
            paymentMethodType: .card
        )
        verify(sut)
    }

    func testDisplaysError() {
        struct MockError: LocalizedError {
            var errorDescription: String? {
                return "Mock error description"
            }
        }
        var configuration = EmbeddedPaymentElement.Configuration()
        configuration.formSheetAction = .confirm(completion: { _ in })
        let sut = makeEmbeddedFormViewController(
            configuration: configuration,
            paymentMethodType: .card
        )
        sut.updateErrorLabel(for: MockError())
        verify(sut)
    }

    func testRestoresPreviousCustomerInput() {
        var configuration = EmbeddedPaymentElement.Configuration()
        configuration.formSheetAction = .confirm(completion: { _ in })
        let previousPaymentOption = PaymentOption.new(
            confirmParams: IntentConfirmParams(
                params: ._testValidCardValue(),
                type: .stripe(.card)
            )
        )
        let sut = makeEmbeddedFormViewController(
            configuration: configuration,
            paymentMethodType: .card,
            previousPaymentOption: previousPaymentOption
        )
        verify(sut)
    }

    func testDisabledState() {
        var configuration = EmbeddedPaymentElement.Configuration()
        configuration.formSheetAction = .confirm(completion: { _ in })
        let sut = makeEmbeddedFormViewController(
            configuration: configuration,
            paymentMethodType: .card
        )
        sut.isUserInteractionEnabled = false
        verify(sut)
    }

    func testBillingCollectionConfiguration() {
        var configuration = EmbeddedPaymentElement.Configuration()
        configuration.formSheetAction = .confirm(completion: { _ in })
        configuration.billingDetailsCollectionConfiguration = .init(name: .always, phone: .always)
        let sut = makeEmbeddedFormViewController(
            configuration: configuration,
            paymentMethodType: .cashApp
        )
        verify(sut)
    }

    func testMandateView() {
        var configuration = EmbeddedPaymentElement.Configuration()
        configuration.formSheetAction = .confirm(completion: { _ in })
        let sut = makeEmbeddedFormViewController(
            configuration: configuration,
            paymentMethodType: .SEPADebit
        )

        sut.updateMandate()
        verify(sut)
    }

    func testDisplaysErrorAndMandate() {
        struct MockError: LocalizedError {
            var errorDescription: String? {
                return "Mock error description"
            }
        }
        var configuration = EmbeddedPaymentElement.Configuration()
        configuration.formSheetAction = .confirm(completion: { _ in })
        let sut = makeEmbeddedFormViewController(
            configuration: configuration,
            paymentMethodType: .SEPADebit
        )

        sut.updateMandate()
        sut.updateErrorLabel(for: MockError())
        verify(sut)
    }

    func testDisplaysErrorAndMandateRightToLeft() {
        struct MockError: LocalizedError {
            var errorDescription: String? {
                return "Mock error description"
            }
        }
        var configuration = EmbeddedPaymentElement.Configuration()
        configuration.formSheetAction = .confirm(completion: { _ in })
        let sut = makeEmbeddedFormViewController(
            configuration: configuration,
            paymentMethodType: .SEPADebit
        )

        sut.updateMandate()
        sut.updateErrorLabel(for: MockError())
        verify(sut, rightToLeft: true)
    }

    // MARK: - Link prompt

    // @iOS26
    func testDisplayCard_withLinkStepUp() {
        // Given a card form
        let sut = makeEmbeddedFormViewController(configuration: EmbeddedPaymentElement.Configuration(), paymentMethodType: .card)
        // When it shows the Link prompt
        sut.setLinkStepUp(email: "jane.diaz@example.com", linkBrand: .link)
        // Then the prompt is between the title and the card fields
        verify(sut)
    }

    // @iOS26
    func testDisplayCard_withLinkStepUp_darkMode() {
        let sut = makeEmbeddedFormViewController(configuration: EmbeddedPaymentElement.Configuration(), paymentMethodType: .card)
        sut.setLinkStepUp(email: "jane.diaz@example.com", linkBrand: .link)
        verify(sut, darkMode: true)
    }

    func testDisplayCard_withLinkStepUp_customAppearance() {
        var configuration = EmbeddedPaymentElement.Configuration()
        configuration.appearance = ._testMSPaintTheme
        let sut = makeEmbeddedFormViewController(configuration: configuration, paymentMethodType: .card)
        sut.setLinkStepUp(email: "a.customer.with.a.very.long.email.address@example.com", linkBrand: .link)
        verify(sut)
    }

    func testDisplayCard_withLinkStepUp_rightToLeft() {
        let sut = makeEmbeddedFormViewController(configuration: EmbeddedPaymentElement.Configuration(), paymentMethodType: .card)
        sut.setLinkStepUp(email: "jane.diaz@example.com", linkBrand: .link)
        verify(sut, rightToLeft: true)
    }

    // @iOS26
    func testDisplayCard_withLinkStepUp_selected() {
        // Given a card form showing the Link prompt
        let sut = makeEmbeddedFormViewController(configuration: EmbeddedPaymentElement.Configuration(), paymentMethodType: .card)
        sut.setLinkStepUp(email: "jane.diaz@example.com", linkBrand: .link)
        // When the customer's default Link card was picked
        sut.showLinkStepUpSelection(LinkStubs.paymentMethods()[LinkStubs.PaymentMethodIndices.card])
        // Then the prompt shows that card with a checkmark
        verify(sut)
    }

    func testDisplayCard_linkStepUpHidden() {
        // Given a card form showing the Link prompt
        let sut = makeEmbeddedFormViewController(configuration: EmbeddedPaymentElement.Configuration(), paymentMethodType: .card)
        sut.setLinkStepUp(email: "jane.diaz@example.com", linkBrand: .link)
        // When the customer is no longer eligible
        sut.setLinkStepUp(email: nil, linkBrand: .link)
        // Then the prompt is gone
        XCTAssertNil(sut.linkStepUpView)
    }

    func testNonCardForm_ignoresLinkStepUp() {
        let sut = makeEmbeddedFormViewController(configuration: EmbeddedPaymentElement.Configuration(), paymentMethodType: .SEPADebit)
        sut.setLinkStepUp(email: "jane.diaz@example.com", linkBrand: .link)
        XCTAssertNil(sut.linkStepUpView)
    }
}

extension EmbeddedFormViewControllerSnapshotTests: EmbeddedFormViewControllerDelegate {
    func embeddedFormViewControllerShouldConfirm(_ embeddedFormViewController: StripePaymentSheet.EmbeddedFormViewController, with paymentOption: StripePaymentSheet.PaymentOption, completion: @escaping (StripePaymentSheet.PaymentSheetResult, StripeCore.STPAnalyticsClient.DeferredIntentConfirmationType?) -> Void) {
    }

    func embeddedFormViewControllerDidCompleteConfirmation(_ embeddedFormViewController: StripePaymentSheet.EmbeddedFormViewController, result: StripePaymentSheet.PaymentSheetResult) {
    }

    func embeddedFormViewControllerDidCancel(_ embeddedFormViewController: StripePaymentSheet.EmbeddedFormViewController) {
    }

    func embeddedFormViewControllerDidContinue(_ embeddedFormViewController: StripePaymentSheet.EmbeddedFormViewController) {
    }

    func embeddedFormViewControllerDidTapLinkStepUp(_ embeddedFormViewController: StripePaymentSheet.EmbeddedFormViewController) {
    }
}
