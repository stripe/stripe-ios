//
//  DoneButtonToolbarTests.swift
//  StripeUICoreTests
//

@_spi(InternalOnlyAPI) @testable import StripeUICore
import UIKit
import XCTest

// @iOS26
final class DoneButtonToolbarTests: XCTestCase {

    func testTheDoneItemCarriesAnIdentifierForUITests() {
        let toolbar = DoneButtonToolbar(delegate: nil, showCancelButton: true)

        // The sheet's Edit control also reads "Done", so the keyboard's needs an identifier of its own
        XCTAssertEqual(toolbar.items?.last?.accessibilityIdentifier, "keyboard_done_button")
    }

    func testTheBarsButtonsStayTappableWhileItsBackgroundFallsThrough() throws {
        // Given a laid-out toolbar
        let toolbar = makeLaidOutToolbar()

        // When the customer taps the trailing button, which is Done
        let doneButton = try XCTUnwrap(trailingButton(in: toolbar), "The toolbar should render its items as controls.")
        let center = doneButton.convert(CGPoint(x: doneButton.bounds.midX, y: doneButton.bounds.midY), to: toolbar)

        // Then the tap lands inside the button
        XCTAssertEqual(toolbar.hitTest(center, with: nil)?.isDescendant(of: doneButton), true)

        // ...and a tap on the bar's empty background falls through on Liquid Glass, so it can dismiss the keyboard
        let background = toolbar.hitTest(CGPoint(x: toolbar.bounds.midX, y: toolbar.bounds.midY), with: nil)
        if LiquidGlassDetector.isEnabledInMerchantApp {
            XCTAssertNil(background)
        } else {
            XCTAssertNotNil(background)
        }
    }

    func testAButtonWiderThanTheOldCutOffStaysTappable() throws {
        try XCTSkipUnless(
            LiquidGlassDetector.isEnabledInMerchantApp,
            "The toolbar only redirects taps when Liquid Glass is on."
        )

        // Given a bar button wider than 50 points, the width the bar used to treat as its largest button.
        // UIKit draws the system Done item as a 38 pt glyph on this runtime, so stand in for the cases that
        // do grow it: a title item, a longer translation, or an accessibility text size.
        let toolbar = makeLaidOutToolbar()
        let wideButton = UIButton(type: .system)
        wideButton.frame = CGRect(x: 100, y: 0, width: 72, height: 44)
        toolbar.addSubview(wideButton)

        // Then a tap on it still reaches the button, where the old width rule sent it to the background
        let center = CGPoint(x: wideButton.frame.midX, y: wideButton.frame.midY)
        XCTAssertGreaterThan(wideButton.bounds.width, 50)
        XCTAssertEqual(toolbar.hitTest(center, with: nil)?.isDescendant(of: wideButton), true)
    }

    private func makeLaidOutToolbar() -> DoneButtonToolbar {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let toolbar = DoneButtonToolbar(delegate: nil, showCancelButton: true)
        toolbar.frame = CGRect(x: 0, y: 0, width: 390, height: toolbar.frame.height)
        window.addSubview(toolbar)
        toolbar.layoutIfNeeded()
        return toolbar
    }

    /// UIKit renders each bar button item as a private view inside a control.
    private func trailingButton(in toolbar: UIToolbar) -> UIControl? {
        func buttons(in view: UIView) -> [UIControl] {
            if let control = view as? UIControl {
                return [control]
            }
            return view.subviews.flatMap { buttons(in: $0) }
        }
        return buttons(in: toolbar).max {
            $0.convert($0.bounds, to: toolbar).minX < $1.convert($1.bounds, to: toolbar).minX
        }
    }
}
