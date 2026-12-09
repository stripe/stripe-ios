//
//  SectionView.swift
//  StripeUICore
//
//  Created by Yuki Tokuhiro on 6/4/21.
//  Copyright © 2021 Stripe, Inc. All rights reserved.
//

import Foundation
import UIKit

typealias SectionViewModel = SectionElement.ViewModel

/// For internal SDK use only
@objc(STP_Internal_SectionView)
final class SectionView: UIView {

    // MARK: - Views

    lazy var errorOrSubLabel: UILabel = {
        return ElementsUI.makeErrorLabel(theme: viewModel.theme)
    }()
    let containerView: SectionContainerView
    lazy var titleLabel: UILabel = {
        return ElementsUI.makeSectionTitleLabel(theme: viewModel.theme)
    }()

    let viewModel: SectionViewModel
    private var isHighlighted = false

    /// Set while a re-read of the first responder is already queued.
    private var isFocusRingUpdateScheduled = false

    private lazy var selectedBorderLayer = CAShapeLayer()

    // MARK: - Initializers

    init(viewModel: SectionViewModel) {
        self.viewModel = viewModel
        self.containerView = SectionContainerView(views: viewModel.views, theme: viewModel.theme)
        super.init(frame: .zero)

        let stack = UIStackView(arrangedSubviews: [titleLabel, containerView, errorOrSubLabel])
        stack.axis = .vertical
        stack.spacing = ElementsUI.sectionElementInternalSpacing
        addAndPinSubview(stack)

        setupBorderLayer()
        update(with: viewModel)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - Border handling

    private func setupBorderLayer() {
        selectedBorderLayer.fillColor = nil
        selectedBorderLayer.lineCap = .round
        selectedBorderLayer.lineJoin = .round
    }

    private func updateBorderPath() {
        let bounds = containerView.bounds
        let cornerRadius = containerView.layer.cornerRadius

        let borderWidth = selectedBorderLayer.lineWidth
        let inset = borderWidth / 2.0
        let borderRect = bounds.insetBy(dx: inset, dy: inset)

        let bezierPath = UIBezierPath(roundedRect: borderRect, cornerRadius: cornerRadius)
        selectedBorderLayer.path = bezierPath.cgPath
        selectedBorderLayer.frame = bounds
    }

    private func updateFocusRingPath() {
        guard let focusedRow = containerView.focusedRow, focusedRow.isDescendant(of: containerView) else {
            // No row to ring, or the row went away when the section rebuilt its fields.
            selectedBorderLayer.opacity = 0
            return
        }
        // A row on the section's outer edge sits inside the section's own border. Reach that edge, so the ring
        // covers the border instead of leaving a sliver of it outside the ring.
        let bounds = containerView.bounds
        let edgeTolerance = containerView.layer.borderWidth + 0.5
        let rowRect = containerView.convert(focusedRow.bounds, from: focusedRow)
        let minX = rowRect.minX - bounds.minX <= edgeTolerance ? bounds.minX : rowRect.minX
        let minY = rowRect.minY - bounds.minY <= edgeTolerance ? bounds.minY : rowRect.minY
        let maxX = bounds.maxX - rowRect.maxX <= edgeTolerance ? bounds.maxX : rowRect.maxX
        let maxY = bounds.maxY - rowRect.maxY <= edgeTolerance ? bounds.maxY : rowRect.maxY
        let ringBounds = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
        // Keep the stroke inside the section so it stays visible at accessibility text sizes, with corners
        // concentric with the section's.
        let inset = selectedBorderLayer.lineWidth / 2.0
        let ringRect = ringBounds.insetBy(dx: inset, dy: inset)
        let cornerRadius = max(0, selectedBorderLayer.cornerRadius - inset)

        let bezierPath = UIBezierPath(roundedRect: ringRect, cornerRadius: cornerRadius)
        selectedBorderLayer.path = bezierPath.cgPath
        selectedBorderLayer.frame = containerView.bounds
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard isHighlighted, case .highlightBorder(let configuration) = viewModel.selectionBehavior else {
            return
        }
        switch configuration.scope {
        case .section:
            updateBorderPath()
        case .focusedRow:
            updateFocusRingPath()
        }
    }

    // MARK: - Private methods

    func update(with viewModel: SectionViewModel) {
        isHidden = viewModel.views.filter({ !$0.isHidden }).isEmpty
        guard !isHidden else {
            return
        }
        containerView.updateUI(newViews: viewModel.views, animated: viewModel.animatesFieldChanges)
        titleLabel.text = viewModel.title
        titleLabel.isHidden = viewModel.title == nil

        // Priority: error > warning > subLabel. Only one is shown at a time.
        if let errorText = viewModel.errorText, !errorText.isEmpty {
            errorOrSubLabel.text = viewModel.errorText
            errorOrSubLabel.isHidden = false
            errorOrSubLabel.textColor = viewModel.theme.colors.danger
        } else if let warningLabel = viewModel.warningLabel {
            errorOrSubLabel.text = warningLabel
            errorOrSubLabel.isHidden = false
            errorOrSubLabel.textColor = viewModel.theme.colors.danger
        } else if let subLabel = viewModel.subLabel {
            errorOrSubLabel.text = subLabel
            errorOrSubLabel.isHidden = false
            errorOrSubLabel.textColor = viewModel.theme.colors.secondaryText
        } else {
            errorOrSubLabel.text = nil
            errorOrSubLabel.isHidden = true
        }
    }

    func updateBorder(for element: Element) {
        guard case .highlightBorder(let configuration) = viewModel.selectionBehavior else {
            return
        }

        switch configuration.scope {
        case .section:
            let isEditing: Bool = {
                switch element {
                case let textField as TextFieldElement:
                    return textField.isEditing
                case let dropdown as DropdownFieldElement:
                    return dropdown.isEditing
                default:
                    return false
                }
            }()
            self.isHighlighted = isEditing
            let borderChanges = {
                if isEditing {
                    self.applyHighlightedBorder(with: configuration)
                } else {
                    self.applyDefaultBorder()
                }
            }
            configuration.animator.addAnimations(borderChanges)
            configuration.animator.startAnimation()
        case .focusedRow:
            // Read the first responder rather than `element`, which is whichever child reported an update:
            // a wrapper or a row, not necessarily the field the customer is in, and not necessarily focused.
            updateFocusRing(with: configuration)
        }
    }

    private func updateFocusRing(with configuration: HighlightBorderConfiguration) {
        guard containerView.rowContainingFirstResponder == nil else {
            moveFocusRing(with: configuration)
            return
        }
        guard !isFocusRingUpdateScheduled else {
            return
        }
        // Focus moves in two steps: a field resigns before the next one takes over. Re-read the first
        // responder a turn later so one ring transforms between rows instead of fading out and back in.
        isFocusRingUpdateScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.isFocusRingUpdateScheduled = false
            self.moveFocusRing(with: configuration)
        }
    }

    private func moveFocusRing(with configuration: HighlightBorderConfiguration) {
        containerView.focusedRow = containerView.rowContainingFirstResponder
        isHighlighted = containerView.focusedRow != nil

        selectedBorderLayer.strokeColor = configuration.color.cgColor
        selectedBorderLayer.lineWidth = configuration.width
        selectedBorderLayer.cornerRadius = configuration.cornerRadius
        if selectedBorderLayer.superlayer != containerView.layer {
            // The container doesn't clip, unlike the stack view that holds the rows, so the ring's stroke
            // stays whole at the section's own edges.
            selectedBorderLayer.opacity = 0
            containerView.layer.addSublayer(selectedBorderLayer)
            // Start from the target row so the first ring only fades in.
            layoutIfNeeded()
            updateFocusRingPath()
        }

        configuration.animator.addAnimations { [weak self] in
            guard let self else { return }
            self.selectedBorderLayer.opacity = self.isHighlighted ? 1 : 0
            self.updateFocusRingPath()
        }
        configuration.animator.startAnimation()
    }

    // For "default" borders, use standard `CALayer` borders.
    private func applyDefaultBorder() {
        selectedBorderLayer.removeFromSuperlayer()

        containerView.layer.borderWidth = viewModel.theme.borderWidth
        containerView.layer.borderColor = viewModel.theme.colors.border.cgColor
    }

    // For highlighted borders, apply a custom `UIBezierPath` border for smoother corners.
    private func applyHighlightedBorder(with configuration: HighlightBorderConfiguration) {
        containerView.layer.borderWidth = 0
        containerView.layer.cornerRadius = configuration.cornerRadius

        selectedBorderLayer.strokeColor = configuration.color.cgColor
        selectedBorderLayer.lineWidth = configuration.width
        selectedBorderLayer.cornerRadius = configuration.cornerRadius

        if selectedBorderLayer.superlayer != containerView.layer {
            containerView.layer.addSublayer(selectedBorderLayer)
        }

        updateBorderPath()
    }

#if !os(visionOS)
    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        guard previousTraitCollection?.userInterfaceStyle != traitCollection.userInterfaceStyle else { return }

        if isHighlighted, case .highlightBorder(let configuration) = viewModel.selectionBehavior {
            selectedBorderLayer.strokeColor = configuration.color.cgColor
        } else {
            containerView.layer.borderColor = viewModel.theme.colors.border.cgColor
        }
    }
#endif
}
