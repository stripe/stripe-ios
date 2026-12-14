//
//  BottomSheetViewTest.swift
//  StripeIdentityTests
//

import XCTest

@testable import StripeIdentity

final class BottomSheetViewTest: XCTestCase {
    func testTappingRowReportsItsIndex() throws {
        // Given a sheet with two tappable lines
        var tappedIndex: Int?
        let view = try BottomSheetView(
            content: .init(
                bottomsheetId: "test",
                title: nil,
                lines: [
                    .init(icon: .camera, title: "First", content: ""),
                    .init(icon: .document, title: "Second", content: ""),
                ]
            ),
            didTapClose: {},
            didTapLine: { tappedIndex = $0 },
            didOpenURL: { _ in }
        )
        let rows = listItemViews(in: view)
        XCTAssertEqual(rows.map(\.accessibilityLabel), ["First", "Second"])

        // When the second row is activated
        XCTAssertTrue(rows[1].accessibilityActivate())

        // Then its index is reported
        XCTAssertEqual(tappedIndex, 1)
    }

    private func listItemViews(in view: UIView) -> [ListItemView] {
        if let row = view as? ListItemView {
            return [row]
        }
        return view.subviews.flatMap(listItemViews(in:))
    }
}
