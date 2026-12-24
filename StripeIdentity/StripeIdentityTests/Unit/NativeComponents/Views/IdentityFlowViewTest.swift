//
//  IdentityFlowViewTest.swift
//  StripeIdentityTests
//

@_spi(InternalOnlyAPI) import StripeUICore
import UIKit
import XCTest

@testable import StripeIdentity

final class IdentityFlowViewTest: XCTestCase {
    func testButtonGrowsWhenTitleWraps() throws {
        // Given a button title that does not fit on one line
        let flowView = IdentityFlowView()
        try configure(flowView, buttonText: String(repeating: "Long title ", count: 10))

        // When the view is laid out
        flowView.frame = CGRect(x: 0, y: 0, width: 320, height: 568)
        flowView.layoutIfNeeded()

        // Then the button contains the full title
        let button = try XCTUnwrap(subviews(of: Button.self, in: flowView).first)
        let label = try XCTUnwrap(button.subviews.compactMap { $0 as? UILabel }.first)
        XCTAssertGreaterThan(label.frame.height, 2 * label.font.lineHeight)
        XCTAssertTrue(button.bounds.contains(label.frame), "\(label.frame) is not inside \(button.bounds)")
    }

    func testTextAndButtonsScrollTogetherOnlyAtAccessibilityTextSizes() throws {
        for (category, scrolls) in [(UIContentSizeCategory.extraExtraExtraLarge, false), (.accessibilityMedium, true)] {
            let flowView = IdentityFlowView()
            let window = UIWindow.showing(flowView, category: category)
            defer { window.isHidden = true }

            try configure(flowView, buttonText: "Continue")

            let scrollView = try XCTUnwrap(subviews(of: UIScrollView.self, in: flowView).first)
            let text = try XCTUnwrap(subviews(of: HTMLTextView.self, in: flowView).first)
            let button = try XCTUnwrap(subviews(of: Button.self, in: flowView).first)
            XCTAssertEqual(text.isDescendant(of: scrollView), scrolls)
            XCTAssertEqual(button.isDescendant(of: scrollView), scrolls)
        }
    }

    private func configure(_ flowView: IdentityFlowView, buttonText: String) throws {
        try flowView.configure(
            with: .init(
                headerViewModel: nil,
                contentView: UIView(),
                buttonText: buttonText,
                buttonTopContentViewModel: .init(
                    text: "Text above the button",
                    style: .plainText(font: IdentityUI.bodyFont, textColor: .label),
                    didOpenURL: { _ in }
                ),
                didTapButton: {}
            )
        )
    }

    private func subviews<T: UIView>(of type: T.Type, in view: UIView) -> [T] {
        view.subviews.flatMap { [$0 as? T].compactMap { $0 } + subviews(of: type, in: $0) }
    }
}

extension UIWindow {
    /// Shows the view with the text size setting. This does not change the size of fonts.
    static func showing(_ view: UIView, category: UIContentSizeCategory) -> UIWindow {
        let child = UIViewController()
        child.view = view
        let parent = UIViewController()
        parent.addChild(child)
        parent.setOverrideTraitCollection(.init(preferredContentSizeCategory: category), forChild: child)
        parent.view.addSubview(view)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 375, height: 568))
        window.rootViewController = parent
        window.isHidden = false
        return window
    }
}
