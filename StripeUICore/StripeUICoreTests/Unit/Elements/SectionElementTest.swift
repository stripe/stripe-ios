//
//  SectionElementTest.swift
//  StripeUICoreTests
//
//  Created by Yuki Tokuhiro on 6/14/21.
//  Copyright © 2021 Stripe, Inc. All rights reserved.
//

@testable @_spi(InternalOnlyAPI) import StripeUICore
import XCTest

class SectionElementTest: XCTestCase {
    struct DummyTextFieldElementConfiguration: TextFieldElementConfiguration {
        let validationState: ValidationState
        let label = "foo"
        func validate(text: String, isOptional: Bool) -> ValidationState {
            return validationState
        }
    }

    enum Error: TextFieldValidationError {
        case undisplayableError
        case displayableError

        var localizedDescription: String {
            switch self {
            case .undisplayableError:
                return "undisplayable error"
            case .displayableError:
                return "displayable error"
            }
        }

        func shouldDisplay(isUserEditing: Bool, displayEmptyFields: Bool) -> Bool {
            switch self {
            case .undisplayableError:
                return false
            case .displayableError:
                return true
            }
        }
    }

    func testValidationStateAndError() {
        // Given an invalid element whose error shouldn't be displayed...
        let element1 = TextFieldElement(
            configuration: DummyTextFieldElementConfiguration(validationState: .invalid(Error.undisplayableError))
        )

        // ...and an invalid element whose error *should* be displayed...
        let element2 = TextFieldElement(
            configuration: DummyTextFieldElementConfiguration(validationState: .invalid(Error.displayableError))
        )

        // ...a section with these two elements....
        let section = SectionElement(title: "Foo", elements: [element1, element2])

        // ...should display the first invalid element with a *displayable* error
        XCTAssertEqual(section.errorText, "displayable error")
    }

    func testFocusRingFollowsTheRowHoldingTheFirstResponder() {
        // Given a section whose first row holds two fields, onscreen...
        let (section, rows) = makeFocusedRowSection()
        let containerView = section.sectionView.containerView
        let window = showOnscreen(section.sectionView)
        defer { window.isHidden = true }

        // ...focusing a field that shares a row rings the row, not the field...
        XCTAssertTrue(rows.paired1.beginEditing())
        XCTAssertEqual(containerView.focusedRow, rows.sharedRow.view)
        XCTAssertEqual(containerView.stackView.viewWithoutAdjacentSeparators, rows.sharedRow.view)
        // ...drawing the ring from the container, which doesn't clip its rows...
        XCTAssertTrue(containerView.layer.sublayers?.contains { $0 is CAShapeLayer } ?? false)

        // ...and moving to the field below rings that one instead.
        XCTAssertTrue(rows.ownRow.beginEditing())
        XCTAssertEqual(containerView.focusedRow, rows.ownRow.view)
    }

    func testFocusRingSurvivesTheSectionRebuildingItsRows() {
        // Given a focused field in a section that then changes its fields...
        let (section, rows) = makeFocusedRowSection()
        let containerView = section.sectionView.containerView
        let window = showOnscreen(section.sectionView)
        defer { window.isHidden = true }
        XCTAssertTrue(rows.ownRow.beginEditing())
        XCTAssertEqual(containerView.focusedRow, rows.ownRow.view)

        // ...the rebuilt stack view still hides the dividers next to the focused row.
        section.elements = [rows.sharedRow, rows.ownRow, rows.extraRow]
        XCTAssertEqual(containerView.focusedRow, rows.ownRow.view)
        XCTAssertEqual(containerView.stackView.viewWithoutAdjacentSeparators, rows.ownRow.view)
    }

    func testFocusRingIgnoresAnUnfocusedFieldUpdating() {
        // Given a focused field...
        let (section, rows) = makeFocusedRowSection()
        let containerView = section.sectionView.containerView
        let window = showOnscreen(section.sectionView)
        defer { window.isHidden = true }
        XCTAssertTrue(rows.ownRow.beginEditing())

        // ...a different field reporting an update leaves the ring where it is, this turn and the next.
        section.didUpdate(element: rows.paired1)
        let nextTurn = expectation(description: "the next main-queue turn")
        DispatchQueue.main.async { nextTurn.fulfill() }
        wait(for: [nextTurn], timeout: 1)
        XCTAssertEqual(containerView.focusedRow, rows.ownRow.view)
    }

    func testSectionTakesSelectionBehaviorFromTheTheme() {
        // Given a theme that highlights the focused row...
        var theme = ElementsAppearance.default
        theme.selectionBehavior = .highlightBorder(
            configuration: HighlightBorderConfiguration(
                width: 1.5,
                cornerRadius: 10,
                color: .systemBlue,
                scope: .focusedRow,
                animator: UIViewPropertyAnimator()
            )
        )
        let element = TextFieldElement(configuration: DummyTextFieldElementConfiguration(validationState: .valid), theme: theme)

        // ...a section that doesn't pass a behavior of its own uses the theme's...
        let themedSection = SectionElement(elements: [element], theme: theme)
        guard case .highlightBorder(let configuration) = themedSection.viewModel.selectionBehavior else {
            return XCTFail("Expected the theme's highlightBorder behavior")
        }
        XCTAssertEqual(configuration.scope, .focusedRow)

        // ...and a section that passes one of its own keeps it.
        let overriddenSection = SectionElement(elements: [element], selectionBehavior: .default, theme: theme)
        guard case .default = overriddenSection.viewModel.selectionBehavior else {
            return XCTFail("Expected the behavior passed to init")
        }
    }
}

// MARK: - Focus ring helpers

private extension SectionElementTest {
    struct FocusedRowElements {
        let paired1: TextFieldElement
        let paired2: TextFieldElement
        let sharedRow: SectionElement.MultiElementRow
        let ownRow: TextFieldElement
        let extraRow: TextFieldElement
    }

    func makeFocusedRowSection() -> (SectionElement, FocusedRowElements) {
        var theme = ElementsAppearance.default
        theme.selectionBehavior = .highlightBorder(
            configuration: HighlightBorderConfiguration(
                width: 1.5,
                cornerRadius: 10,
                color: .systemBlue,
                scope: .focusedRow,
                animator: UIViewPropertyAnimator()
            )
        )
        func field() -> TextFieldElement {
            return TextFieldElement(configuration: DummyTextFieldElementConfiguration(validationState: .valid), theme: theme)
        }
        let paired1 = field()
        let paired2 = field()
        let rows = FocusedRowElements(
            paired1: paired1,
            paired2: paired2,
            sharedRow: SectionElement.MultiElementRow([paired1, paired2], theme: theme),
            ownRow: field(),
            extraRow: field()
        )
        let section = SectionElement(elements: [rows.sharedRow, rows.ownRow], theme: theme)
        return (section, rows)
    }

    /// A field can only become first responder in a visible window.
    func showOnscreen(_ view: UIView) -> UIWindow {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 300))
        window.addAndPinSubview(view)
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        return window
    }
}
