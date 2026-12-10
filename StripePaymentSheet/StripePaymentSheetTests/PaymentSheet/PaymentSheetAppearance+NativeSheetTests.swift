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

    /// Every light background the native sheet draws text on: a white field, the sheet, and the glass
    /// material at both ends of the range measured on an iPhone Duo.
    private static let lightBackgrounds: [(String, UIColor)] = [
        ("white field", .white),
        ("sheet #F2F2F7", UIColor(hex: 0xF2F2F7)),
        ("light glass #E4E4E4", UIColor(hex: 0xE4E4E4)),
        ("dark glass #DEDEDE", UIColor(hex: 0xDEDEDE)),
    ]

    // MARK: - Input field styling

    func testStylesInputFields() {
        let theme = PaymentSheet.Appearance().nativeSheetTheme
        XCTAssertEqual(theme.inputFieldCornerRadius, 10)
        XCTAssertEqual(theme.forInputFieldContainer.cornerRadius, 10)
        XCTAssertEqual(theme.borderWidth, 1)
        XCTAssertEqual(theme.colors.border, .separator)
        XCTAssertEqual(theme.colors.divider, .separator)
        XCTAssertEqual(theme.textFieldCursorTint, .label)
        // The sheet shows the keyboard's Done button beside its pinned footer instead of on a toolbar.
        XCTAssertFalse(theme.showsKeyboardDoneToolbar)

        guard case .highlightBorder(let configuration) = theme.selectionBehavior else {
            return XCTFail("Expected a focus ring")
        }
        XCTAssertEqual(configuration.scope, .focusedRow)
        XCTAssertEqual(configuration.cornerRadius, 10)
        XCTAssertEqual(configuration.width, 1.5)
        XCTAssertEqual(configuration.color, PaymentSheet.Appearance.NativeSheet.accessiblePrimary)
        // One spring for every field ring, Link's included.
        XCTAssertTrue(configuration.animator === ElementsUI.fieldHighlightAnimator)
    }

    // @iOS26
    func testStylesInputFieldsWhenTheMerchantAppliedLiquidGlass() throws {
        let appearance = PaymentSheet.Appearance().applyingLiquidGlassIfPossible()
        guard appearance.didCallApplyLiquidGlass else {
            throw XCTSkip("applyLiquidGlass() needs iOS 26.")
        }

        // Its borderless, fully rounded fields still take the native sheet's outline.
        let theme = appearance.nativeSheetTheme
        XCTAssertEqual(theme.inputFieldCornerRadius, 10)
        XCTAssertEqual(theme.borderWidth, 1)
        XCTAssertEqual(theme.colors.border, .separator)
    }

    func testMerchantOutlineWins() {
        var appearance = PaymentSheet.Appearance()
        appearance.cornerRadius = 20
        appearance.borderWidth = 3
        appearance.colors.componentBorder = .systemPink

        let theme = appearance.nativeSheetTheme
        XCTAssertNil(theme.inputFieldCornerRadius)
        XCTAssertEqual(theme.cornerRadius, 20)
        XCTAssertEqual(theme.borderWidth, 3)
        XCTAssertEqual(theme.colors.border, .systemPink)

        guard case .highlightBorder(let configuration) = theme.selectionBehavior else {
            return XCTFail("Expected a focus ring")
        }
        XCTAssertEqual(configuration.cornerRadius, 20)
    }

    func testSelectedComponentBorderColorsTheFocusRing() {
        var appearance = PaymentSheet.Appearance()
        appearance.colors.selectedComponentBorder = .systemGreen

        guard case .highlightBorder(let configuration) = appearance.nativeSheetTheme.selectionBehavior else {
            return XCTFail("Expected a focus ring")
        }
        XCTAssertEqual(configuration.color, .systemGreen)
    }

    // MARK: - Colours

    func testSmallTextClearsWCAGContrastOnEveryBackground() {
        let appearance = PaymentSheet.Appearance().restyledForNativeSheet
        let theme = appearance.asElementsTheme
        let textColors = [
            ("textSecondary", appearance.colors.textSecondary),
            ("componentPlaceholderText", appearance.colors.componentPlaceholderText),
            ("primary as text", appearance.colors.primary),
            ("danger", appearance.colors.danger),
            ("secondaryText via the theme", theme.colors.secondaryText),
            ("placeholderText via the theme", theme.colors.placeholderText),
        ]

        // Light mode: a field, the sheet, and both ends of the glass material.
        let lightTraits = UITraitCollection(userInterfaceStyle: .light)
        for (colorName, color) in textColors {
            for (backgroundName, background) in Self.lightBackgrounds {
                assertClearsSmallTextContrast(color, on: background, traits: lightTraits, "\(colorName) on \(backgroundName)")
            }
        }

        // Dark mode keeps the system's values, which already clear 4.5:1 on the sheet's dark backgrounds.
        let darkTraits = UITraitCollection(userInterfaceStyle: .dark)
        for (colorName, color) in textColors {
            for (backgroundName, background) in [
                ("sheet", appearance.colors.background),
                ("field", appearance.colors.componentBackground),
            ] {
                assertClearsSmallTextContrast(color, on: background, traits: darkTraits, "\(colorName) on the dark \(backgroundName)")
            }
        }
    }

    func testWhitePrimaryButtonLabelClearsContrastOnItsFill() {
        // ConfirmButton and the 3DS buttons both read `primaryButton.backgroundColor ?? colors.primary`.
        let appearance = PaymentSheet.Appearance().restyledForNativeSheet
        XCTAssertNil(appearance.primaryButton.backgroundColor)
        assertClearsSmallTextContrast(
            .white,
            on: appearance.colors.primary,
            traits: UITraitCollection(userInterfaceStyle: .light),
            "the white Pay label on its fill"
        )
    }

    func testMerchantColorsWin() {
        var appearance = PaymentSheet.Appearance()
        appearance.colors.textSecondary = .systemPink
        appearance.colors.componentPlaceholderText = .systemTeal
        appearance.colors.primary = .systemPurple
        appearance.colors.danger = .systemOrange

        let restyled = appearance.restyledForNativeSheet
        XCTAssertEqual(restyled.colors.textSecondary, .systemPink)
        XCTAssertEqual(restyled.colors.componentPlaceholderText, .systemTeal)
        XCTAssertEqual(restyled.colors.primary, .systemPurple)
        XCTAssertEqual(restyled.colors.danger, .systemOrange)
    }

    // MARK: - One gate

    func testOnlyARestyledAppearanceStylesItsFields() {
        // An appearance the flow didn't restyle keeps the SDK's own field styling...
        let plain = PaymentSheet.Appearance()
        XCTAssertFalse(plain.isRestyledForNativeSheet)
        let plainTheme = plain.asElementsTheme
        XCTAssertNil(plainTheme.inputFieldCornerRadius)
        XCTAssertNil(plainTheme.textFieldCursorTint)
        XCTAssertTrue(plainTheme.showsKeyboardDoneToolbar)
        guard case .default = plainTheme.selectionBehavior else {
            return XCTFail("Expected no focus ring without the native sheet")
        }

        // ...and the restyle is what turns it on, not a process-wide flag.
        XCTAssertTrue(plain.restyledForNativeSheet.isRestyledForNativeSheet)
        XCTAssertEqual(plain.restyledForNativeSheet.asElementsTheme.inputFieldCornerRadius, 10)
    }

    func testTheRestyleLeavesTheMerchantsAppearanceUntouched() {
        // The analytics helper captures the configuration it was built with, so the restyle has to be a
        // pure function: a flow restyling its own copy must not change the merchant's.
        let merchantAppearance = PaymentSheet.Appearance()
        _ = merchantAppearance.restyledForNativeSheet

        XCTAssertFalse(merchantAppearance.isRestyledForNativeSheet)
        XCTAssertEqual(merchantAppearance.colors.primary, PaymentSheet.Appearance.default.colors.primary)
        XCTAssertEqual(merchantAppearance.colors.textSecondary, PaymentSheet.Appearance.default.colors.textSecondary)
        XCTAssertEqual(merchantAppearance.colors.danger, PaymentSheet.Appearance.default.colors.danger)
    }

    @MainActor
    func testTheMerchantsConfigurationKeepsTheAppearanceTheyPassed() throws {
        // `PaymentSheet.configuration` and friends are documented as the configuration the merchant
        // passed in, so the restyle must reach only the views the flow builds.
        try XCTSkipIf(PaymentSheet.NativeSheetFeatureFlags.isNativeSheetRequiredForDevice, "iPhone Duo always styles natively.")
        PaymentSheet.NativeSheetFeatureFlags.nativeSheetEnabledOverride = true

        let sheet = PaymentSheet(
            paymentIntentClientSecret: "pi_123_secret_123",
            configuration: PaymentSheet.Configuration._testValue_MostPermissive()
        )

        XCTAssertEqual(sheet.configuration.appearance.colors.primary, PaymentSheet.Appearance.default.colors.primary)
        XCTAssertFalse(sheet.configuration.appearance.isRestyledForNativeSheet)

        // ...while the appearance it hands its own views is restyled.
        XCTAssertEqual(sheet.sheetAppearance.colors.primary, PaymentSheet.Appearance.NativeSheet.accessiblePrimary)
        XCTAssertTrue(sheet.sheetConfiguration.appearance.isRestyledForNativeSheet)
    }

    func testLinksOwnScreensAreNotRestyled() {
        // Link styles itself through LinkUI and never goes through `restyledForNativeSheet`.
        XCTAssertFalse(LinkUI.appearance.isRestyledForNativeSheet)

        let theme = LinkUI.appearance.asElementsTheme
        XCTAssertNil(theme.inputFieldCornerRadius)
        XCTAssertNil(theme.textFieldCursorTint)
        XCTAssertEqual(theme.colors.danger, LinkUI.appearance.colors.danger)
        guard case .default = theme.selectionBehavior else {
            return XCTFail("Expected no focus ring on Link's own screens")
        }
    }
}

// MARK: - Helpers

private extension PaymentSheetAppearanceNativeSheetTests {
    func assertClearsSmallTextContrast(
        _ color: UIColor,
        on background: UIColor,
        traits: UITraitCollection,
        _ what: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let flattenedBackground = background.composited(over: .white, with: traits)
        let ratio = color.composited(over: flattenedBackground, with: traits).contrastRatio(to: flattenedBackground)
        XCTAssertGreaterThanOrEqual(ratio, 4.5, "\(what) is \(ratio):1", file: file, line: line)
    }
}

private extension PaymentSheet.Appearance {
    /// The elements theme the native sheet builds from this appearance.
    var nativeSheetTheme: ElementsAppearance {
        return restyledForNativeSheet.asElementsTheme
    }
}

private extension UIColor {
    /// This colour flattened onto `background`, since `luminance` ignores alpha and iOS's text colours are translucent.
    func composited(over background: UIColor, with traits: UITraitCollection) -> UIColor {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        resolvedColor(with: traits).getRed(&red, green: &green, blue: &blue, alpha: &alpha)

        var backgroundRed: CGFloat = 0, backgroundGreen: CGFloat = 0, backgroundBlue: CGFloat = 0
        background.resolvedColor(with: traits).getRed(&backgroundRed, green: &backgroundGreen, blue: &backgroundBlue, alpha: nil)

        return UIColor(
            red: alpha * red + (1 - alpha) * backgroundRed,
            green: alpha * green + (1 - alpha) * backgroundGreen,
            blue: alpha * blue + (1 - alpha) * backgroundBlue,
            alpha: 1
        )
    }
}
