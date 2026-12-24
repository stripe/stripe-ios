//
//  BottomSheetView.swift
//  StripeIdentity
//
//  Created by Chen Cen on 9/14/23.
//

import Foundation
@_spi(InternalOnlyAPI) import StripeCore
@_spi(InternalOnlyAPI) import StripeUICore
import UIKit

final class BottomSheetView: UIView {

    private static let bottomSheetLinePadding: CGFloat = 16
    private static let bottomSheetLineContentPadding: CGFloat = 4
    private static let bottomSheetCloseButtonInsets = NSDirectionalEdgeInsets(
        top: 8,
        leading: 16,
        bottom: 8,
        trailing: 16
    )
    private static let bottomSheetPadding: CGFloat = 24
    private static let bottomSheetLineTitleSize: CGFloat = 14
    private static let bottomSheetLineContentSize: CGFloat = 14

    private let scrollView: UIScrollView = {
        let scrollView = UIScrollView()
        scrollView.keyboardDismissMode = .none
        return scrollView
    }()

    private let verticalStack: UIStackView = {
        let verticalStack = UIStackView()
        verticalStack.axis = .vertical
        verticalStack.isLayoutMarginsRelativeArrangement = true
        verticalStack.directionalLayoutMargins =
            NSDirectionalEdgeInsets(
                top: bottomSheetPadding, leading: bottomSheetPadding, bottom: bottomSheetPadding, trailing: bottomSheetPadding
            )
        verticalStack.alignment = .leading
        return verticalStack
    }()

    private let closeButton: Button

    private let closeButtonBackground = UIView()

    private let didTapClose: () -> Void

    private let didTapRow: ((Int) -> Void)?

    private let content: BottomSheetViewController.BottomSheetContent

    init(
        content: BottomSheetViewController.BottomSheetContent,
        primaryButtonStyle: IdentityVerificationSheet.Configuration.PrimaryButtonStyle = .default,
        didTapClose: @escaping () -> Void,
        didTapRow: ((Int) -> Void)? = nil,
        didOpenURL: @escaping (URL) -> Void
    ) throws {
        self.content = content
        self.closeButton = Button(configuration: .identityPrimary(style: primaryButtonStyle), title: String.Localized.close)
        self.didTapClose = didTapClose
        self.didTapRow = didTapRow
        super.init(frame: .zero)
        backgroundColor = IdentityUI.identityElementsUITheme.colors.componentBackground

        let minimumHeight: CGFloat?
        if case let .custom(_, _, height) = primaryButtonStyle {
            minimumHeight = height
        } else {
            minimumHeight = nil
        }
        closeButton.applyIdentityButtonShape(minimumHeight: minimumHeight)
        closeButton.addTarget(self, action: #selector(tappedClose(button:)), for: .touchUpInside)
        closeButtonBackground.addAndPinSubviewToSafeArea(closeButton, insets: BottomSheetView.bottomSheetCloseButtonInsets)

        installViews()
        try configureVStack(didOpenURL: didOpenURL)
        installConstraints()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc fileprivate func tappedClose(button: Button) {
        self.didTapClose()
    }

    private func installViews() {
        scrollView.addAndPinSubview(verticalStack)
        // need to add button later
        addSubview(scrollView)
        addSubview(closeButtonBackground)
    }

    private func installConstraints() {
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        closeButtonBackground.translatesAutoresizingMaskIntoConstraints = false

        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: closeButtonBackground.topAnchor),
            closeButtonBackground.topAnchor.constraint(equalTo: scrollView.bottomAnchor),
            closeButtonBackground.leadingAnchor.constraint(equalTo: leadingAnchor),
            closeButtonBackground.trailingAnchor.constraint(equalTo: trailingAnchor),
            closeButtonBackground.bottomAnchor.constraint(equalTo: bottomAnchor),
            // Make scrollView content full width
            scrollView.contentLayoutGuide.leadingAnchor.constraint(equalTo: scrollView.leadingAnchor),
            scrollView.contentLayoutGuide.trailingAnchor.constraint(equalTo: scrollView.trailingAnchor),

        ])
    }

    /// Calculates the height of the content and close button at the current width.
    func calculateContentHeight() -> CGFloat {
        return [verticalStack, closeButtonBackground].reduce(0) { height, view in
            height + view.systemLayoutSizeFitting(
                CGSize(width: bounds.width, height: UIView.layoutFittingCompressedSize.height),
                withHorizontalFittingPriority: .required,
                verticalFittingPriority: .fittingSizeLevel
            ).height
        }
    }

    private func configureVStack(
        didOpenURL: @escaping (URL) -> Void
    ) throws {
        // configure title, can be nil
        if let title = content.title {
            let titleLabel = UILabel()
            titleLabel.font = IdentityUI.preferredFont(forTextStyle: .title2, weight: .bold)
            titleLabel.textColor = IdentityUI.textColor
            titleLabel.accessibilityTraits = [.header]
            titleLabel.text = title
            titleLabel.numberOfLines = 0
            verticalStack.addArrangedSubview(titleLabel)
            verticalStack.setCustomSpacing(BottomSheetView.bottomSheetLinePadding, after: titleLabel)

        }

        // Tappable lines show as rows with a chevron.
        if let didTapRow {
            let listView = ListView()
            listView.configure(
                with: .init(
                    items: content.lines.enumerated().map { index, line in
                        .init(
                            text: line.title,
                            accessibilityLabel: nil,
                            accessory: UIImage(systemName: "chevron.right").map {
                                .icon($0.withTintColor(.tertiaryLabel, renderingMode: .alwaysOriginal))
                            },
                            onTap: { didTapRow(index) },
                            leadingIcon: line.icon?.makeImage()
                        )
                    },
                    showsOuterSeparators: false
                )
            )
            verticalStack.addArrangedSubview(listView)
            listView.widthAnchor.constraint(equalTo: verticalStack.layoutMarginsGuide.widthAnchor).isActive = true
            return
        }

        // configure lines
        try content.lines.forEach { line in
            let individualItemStackView = UIStackView()
            individualItemStackView.axis = .horizontal
            individualItemStackView.alignment = .top

            if let icon = line.icon {
                let lineTitleIcon = icon.makeImageView()
                lineTitleIcon.setContentCompressionResistancePriority(.required, for: .horizontal)
                individualItemStackView.addArrangedSubview(lineTitleIcon)
                individualItemStackView.setCustomSpacing(8, after: lineTitleIcon)
            }

            let lineTitleContent = UILabel()
            lineTitleContent.font = IdentityUI.bodyFont(withWeight: .bold, size: BottomSheetView.bottomSheetLineTitleSize)
            lineTitleContent.textColor = IdentityUI.textColor
            lineTitleContent.text = line.title
            lineTitleContent.numberOfLines = 0

            let lineContentHTMLTextView = HTMLTextView()
            try lineContentHTMLTextView.configure(
                with: .init(
                    text: line.content,
                    style: .html(makeStyle: BottomSheetView.bottomSheetLineContentStyle),
                    didOpenURL: didOpenURL
                )
            )

            let titleContentVStackView = UIStackView(arrangedSubviews: [lineTitleContent, lineContentHTMLTextView])
            titleContentVStackView.axis = .vertical
            titleContentVStackView.spacing = BottomSheetView.bottomSheetLineContentPadding

            individualItemStackView.addArrangedSubview(titleContentVStackView)

            verticalStack.addArrangedSubview(individualItemStackView)
            verticalStack.setCustomSpacing(BottomSheetView.bottomSheetLinePadding, after: individualItemStackView)
        }

    }

    override func layoutSubviews() {
        super.layoutSubviews()
        roundCorners()  // needs to be in `layoutSubviews` to get the correct size for the mask
    }

    private func roundCorners() {
        clipsToBounds = true
        let path = UIBezierPath(
            roundedRect: bounds,
            byRoundingCorners: [.topLeft, .topRight],
            cornerRadii: CGSize(width: 8, height: 8)
        )
        let mask = CAShapeLayer()
        mask.path = path.cgPath
        layer.mask = mask
    }

    private static func bottomSheetLineContentStyle() -> HTMLStyle {
        let boldFont = IdentityUI.bodyFont(withWeight: .bold, size: bottomSheetLineContentSize)
        let contentColor = IdentityUI.textColor
        return .init(
            bodyFont: IdentityUI.bodyFont(withWeight: .regular, size: bottomSheetLineContentSize),
            bodyColor: contentColor,
            h1Font: boldFont,
            h2Font: boldFont,
            h3Font: boldFont,
            h4Font: boldFont,
            h5Font: boldFont,
            h6Font: boldFont,
            isLinkUnderlined: true,
            shouldCenterText: false,
            linkColor: contentColor,
            lineHeightMultiple: 1.2
        )
    }

}
