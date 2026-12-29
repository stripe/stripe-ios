//
//  ListItemViewTest.swift
//  StripeIdentityTests
//

import UIKit
import XCTest

@testable import StripeIdentity

final class ListItemViewTest: XCTestCase {
    func testButtonIsBelowTextOnlyAtAccessibilityTextSizes() throws {
        for (category, isBelow) in [(UIContentSizeCategory.extraExtraExtraLarge, false), (.accessibilityMedium, true)] {
            // Given a screen with the text size
            let row = ListItemView()
            let window = UIWindow.showing(row, category: category)
            defer { window.isHidden = true }

            // When a row shows a button
            row.configure(
                with: .init(
                    text: "Front of identity document",
                    accessibilityLabel: nil,
                    accessory: .button(title: "Select", onTap: { _ in }),
                    onTap: nil
                )
            )
            row.frame.size = CGSize(width: 375, height: 200)
            row.layoutIfNeeded()

            // Then the button is below the text, or next to it
            let button = try XCTUnwrap(row.subviews.compactMap { $0 as? UIButton }.first)
            let stackView = try XCTUnwrap(row.subviews.compactMap { $0 as? UIStackView }.first)
            let label = try XCTUnwrap(stackView.arrangedSubviews.compactMap { $0 as? UILabel }.first)
            let labelFrame = label.convert(label.bounds, to: row)
            XCTAssertEqual(button.frame.minY >= labelFrame.maxY, isBelow, "\(button.frame) \(labelFrame)")
            XCTAssertEqual(button.frame.minX >= labelFrame.maxX, !isBelow, "\(button.frame) \(labelFrame)")
        }
    }
}
