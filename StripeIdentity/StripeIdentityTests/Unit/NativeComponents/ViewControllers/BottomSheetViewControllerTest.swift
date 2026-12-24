//
//  BottomSheetViewControllerTest.swift
//  StripeIdentityTests
//
//  Copyright © 2026 Stripe, Inc. All rights reserved.
//

@_spi(InternalOnlyAPI) import StripeUICore
import UIKit
import XCTest

// swift-format-ignore
@_spi(InternalOnlyAPI) @testable import StripeIdentity

final class BottomSheetViewControllerTest: XCTestCase {
    func testPresentationConfiguration() throws {
        // Given bottom sheet content
        let verificationPage = try VerificationPageMock.response200.make()
        let content = try XCTUnwrap(verificationPage.bottomsheet?["consent_identity"])

        // When the bottom sheet is configured for presentation
        let viewController = try BottomSheetViewController.makeForPresentation(content: content)

        // Then it fills the sheet background without a navigation bar close button
        XCTAssertEqual(
            viewController.view.backgroundColor,
            IdentityUI.identityElementsUITheme.colors.componentBackground
        )
        XCTAssertNil(viewController.navigationItem.rightBarButtonItem)

        // ...and it uses its calculated content height
        if #available(iOS 16.0, *) {
            let contentDetentIdentifier = UISheetPresentationController.Detent.Identifier(
                "StripeIdentity.content"
            )
            XCTAssertEqual(
                viewController.sheetPresentationController?.detents.map(\.identifier),
                [contentDetentIdentifier]
            )
            XCTAssertEqual(
                viewController.sheetPresentationController?.selectedDetentIdentifier,
                contentDetentIdentifier
            )
        } else {
            XCTAssertEqual(viewController.sheetPresentationController?.detents.count, 2)
            XCTAssertEqual(
                viewController.sheetPresentationController?.selectedDetentIdentifier,
                .medium
            )
        }
    }

    func testDetentHeightFitsWrappedTitles() throws {
        // Given titles that do not fit on one line
        let longTitle = String(repeating: "Long title ", count: 20)
        let viewController = try BottomSheetViewController(
            content: .init(
                bottomsheetId: "test",
                title: longTitle,
                lines: [.init(icon: .camera, title: longTitle, content: "Content")]
            )
        )

        // When the sheet has its preferred height
        viewController.view.frame.size.height = viewController.preferredDetentHeight
        viewController.view.layoutIfNeeded()

        // Then all of the content is visible
        let scrollView = try XCTUnwrap(
            viewController.view.subviews.first?.subviews.compactMap { $0 as? UIScrollView }.first
        )
        XCTAssertGreaterThan(scrollView.contentSize.height, 200)
        XCTAssertEqual(scrollView.contentSize.height, scrollView.bounds.height, accuracy: 1)
    }
}
