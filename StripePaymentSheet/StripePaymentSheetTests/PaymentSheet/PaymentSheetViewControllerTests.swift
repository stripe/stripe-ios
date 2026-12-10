//
//  PaymentSheetViewControllerTests.swift
//  StripePaymentSheetTests
//

@_spi(InternalOnlyAPI) import StripeCore
@_spi(InternalOnlyAPI) @testable import StripePaymentSheet
@_spi(InternalOnlyAPI) import StripeUICore
import XCTest

@MainActor
final class PaymentSheetViewControllerTests: XCTestCase {

    override func setUp() async throws {
        try await super.setUp()
        // The card form builds a country dropdown, which asserts when the shared address specs haven't loaded.
        // Load them here rather than leaning on another test in the host having loaded them first.
        await AddressSpecProvider.shared.loadAddressSpecs()
    }

    func testNativeSheetMovesTheScreenTitleFromTheContentToTheNavigationBar() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "The native sheet is phone-only.")
        try XCTSkipIf(
            PaymentSheet.NativeSheetFeatureFlags.isNativeSheetRequiredForDevice,
            "This device always uses the native sheet, so the legacy sheet can't be exercised."
        )

        for usesNativeSheet in [false, true] {
            // Given a new customer on the card form, with no wallet buttons to replace the heading
            let sut = PaymentSheetViewController(
                configuration: ._testValue_MostPermissive(isApplePayEnabled: false),
                nativeSheetPresentation: .init(isEnabled: usesNativeSheet),
                loadResult: makeTestLoadResult(savedPaymentMethods: []),
                analyticsHelper: ._testValue(),
                delegate: self,
                previousPaymentOption: nil
            )
            sut.view.autosizeHeight(width: 375)
            XCTAssertFalse(sut.isWalletEnabled, "This fixture must leave the heading as the only title.")

            // Then the bar names the screen, short enough for a navigation title, where the content's heading
            // is the longer instruction
            XCTAssertEqual(sut.navigationBar.screenTitle, String.Localized.sheet_title_card_details)
            let headerLabel = try XCTUnwrap(
                findView(ofType: UILabel.self, in: sut.view) { $0.text == "Add your payment information" }
            )

            // ...and the native sheet's content drops the heading, while the legacy sheet keeps it, so neither
            // sheet says the same thing twice
            XCTAssertEqual(headerLabel.isHidden, usesNativeSheet)

            // ...and the sheet's navigation bar publishes the title as an inline title
            let navigationItem = UINavigationItem()
            sut.navigationBar.systemNavigationItem = navigationItem
            XCTAssertEqual(navigationItem.title, String.Localized.sheet_title_card_details)
            XCTAssertEqual(navigationItem.largeTitleDisplayMode, .never)
        }
    }

    func testTheNativeSheetTakesThePrimaryButtonAsItsPinnedFooter() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "The native sheet is phone-only.")
        try XCTSkipIf(
            PaymentSheet.NativeSheetFeatureFlags.isNativeSheetRequiredForDevice,
            "This device always uses the native sheet, so the legacy sheet can't be exercised."
        )

        for usesNativeSheet in [false, true] {
            // Given the card form
            let sut = PaymentSheetViewController(
                configuration: ._testValue_MostPermissive(isApplePayEnabled: false),
                nativeSheetPresentation: .init(isEnabled: usesNativeSheet),
                loadResult: makeTestLoadResult(savedPaymentMethods: []),
                analyticsHelper: ._testValue(),
                delegate: self,
                previousPaymentOption: nil
            )
            sut.view.autosizeHeight(width: 375)

            // Then the native sheet takes the button for its footer and the content no longer holds it, so the
            // keyboard can't cover it; the legacy sheet keeps it at the bottom of the scrolling content
            let buttonInContent = findView(ofType: ConfirmButton.self, in: sut.view)
            if usesNativeSheet {
                XCTAssertTrue(sut.pinnedFooterView is ConfirmButton)
                XCTAssertNil(buttonInContent, "A pinned button must not also sit in the scrolling content.")
            } else {
                XCTAssertNil(sut.pinnedFooterView)
                XCTAssertNotNil(buttonInContent)
            }
        }
    }

    func testTheSavedScreenIsTitledEvenWhenTheWalletHeaderReplacesItsHeading() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "The native sheet is phone-only.")

        // Given a returning customer, where the wallet header takes the heading's place
        let sut = PaymentSheetViewController(
            configuration: ._testValue_MostPermissive(),
            nativeSheetPresentation: .init(isEnabled: true),
            loadResult: makeTestLoadResult(savedPaymentMethods: [._testCard()]),
            analyticsHelper: ._testValue(),
            delegate: self,
            previousPaymentOption: nil
        )
        sut.view.autosizeHeight(width: 375)

        // Then the screen still has a title, so VoiceOver lands on it instead of Close
        XCTAssertEqual(sut.navigationBar.screenTitle, String.Localized.sheet_title_payment_method)
        XCTAssertEqual(try XCTUnwrap(findView(ofType: UILabel.self, in: sut.view) { $0.text == .Localized.select_your_payment_method }).isHidden, true)
    }

    private func makeTestLoadResult(savedPaymentMethods: [STPPaymentMethod]) -> PaymentSheetLoader.LoadResult {
        return .init(
            intent: ._testValue(),
            elementsSession: ._testValue(paymentMethodTypes: ["card"], isLinkPassthroughModeEnabled: false),
            savedPaymentMethods: savedPaymentMethods,
            paymentMethodTypes: [.stripe(.card)],
            paymentMethodMessagingPromotionsHelper: ._testValue(),
            paymentMethodOrientation: .horizontal,
            customerProvider: CustomerProvider(customer: nil)
        )
    }

    private func findView<T: UIView>(ofType type: T.Type, in view: UIView, where matches: (T) -> Bool = { _ in true }) -> T? {
        if let match = view as? T, matches(match) {
            return match
        }
        for subview in view.subviews {
            if let match = findView(ofType: type, in: subview, where: matches) {
                return match
            }
        }
        return nil
    }
}

extension PaymentSheetViewControllerTests: PaymentSheetViewControllerDelegate {
    func paymentSheetViewControllerFinishedOnPay(_ paymentSheetViewController: PaymentSheetViewControllerProtocol, completion: (() -> Void)?) {}
    func paymentSheetViewControllerCanceledOnPay(_ paymentSheetViewController: PaymentSheetViewControllerProtocol, completion: (() -> Void)?) {}
    func paymentSheetViewControllerFailedOnPay(_ paymentSheetViewController: PaymentSheetViewControllerProtocol, result: PaymentSheetResult, completion: (() -> Void)?) {}
    func paymentSheetViewControllerShouldConfirm(_ paymentSheetViewController: PaymentSheetViewControllerProtocol, with paymentOption: PaymentOption, completion: @escaping (PaymentSheetResult, STPAnalyticsClient.DeferredIntentConfirmationType?) -> Void) {}
    func paymentSheetViewControllerDidFinish(_ paymentSheetViewController: PaymentSheetViewControllerProtocol, result: PaymentSheetResult) {}
    func paymentSheetViewControllerDidCancel(_ paymentSheetViewController: PaymentSheetViewControllerProtocol) {}
    func paymentSheetViewControllerDidSelectPayWithLink(_ paymentSheetViewController: PaymentSheetViewControllerProtocol) {}
}
