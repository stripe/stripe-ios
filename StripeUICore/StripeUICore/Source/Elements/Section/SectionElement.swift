//
//  SectionElement.swift
//  StripeUICore
//
//  Created by Yuki Tokuhiro on 6/6/21.
//  Copyright © 2021 Stripe, Inc. All rights reserved.
//

import Foundation
import UIKit

/**
 A simple container element with an optional title and an error, and draws a border around its elements.
 Chooses which of its sub-elements' errors to display.
 */
@_spi(InternalOnlyAPI) public final class SectionElement: ContainerElement {
    weak public var delegate: ElementDelegate?
    lazy var sectionView: SectionView = {
        isViewInitialized = true
        return SectionView(viewModel: viewModel)
    }()
    private let selectionBehavior: SelectionBehavior
    var isViewInitialized: Bool = false
    var errorText: String? {
        // Find the first element that's 1. invalid and 2. has a displayable error
        for element in elements {
            if case let .invalid(error, shouldDisplay) = element.validationState, shouldDisplay {
                return error.localizedDescription
            }
        }
        return nil
    }
    var viewModel: SectionViewModel {
        return ViewModel(
            views: elements.filter { !($0.view is HiddenElement.HiddenView) }.map({ $0.view }), // filter out hidden views to prevent showing the separator
            title: title,
            errorText: errorText,
            subLabel: subLabel,
            warningLabel: warningLabel,
            selectionBehavior: selectionBehavior,
            animatesFieldChanges: animatesFieldChanges,
            theme: theme
        )
    }
    public var elements: [Element] {
        didSet {
            elements.forEach {
                $0.delegate = self
            }
            if isViewInitialized {
                sectionView.update(with: viewModel)
            }
            delegate?.didUpdate(element: self)
        }
    }
    let title: String?

    var subLabel: String? {
        elements.compactMap({ $0.subLabelText }).first
    }

    var warningLabel: String? {
        elements.compactMap({ $0.warningLabelText }).first
    }

    let theme: ElementsAppearance

    /// Whether a change to the fields animates while a view controller is presented.
    public var animatesFieldChanges = true

    // MARK: - ViewModel

    struct ViewModel {
        let views: [UIView]
        let title: String?
        let errorText: String?
        var subLabel: String?
        var warningLabel: String?
        let selectionBehavior: SelectionBehavior
        let animatesFieldChanges: Bool
        let theme: ElementsAppearance
    }

    // MARK: - Initializers

    /// - Parameter selectionBehavior: How a field shows that it's being edited. When `nil`, `theme.selectionBehavior` applies.
    public init(
        title: String? = nil,
        elements: [Element],
        selectionBehavior: SelectionBehavior? = nil,
        theme: ElementsAppearance = .default
    ) {
        self.title = title
        self.elements = elements
        self.selectionBehavior = selectionBehavior ?? theme.selectionBehavior
        self.theme = theme
        elements.forEach {
            $0.delegate = self
        }
    }

    public convenience init(_ element: Element, theme: ElementsAppearance = .default) {
        self.init(title: nil, elements: [element], theme: theme)
    }
}

// MARK: - Element

extension SectionElement: Element {
    public var view: UIView {
        return sectionView
    }
}

// MARK: - ElementDelegate

extension SectionElement: ElementDelegate {
    public func didUpdate(element: Element) {
        // Glue: Update the view and our delegate
        if isViewInitialized {
            sectionView.update(with: viewModel)
            sectionView.updateBorder(for: element)
        }
        delegate?.didUpdate(element: self)
    }
}

// MARK: HiddenElement

extension SectionElement {
    /// A container for an Element that should participate in the hierarchy
    /// without rendering its view in the enclosing section.
    /// - Note: `HiddenElement`'s are skipped by the `ContainerElement`'s auto advance logic
    @_spi(InternalOnlyAPI) public final class HiddenElement: ContainerElement {
        final class HiddenView: UIView {}

        weak public var delegate: ElementDelegate?
        public lazy var view: UIView = {
            return HiddenView(frame: .zero) // Hide the element's view
        }()
        public let elements: [Element]

        public init?(_ element: Element?) {
            guard let element = element else {
                return nil
            }
            self.elements = [element]
            element.delegate = self
        }
    }
}

// MARK: - DebugDescription
extension SectionElement {
    public var debugDescription: String {
        return "<\(type(of: self)): \(Unmanaged.passUnretained(self).toOpaque())>; title = \(title ?? "nil")" + subElementDebugDescription
    }
}
