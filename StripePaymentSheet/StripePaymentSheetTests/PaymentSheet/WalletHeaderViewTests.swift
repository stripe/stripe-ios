//
//  WalletHeaderViewTests.swift
//  StripePaymentSheetTests
//

import PassKit
@testable @_spi(InternalOnlyAPI) import StripePaymentSheet
import UIKit
import XCTest

@MainActor
// @iOS26
final class WalletHeaderViewTests: XCTestCase {
    private typealias WalletHeaderView = PaymentSheetViewController.WalletHeaderView

    func testTraitChangesPreserveApplePayButtonWhenStyleIsUnchanged() throws {
        for background in [UIColor.white, .black, .systemBackground] {
            for options in [WalletHeaderView.WalletOptions.applePay, [.applePay, .link]] {
                try withCurrentTraits(UITraitCollection(userInterfaceStyle: .light)) {
                    // Given a loaded wallet header
                    var appearance = PaymentSheet.Appearance.default
                    appearance.colors.background = background
                    let header = WalletHeaderView(options: options, appearance: appearance, delegate: nil)
                    let window = UIWindow()
                    window.overrideUserInterfaceStyle = .light
                    window.addSubview(header)
                    let stack = try XCTUnwrap(header.subviews.first as? UIStackView)
                    let button = try XCTUnwrap(stack.arrangedSubviews.first as? PKPaymentButton)

                    // When UIKit delivers initial, unchanged, and non-color trait updates
                    header.traitCollectionDidChange(nil)
                    XCTAssertTrue(stack.arrangedSubviews.first === button)
                    header.traitCollectionDidChange(UITraitCollection(userInterfaceStyle: .light))
                    XCTAssertTrue(stack.arrangedSubviews.first === button)
                    header.traitCollectionDidChange(UITraitCollection(preferredContentSizeCategory: .extraLarge))

                    // Then the visible Apple Pay button is retained
                    XCTAssertTrue(stack.arrangedSubviews.first === button)
                }
            }
        }
    }

    func testAppearanceChangesReplaceApplePayButtonOnlyWhenStyleChanges() throws {
        for background in [UIColor.white, .black, .systemBackground] {
            for options in [WalletHeaderView.WalletOptions.applePay, [.applePay, .link]] {
                // Given a light-mode header with a custom corner radius
                var appearance = PaymentSheet.Appearance.default
                appearance.colors.background = background
                appearance.cornerRadius = 12
                let header = try withCurrentTraits(UITraitCollection(userInterfaceStyle: .light)) {
                    WalletHeaderView(options: options, appearance: appearance, delegate: nil)
                }
                let stack = try XCTUnwrap(header.subviews.first as? UIStackView)
                var previousButton = try XCTUnwrap(stack.arrangedSubviews.first as? PKPaymentButton)
                var previousTraits = UITraitCollection(userInterfaceStyle: .light)

                for style in [UIUserInterfaceStyle.dark, .light] {
                    // When the color appearance changes
                    let traits = UITraitCollection(userInterfaceStyle: style)
                    traits.performAsCurrent {
                        header.traitCollectionDidChange(previousTraits)
                    }

                    // Then only a dynamic background needs a replacement button
                    let button = try XCTUnwrap(stack.arrangedSubviews.first as? PKPaymentButton)
                    XCTAssertEqual(button === previousButton, background != .systemBackground)
                    XCTAssertEqual(button.cornerRadius, 12)
                    XCTAssertEqual(button.accessibilityIdentifier, "apple_pay_button")
                    XCTAssertEqual(button.actions(forTarget: header, forControlEvent: .touchUpInside), ["handleTapApplePay"])
                    XCTAssertTrue(button.constraints.contains { $0.firstAttribute == .height && $0.constant == 44 })
                    XCTAssertEqual(stack.spacing, 8)
                    XCTAssertEqual(stack.customSpacing(after: button), options.contains(.link) ? UIStackView.spacingUseDefault : 24)

                    // ...and another notification for the same appearance retains it
                    traits.performAsCurrent {
                        header.traitCollectionDidChange(traits)
                    }
                    XCTAssertTrue(stack.arrangedSubviews.first === button)
                    previousButton = button
                    previousTraits = traits
                }
            }
        }
    }

    func testWindowReattachmentRecreatesApplePayButton() throws {
        // Given a wallet header that has already been displayed
        let header = WalletHeaderView(options: [.applePay], appearance: .default, delegate: nil)
        let window = UIWindow()
        window.addSubview(header)
        let stack = try XCTUnwrap(header.subviews.first as? UIStackView)
        let button = try XCTUnwrap(stack.arrangedSubviews.first as? PKPaymentButton)

        // When the header returns to the window after being removed
        header.removeFromSuperview()
        window.addSubview(header)

        // Then it still receives a fresh button for the Link presentation rendering workaround
        let replacement = try XCTUnwrap(stack.arrangedSubviews.first as? PKPaymentButton)
        XCTAssertFalse(replacement === button)
        XCTAssertEqual(stack.customSpacing(after: replacement), 24)
    }

    private func withCurrentTraits<T>(_ traits: UITraitCollection, perform actions: () throws -> T) throws -> T {
        var result: Result<T, Error>?
        traits.performAsCurrent {
            result = Result(catching: actions)
        }
        return try XCTUnwrap(result).get()
    }
}
