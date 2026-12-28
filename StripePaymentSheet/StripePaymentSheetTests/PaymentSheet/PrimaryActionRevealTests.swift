//
//  PrimaryActionRevealTests.swift
//  StripePaymentSheetTests
//

import UIKit
import XCTest

@testable@_spi(InternalOnlyAPI) import StripePaymentSheet

@MainActor
final class PrimaryActionRevealTests: XCTestCase {
    private var window: UIWindow?

    // MARK: - rectToReveal

    func testRectToReveal_withoutPrimaryAction_isPaddedFocusedFrame() {
        // Given a focused field and no primary action
        let focused = CGRect(x: 10, y: 100, width: 200, height: 44)

        // When we compute the rect to reveal
        let rect = PrimaryActionReveal.rectToReveal(focusedFrame: focused, primaryActionFrame: nil, visibleHeight: 400, padding: 16)

        // Then it is just the field with padding
        XCTAssertEqual(rect, CGRect(x: -6, y: 84, width: 232, height: 76))
    }

    func testRectToReveal_primaryActionFits_includesBoth() {
        // Given a field with the Pay button just below it, and room for both
        let focused = CGRect(x: 10, y: 100, width: 200, height: 44)
        let button = CGRect(x: 10, y: 200, width: 200, height: 50)

        // When we compute the rect to reveal
        let rect = PrimaryActionReveal.rectToReveal(focusedFrame: focused, primaryActionFrame: button, visibleHeight: 400, padding: 16)

        // Then it spans from the top of the field to the bottom of the button, with padding
        XCTAssertEqual(rect.minY, 84)
        XCTAssertEqual(rect.maxY, 266)
    }

    func testRectToReveal_primaryActionDoesNotFit_fallsBackToFocusedField() {
        // Given a field and a button that together are taller than the visible area
        let focused = CGRect(x: 10, y: 100, width: 200, height: 44)
        let button = CGRect(x: 10, y: 400, width: 200, height: 50)

        // When we compute the rect to reveal
        let rect = PrimaryActionReveal.rectToReveal(focusedFrame: focused, primaryActionFrame: button, visibleHeight: 300, padding: 16)

        // Then the focused field still wins
        XCTAssertEqual(rect, CGRect(x: -6, y: 84, width: 232, height: 76))
    }

    // MARK: - isLastEditableTextField

    func testIsLastEditableTextField_stackedFields() {
        // Given three fields stacked vertically
        let (root, fields) = makeRoot(frames: [
            CGRect(x: 0, y: 0, width: 300, height: 44),
            CGRect(x: 0, y: 60, width: 300, height: 44),
            CGRect(x: 0, y: 120, width: 300, height: 44),
        ])

        // Then only the bottom one is last
        XCTAssertFalse(PrimaryActionReveal.isLastEditableTextField(fields[0], in: root))
        XCTAssertFalse(PrimaryActionReveal.isLastEditableTextField(fields[1], in: root))
        XCTAssertTrue(PrimaryActionReveal.isLastEditableTextField(fields[2], in: root))
    }

    func testIsLastEditableTextField_sameRow_leftToRight() {
        // Given a full-width field followed by a row of two (expiry | CVC)
        let (root, fields) = makeRoot(frames: [
            CGRect(x: 0, y: 0, width: 300, height: 44),
            CGRect(x: 0, y: 60, width: 148, height: 44),
            CGRect(x: 152, y: 60, width: 148, height: 44),
        ])

        // Then the right-hand field in the last row is last
        XCTAssertFalse(PrimaryActionReveal.isLastEditableTextField(fields[1], in: root))
        XCTAssertTrue(PrimaryActionReveal.isLastEditableTextField(fields[2], in: root))
    }

    func testIsLastEditableTextField_sameRow_rightToLeft() {
        // Given the same row in a right-to-left layout
        let (root, fields) = makeRoot(frames: [
            CGRect(x: 0, y: 60, width: 148, height: 44),
            CGRect(x: 152, y: 60, width: 148, height: 44),
        ])
        root.semanticContentAttribute = .forceRightToLeft

        // Then the left-hand field comes last
        XCTAssertTrue(PrimaryActionReveal.isLastEditableTextField(fields[0], in: root))
        XCTAssertFalse(PrimaryActionReveal.isLastEditableTextField(fields[1], in: root))
    }

    func testIsLastEditableTextField_ignoresHiddenDisabledAndNonInteractiveFields() {
        // Given a field followed by a hidden, a disabled, and a non-interactive field
        let (root, fields) = makeRoot(frames: [
            CGRect(x: 0, y: 0, width: 300, height: 44),
            CGRect(x: 0, y: 60, width: 300, height: 44),
            CGRect(x: 0, y: 120, width: 300, height: 44),
            CGRect(x: 0, y: 180, width: 300, height: 44),
        ])
        fields[1].isHidden = true
        fields[2].isEnabled = false
        fields[3].isUserInteractionEnabled = false

        // Then the first field is last, because the others can't be focused
        XCTAssertTrue(PrimaryActionReveal.isLastEditableTextField(fields[0], in: root))
    }

    func testIsLastEditableTextField_ignoresFieldsInHiddenContainers() {
        // Given a field followed by one inside a hidden container
        let root = UIView(frame: CGRect(x: 0, y: 0, width: 300, height: 400))
        let first = UITextField(frame: CGRect(x: 0, y: 0, width: 300, height: 44))
        let container = UIView(frame: CGRect(x: 0, y: 100, width: 300, height: 100))
        let nested = UITextField(frame: CGRect(x: 0, y: 0, width: 300, height: 44))
        container.addSubview(nested)
        container.isHidden = true
        root.addSubview(first)
        root.addSubview(container)

        // Then the first field is last
        XCTAssertTrue(PrimaryActionReveal.isLastEditableTextField(first, in: root))
    }

    func testIsLastEditableTextField_findsNestedFields() {
        // Given a field and a lower field nested in a container
        let root = UIView(frame: CGRect(x: 0, y: 0, width: 300, height: 400))
        let first = UITextField(frame: CGRect(x: 0, y: 0, width: 300, height: 44))
        let container = UIView(frame: CGRect(x: 0, y: 100, width: 300, height: 100))
        let nested = UITextField(frame: CGRect(x: 0, y: 0, width: 300, height: 44))
        container.addSubview(nested)
        root.addSubview(first)
        root.addSubview(container)

        // Then only the nested one is last
        XCTAssertFalse(PrimaryActionReveal.isLastEditableTextField(first, in: root))
        XCTAssertTrue(PrimaryActionReveal.isLastEditableTextField(nested, in: root))
    }

    // MARK: - scroll

    func testScroll_contentFitsAndAccessoryCoversButton_scrollsButtonClearOfAccessory() {
        // Given a form that exactly fits its scroll view, with the Pay button at the bottom
        let (scrollView, field, button, content) = makeFittingForm()

        // When the last field is focused and a 50pt accessory toolbar covers the bottom of the scroll view
        PrimaryActionReveal.scroll(scrollView, toReveal: field, primaryActionView: button, in: content, padding: 16, obscuredBottomHeight: 50, animated: false)

        // Then the scroll view has room to scroll by the covered height...
        XCTAssertEqual(scrollView.contentInset.bottom, 50)
        XCTAssertEqual(scrollView.contentOffset.y, 50)
        // ...and the button's bottom edge now sits above the accessory
        let visibleBottom = scrollView.contentOffset.y + scrollView.bounds.height - scrollView.contentInset.bottom
        XCTAssertLessThanOrEqual(button.frame.maxY, visibleBottom)
    }

    func testScroll_contentFitsAndNothingCoversButton_doesNotScroll() {
        // Given the same form with no accessory covering it
        let (scrollView, field, button, content) = makeFittingForm()

        // When the last field is focused
        PrimaryActionReveal.scroll(scrollView, toReveal: field, primaryActionView: button, in: content, padding: 16, obscuredBottomHeight: 0, animated: false)

        // Then there is nothing to scroll
        XCTAssertEqual(scrollView.contentInset.bottom, 0)
        XCTAssertEqual(scrollView.contentOffset.y, 0)
    }

    func testScroll_clearsInsetWhenAccessoryGoesAway() {
        // Given a scroll view that was inset for an accessory
        let (scrollView, field, button, content) = makeFittingForm()
        PrimaryActionReveal.scroll(scrollView, toReveal: field, primaryActionView: button, in: content, padding: 16, obscuredBottomHeight: 50, animated: false)

        // When focus moves to a field with no accessory
        PrimaryActionReveal.scroll(scrollView, toReveal: field, primaryActionView: button, in: content, padding: 16, obscuredBottomHeight: 0, animated: false)

        // Then the inset is removed
        XCTAssertEqual(scrollView.contentInset.bottom, 0)
    }

    // MARK: - Helpers

    private func makeRoot(frames: [CGRect]) -> (UIView, [UITextField]) {
        let root = UIView(frame: CGRect(x: 0, y: 0, width: 300, height: 400))
        let fields = frames.map { UITextField(frame: $0) }
        fields.forEach { root.addSubview($0) }
        return (root, fields)
    }

    /// A 300x400 scroll view whose 400pt of content exactly fits, with a text field above a button at the very bottom.
    private func makeFittingForm() -> (UIScrollView, UITextField, UIView, UIView) {
        // Keep the window alive for the test; views report no window once it is deallocated.
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 300, height: 400))
        self.window = window
        let scrollView = UIScrollView(frame: window.bounds)
        let content = UIView(frame: CGRect(x: 0, y: 0, width: 300, height: 400))
        let field = UITextField(frame: CGRect(x: 0, y: 300, width: 300, height: 44))
        let button = UIView(frame: CGRect(x: 0, y: 350, width: 300, height: 50))
        content.addSubview(field)
        content.addSubview(button)
        scrollView.addSubview(content)
        scrollView.contentSize = content.bounds.size
        window.addSubview(scrollView)
        return (scrollView, field, button, content)
    }
}
