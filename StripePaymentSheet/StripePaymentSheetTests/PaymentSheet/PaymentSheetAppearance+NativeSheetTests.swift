//
//  PaymentSheetAppearance+NativeSheetTests.swift
//  StripePaymentSheetTests
//
//  Created by Bill Chung on 12/8/26.
//

@_spi(AppearanceAPIAdditionsPreview) @_spi(InternalOnlyAPI) @testable import StripePaymentSheet
@_spi(InternalOnlyAPI) @testable import StripeUICore
import XCTest

final class PaymentSheetAppearanceNativeSheetTests: XCTestCase {

    override func tearDown() {
        PaymentSheet.NativeSheetFeatureFlags.nativeSheetEnabledOverride = nil
        super.tearDown()
    }

    // MARK: - The style itself

    func testStylesInputFields() {
        // Given an appearance the merchant left alone, the native sheet styles its fields Verde's way.
        let theme = PaymentSheet.Appearance().nativeSheetTheme
        XCTAssertEqual(theme.inputFieldCornerRadius, 10)
        XCTAssertEqual(theme.forInputFieldContainer.cornerRadius, 10)
        XCTAssertEqual(theme.borderWidth, 1)
        XCTAssertEqual(theme.colors.border, .separator)
        XCTAssertEqual(theme.colors.divider, .separator)
        XCTAssertEqual(theme.textFieldCursorTint, .label)

        guard case .highlightBorder(let configuration) = theme.selectionBehavior else {
            return XCTFail("Expected a focus ring")
        }
        XCTAssertEqual(configuration.scope, .focusedRow)
        XCTAssertEqual(configuration.cornerRadius, 10)
        XCTAssertEqual(configuration.width, 1.5)
        XCTAssertEqual(configuration.color, UIColor.systemBlue)
    }

    func testStylesInputFieldsWhenTheMerchantAppliedLiquidGlass() throws {
        // Given an appearance that only called applyLiquidGlass()...
        let appearance = PaymentSheet.Appearance().applyingLiquidGlassIfPossible()
        guard appearance.didCallApplyLiquidGlass else {
            throw XCTSkip("applyLiquidGlass() needs iOS 26.")
        }

        // ...its borderless, fully rounded fields still take Verde's outline.
        let theme = appearance.nativeSheetTheme
        XCTAssertEqual(theme.inputFieldCornerRadius, 10)
        XCTAssertEqual(theme.borderWidth, 1)
        XCTAssertEqual(theme.colors.border, .separator)
    }

    func testMerchantOutlineWins() {
        // Given a merchant that set its own outline...
        var appearance = PaymentSheet.Appearance()
        appearance.cornerRadius = 20
        appearance.borderWidth = 3
        appearance.colors.componentBorder = .systemPink

        // ...the fields keep the merchant's radius, width and colour...
        let theme = appearance.nativeSheetTheme
        XCTAssertNil(theme.inputFieldCornerRadius)
        XCTAssertEqual(theme.cornerRadius, 20)
        XCTAssertEqual(theme.borderWidth, 3)
        XCTAssertEqual(theme.colors.border, .systemPink)

        // ...and the focus ring follows the merchant's radius.
        guard case .highlightBorder(let configuration) = theme.selectionBehavior else {
            return XCTFail("Expected a focus ring")
        }
        XCTAssertEqual(configuration.cornerRadius, 20)
    }

    func testSelectedComponentBorderColorsTheFocusRing() {
        // Given a merchant-set selected border colour, the focus ring uses it.
        var appearance = PaymentSheet.Appearance()
        appearance.colors.selectedComponentBorder = .systemGreen

        guard case .highlightBorder(let configuration) = appearance.nativeSheetTheme.selectionBehavior else {
            return XCTFail("Expected a focus ring")
        }
        XCTAssertEqual(configuration.color, .systemGreen)
    }

    // MARK: - Where it's applied

    @MainActor
    func testFormFactoryAppliesItOnlyOnTheNativeSheet() throws {
        try XCTSkipIf(PaymentSheet.NativeSheetFeatureFlags.isNativeSheetRequiredForDevice, "iPhone Duo always styles natively.")
        let factory = PaymentSheetFormFactory(
            intent: ._testValue(),
            elementsSession: ._testCardValue(),
            configuration: .paymentElement(
                PaymentSheet.Configuration._testValue_MostPermissive(),
                customerProvider: CustomerProvider(customer: nil)
            ),
            paymentMethod: .stripe(.card)
        )

        // Off the native sheet the form's fields keep the SDK's own values...
        PaymentSheet.NativeSheetFeatureFlags.nativeSheetEnabledOverride = false
        XCTAssertNil(factory.theme.inputFieldCornerRadius)
        guard case .default = factory.theme.selectionBehavior else {
            return XCTFail("Expected no focus ring off the native sheet")
        }

        // ...and on it they take Verde's.
        PaymentSheet.NativeSheetFeatureFlags.nativeSheetEnabledOverride = true
        XCTAssertEqual(factory.theme.inputFieldCornerRadius, 10)
        guard case .highlightBorder = factory.theme.selectionBehavior else {
            return XCTFail("Expected a focus ring on the native sheet")
        }
    }

    func testLinksOwnScreensAreNotRestyled() {
        // Link styles itself through LinkUI and builds its theme from the shared bridge, so the native
        // sheet must leave that bridge alone.
        PaymentSheet.NativeSheetFeatureFlags.nativeSheetEnabledOverride = true

        for appearance in [PaymentSheet.Appearance(), LinkUI.appearance] {
            let theme = appearance.asElementsTheme
            XCTAssertNil(theme.inputFieldCornerRadius)
            XCTAssertNil(theme.textFieldCursorTint)
            XCTAssertEqual(theme.borderWidth, appearance.borderWidth)
            XCTAssertEqual(theme.colors.danger, appearance.colors.danger)
            guard case .default = theme.selectionBehavior else {
                return XCTFail("Expected no focus ring")
            }
        }
    }
}

private extension PaymentSheet.Appearance {
    /// The elements theme the native sheet builds from this appearance.
    var nativeSheetTheme: ElementsAppearance {
        return applyingNativeSheetStyle(to: asElementsTheme)
    }
}
