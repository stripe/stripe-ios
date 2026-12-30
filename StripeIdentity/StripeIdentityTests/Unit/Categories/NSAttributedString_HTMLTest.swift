//
//  NSAttributedString_HTMLTest.swift
//  StripeIdentityTests
//

import XCTest

@testable import StripeIdentity

final class NSAttributedString_HTMLTest: XCTestCase {
    func testWritingDirectionFollowsText() throws {
        XCTAssertEqual(try writingDirection(ofHTML: "Stripe <b>privacy</b> policy"), .leftToRight)
        XCTAssertEqual(try writingDirection(ofHTML: "سياسة <b>خصوصية</b> Stripe"), .rightToLeft)
    }

    private func writingDirection(ofHTML htmlText: String) throws -> NSWritingDirection? {
        let string = try NSAttributedString.createHtmlString(htmlText: htmlText, style: .default)
        let style = string.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
        return style?.baseWritingDirection
    }
}
