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

    func testDoneStaysTappableWhileTheBackgroundFallsThrough() throws {
        // Given a laid-out toolbar with both of its buttons
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let toolbar = DoneButtonToolbar(delegate: nil, showCancelButton: true)
        toolbar.frame = CGRect(x: 0, y: 0, width: 390, height: toolbar.frame.height)
        window.addSubview(toolbar)
        toolbar.layoutIfNeeded()

        // When the customer taps the trailing button, which is Done
        let doneButton = try XCTUnwrap(
            buttons(in: toolbar).max(by: { $0.convert($0.bounds, to: toolbar).minX < $1.convert($1.bounds, to: toolbar).minX }),
            "The toolbar should render its items as controls."
        )
        let center = doneButton.convert(CGPoint(x: doneButton.bounds.midX, y: doneButton.bounds.midY), to: toolbar)
        let hitDone = toolbar.hitTest(center, with: nil)

        // Then the tap lands inside the button, whatever the button measures
        XCTAssertEqual(hitDone?.isDescendant(of: doneButton), true)

        // ...and a tap on the bar's empty background falls through on Liquid Glass, so it can dismiss the keyboard
        let background = toolbar.hitTest(CGPoint(x: toolbar.bounds.midX, y: toolbar.bounds.midY), with: nil)
        if LiquidGlassDetector.isEnabledInMerchantApp {
            XCTAssertNil(background)
        } else {
            XCTAssertNotNil(background)
        }
    }

    /// UIKit renders each bar button item as a private view inside a control.
    private func buttons(in view: UIView) -> [UIControl] {
        if let control = view as? UIControl {
            return [control]
        }
        return view.subviews.flatMap { buttons(in: $0) }
    }
}
