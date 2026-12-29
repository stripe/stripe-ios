//
//  ReduceMotionTest.swift
//  StripeIdentityTests
//

@_spi(InternalOnlyAPI) import StripeCameraCoreTestUtils
import XCTest

@testable import StripeIdentity

final class ReduceMotionTest: XCTestCase {
    private let window = UIWindow()

    func testDocumentBorderSpinsOnlyWithoutReduceMotion() {
        for isReduceMotionEnabled in [false, true] {
            // Given
            let view = AnimatedBorderView()
            view.isReduceMotionEnabled = { isReduceMotionEnabled }

            // When the document matches
            view.configure(with: .init(color1: .blue, color2: .white, borderWidth: 4, cornerRadius: 12, isAnimating: true))

            // Then the border spins, or has one solid color
            XCTAssertEqual(hasAnimation(in: view.layer), !isReduceMotionEnabled)
            XCTAssertEqual(view.backgroundColor, isReduceMotionEnabled ? .blue : .white)
        }
    }

    func testTurnArrowMovesOnlyWithoutReduceMotion() {
        for isReduceMotionEnabled in [false, true] {
            // Given
            let view = SelfieScanningView()
            view.isReduceMotionEnabled = { isReduceMotionEnabled }

            // When the user is asked to turn
            view.configure(
                with: .init(
                    state: .videoPreview(
                        MockTestCameraSession(),
                        showFlashAnimation: false,
                        statusText: .lookLeft,
                        captureGuideHighlight: .none
                    ),
                    instructionalText: ""
                ),
                sheetController: nil
            )

            // Then
            XCTAssertEqual(hasAnimation(in: view.layer), !isReduceMotionEnabled)
        }
    }

    func testTurnTicksSkipToTheirFinalStateOnlyWithReduceMotion() {
        for isReduceMotionEnabled in [false, true] {
            // Given
            let view = makeTickMarksView(isReduceMotionEnabled: isReduceMotionEnabled)
            let finalView = makeTickMarksView(isReduceMotionEnabled: isReduceMotionEnabled)
            finalView.setCaptureGuideTarget(.left, progress: 1, animated: false)

            // When the user is asked to turn and the side is captured
            view.setCaptureGuideTarget(.left, progress: 0, animated: true)
            view.setCaptureGuideTarget(.left, progress: 1, animated: true)

            // Then
            XCTAssertEqual(pngData(of: view) == pngData(of: finalView), isReduceMotionEnabled)
        }
    }

    func testSuccessCheckmarkGrowsOnlyWithoutReduceMotion() throws {
        for isReduceMotionEnabled in [false, true] {
            // Given
            let view = makeTickMarksView(isReduceMotionEnabled: isReduceMotionEnabled)
            let checkmark = try XCTUnwrap(view.subviews.first)

            // When the first frame of the success animation runs
            view.setCaptureGuideHighlight(.front, animated: true)
            let updateFrame = Selector(("updateHighlightedTickAnimation:"))
            view.perform(updateFrame, with: CADisplayLink(target: view, selector: updateFrame))

            // Then
            XCTAssertEqual(checkmark.transform.isIdentity, isReduceMotionEnabled)
        }
    }
}

private extension ReduceMotionTest {
    func hasAnimation(in layer: CALayer) -> Bool {
        return layer.animationKeys() != nil || (layer.sublayers ?? []).contains(where: hasAnimation)
    }

    func pngData(of view: UIView) -> Data {
        return UIGraphicsImageRenderer(bounds: view.bounds).pngData { view.layer.render(in: $0.cgContext) }
    }

    func makeTickMarksView(isReduceMotionEnabled: Bool) -> CaptureTickMarksView {
        let view = CaptureTickMarksView(frame: CGRect(x: 0, y: 0, width: 200, height: 300))
        view.isReduceMotionEnabled = { isReduceMotionEnabled }
        view.setUses3DCaptureAnimations(true)
        window.addSubview(view)
        return view
    }
}
