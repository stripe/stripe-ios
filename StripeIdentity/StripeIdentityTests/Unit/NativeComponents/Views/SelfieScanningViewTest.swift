//
//  SelfieScanningViewTest.swift
//  StripeIdentityTests
//

@_spi(InternalOnlyAPI) import StripeCameraCoreTestUtils
import StripeCoreTestUtils
import XCTest

@testable import StripeIdentity

final class SelfieScanningViewTest: XCTestCase {
    func testTurnPromptArrowsStayOnTheirSideInRightToLeftLayout() throws {
        // Given a right-to-left layout
        let view = SelfieScanningView()
        view.forceRightToLeftLayout()
        view.frame = CGRect(x: 0, y: 0, width: 375, height: 600)

        for (statusText, isArrowOnLeft) in [(SelfieScanningView.ViewModel.StatusText.lookLeft, true), (.lookRight, false)] {
            // When the user must turn the head
            view.configure(
                with: .init(
                    state: .videoPreview(
                        MockTestCameraSession(),
                        showFlashAnimation: false,
                        statusText: statusText,
                        captureGuideHighlight: .none
                    ),
                    instructionalText: ""
                ),
                sheetController: nil
            )
            view.layoutIfNeeded()

            // Then the arrow is on the side that it points to
            let visibleLabels = labels(in: view).filter { !$0.isHidden }
            let arrow = try XCTUnwrap(visibleLabels.first { $0.text == statusText.turnPromptArrowText })
            let text = try XCTUnwrap(visibleLabels.first { $0.text == statusText.text })
            XCTAssertEqual(arrow.frame.minX < text.frame.minX, isArrowOnLeft, "\(statusText)")
        }
    }

    private func labels(in view: UIView) -> [UILabel] {
        if let label = view as? UILabel {
            return [label]
        }
        return view.subviews.flatMap(labels(in:))
    }
}
