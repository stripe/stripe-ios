//
//  PaymentSheetViewControllerTests.swift
//  StripePaymentSheetTests
//

@_spi(InternalOnlyAPI) import StripeCore
@_spi(InternalOnlyAPI) @testable import StripePaymentSheet
import XCTest

@MainActor
final class PaymentSheetViewControllerTests: XCTestCase {

    func testEditingSavedPaymentMethodsDimsTheWalletButtons() throws {
        // Given a returning customer looking at a saved card, with the wallet header on screen
        let sut = PaymentSheetViewController(
            configuration: ._testValue_MostPermissive(),
            loadResult: makeTestLoadResult(savedPaymentMethods: [._testCard()]),
            analyticsHelper: ._testValue(),
            delegate: self,
            previousPaymentOption: nil
        )
        sut.view.autosizeHeight(width: 375)
        let walletHeader = try XCTUnwrap(findView(ofType: PaymentSheetViewController.WalletHeaderView.self, in: sut.view))
        XCTAssertFalse(walletHeader.isHidden)
        XCTAssertTrue(walletHeader.isEnabled)

        // When the customer starts editing their saved payment methods
        sut.didSelectEditSavedPaymentMethodsButton()

        // Then the wallet buttons dim and stop accepting taps, like Pay does
        XCTAssertFalse(walletHeader.isEnabled)
        XCTAssertFalse(walletHeader.isUserInteractionEnabled)
        XCTAssertEqual(walletHeader.alpha, 0.8, accuracy: 0.001)

        // ...and leaving edit mode brings them back
        sut.didSelectEditSavedPaymentMethodsButton()
        XCTAssertTrue(walletHeader.isEnabled)
        XCTAssertTrue(walletHeader.isUserInteractionEnabled)
        XCTAssertEqual(walletHeader.alpha, 1)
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
