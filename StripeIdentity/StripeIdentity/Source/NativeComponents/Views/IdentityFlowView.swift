//
//  IdentityFlowView.swift
//  StripeIdentity
//
//  Created by Mel Ludowise on 10/28/21.
//  Copyright © 2021 Stripe, Inc. All rights reserved.
//

@_spi(InternalOnlyAPI) import StripeCore
@_spi(InternalOnlyAPI) import StripeUICore
import UIKit

protocol IdentityFlowViewDelegate: AnyObject {
    func scrollViewFullyLaidOut(_ scrollView: UIScrollView)
}

// swift-format-ignore: DontRepeatTypeInStaticProperties
/// Container view with a scroll view used in `IdentityFlowViewController`
class IdentityFlowView: UIView {
    typealias ContentViewModel = ViewModel.Content

    struct Style {
        static let defaultContentViewInsets = NSDirectionalEdgeInsets(
            top: 16,
            leading: 16,
            bottom: 16,
            trailing: 16
        )
        static let buttonSpacing: CGFloat = 10
        static let buttonInsets = NSDirectionalEdgeInsets(
            top: 4,
            leading: 16,
            bottom: 8,
            trailing: 16
        )
        static let buttontopInsets = NSDirectionalEdgeInsets(
            top: 8,
            leading: 0,
            bottom: -8,
            trailing: 0
        )
        static let buttonBottomSpacing: CGFloat = 16
        static let stackViewSpacing: CGFloat = 8

        static func buttonConfiguration(
            isPrimary: Bool,
            primaryButtonStyle: IdentityVerificationSheet.Configuration.PrimaryButtonStyle,
            secondaryButtonStyle: IdentityVerificationSheet.Configuration.SecondaryButtonStyle
        ) -> Button.Configuration {
            return isPrimary
                ? .identityPrimary(style: primaryButtonStyle)
                : .identitySecondary(style: secondaryButtonStyle)
        }
    }

    struct ViewModel {
        struct Button {
            enum State {
                case enabled
                case disabled
                case loading
            }

            let text: String
            let state: State
            let isPrimary: Bool
            let configuration: StripeUICore.Button.Configuration?
            let didTap: () -> Void

            init(
                text: String,
                state: State = .enabled,
                isPrimary: Bool = true,
                configuration: StripeUICore.Button.Configuration? = nil,
                didTap: @escaping () -> Void
            ) {
                self.text = text
                self.state = state
                self.isPrimary = isPrimary
                self.configuration = configuration
                self.didTap = didTap
            }
        }

        struct Content: Equatable {
            let view: UIView
            let inset: NSDirectionalEdgeInsets?
        }

        let headerViewModel: HeaderView.ViewModel?
        let contentViewModel: Content
        let buttons: [Button]
        var buttonTopContentViewModel: HTMLTextView.ViewModel?
        var buttonBottomContentView: UIView?
        var scrollViewDelegate: UIScrollViewDelegate?
        var flowViewDelegate: IdentityFlowViewDelegate?
        /// A view shown directly above the buttons, e.g. the Networked Identity saved ID chip.
        var buttonTopAccessoryView: UIView?
        var buttonInsets = Style.buttonInsets
        var buttonSpacing = Style.buttonSpacing
    }

    private let headerView = HeaderView()
    private let insetContentView = UIView()

    private let scrollView: UIScrollView = {
        let scrollView = UIScrollView()
        scrollView.keyboardDismissMode = .none
        return scrollView
    }()

    private let scrollContainerStackView: UIStackView = {
        let stackView = UIStackView()
        stackView.axis = .vertical
        stackView.spacing = Style.stackViewSpacing
        stackView.distribution = .fill
        stackView.alignment = .fill
        return stackView
    }()

    private let buttonStackView: UIStackView = {
        let stackView = UIStackView()
        stackView.axis = .vertical
        stackView.distribution = .fill
        stackView.alignment = .fill
        stackView.spacing = Style.buttonSpacing
        // The insets are margins so a view model can change them; the stack already sits inside the safe area.
        stackView.isLayoutMarginsRelativeArrangement = true
        stackView.insetsLayoutMarginsFromSafeArea = false
        return stackView
    }()

    private let buttonBackgroundView: UIView = {
        let buttonBackgroundView = UIView()
        // systemBackground might be different in dark/light mode
        buttonBackgroundView.backgroundColor = .systemBackground
        return buttonBackgroundView
    }()

    private let buttonTopBackgroundView: UIView = {
        let buttonTopBackgroundView = UIView()
        // systemBackground might be different in dark/light mode
        buttonTopBackgroundView.backgroundColor = .systemBackground
        return buttonTopBackgroundView
    }()

    private let buttonTopContentView = HTMLTextView()
    private let buttonBottomContentContainer = UIView()
    private var buttonTopAccessoryView: UIView?

    private var flowViewDelegate: IdentityFlowViewDelegate?

    // MARK: Configured properties
    private var contentViewModel: ContentViewModel?
    private var buttons: [Button] = []
    private var buttonTapActions: [() -> Void] = []
    private var initialScrollViewBottomInsect: CGFloat = 0

    // MARK: - Init

    init() {
        super.init(frame: .zero)

        backgroundColor = .systemBackground

        setUpScollView()
        installViews()
        installConstraints()
    }

    required init?(
        coder: NSCoder
    ) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Configures the view.
    ///
    /// - Note: This method changes the view hierarchy and activates new
    /// constraints which can affect screen render performance. It should only be
    /// called from a view controller's `init` or `viewDidLoad`.
    func configure(
        with viewModel: ViewModel,
        primaryButtonStyle: IdentityVerificationSheet.Configuration.PrimaryButtonStyle = .default,
        secondaryButtonStyle: IdentityVerificationSheet.Configuration.SecondaryButtonStyle = .default
    ) throws {
        configureHeaderView(with: viewModel.headerViewModel)
        configureContentView(with: viewModel.contentViewModel)
        configureButtons(
            with: viewModel.buttons,
            primaryButtonStyle: primaryButtonStyle,
            secondaryButtonStyle: secondaryButtonStyle
        )
        buttonStackView.directionalLayoutMargins = viewModel.buttonInsets
        buttonStackView.spacing = viewModel.buttonSpacing
        try configureButtonTop(with: viewModel.buttonTopContentViewModel)
        configureButtonBottom(with: viewModel.buttonBottomContentView)
        configureButtonTopAccessory(viewModel.buttonTopAccessoryView)
        // If there is nothing to display below the content, hide the container view
        buttonBackgroundView.isHidden = viewModel.buttons.isEmpty && viewModel.buttonTopAccessoryView == nil
        flowViewDelegate = viewModel.flowViewDelegate
        if let scrollViewDelegate = viewModel.scrollViewDelegate {
            scrollView.delegate = scrollViewDelegate
        }
    }

    func adjustScrollViewForKeyboard(_ windowEndFrame: CGRect, isKeyboardHidden: Bool) {
        let endFrame = convert(windowEndFrame, from: window)

        // Adjust bottom inset to make space for keyboard
        let bottomInset =
            isKeyboardHidden ? initialScrollViewBottomInsect : (endFrame.height - frame.height + scrollView.frame.maxY)
        scrollView.contentInset.bottom = bottomInset
        scrollView.verticalScrollIndicatorInsets.bottom = bottomInset
        scrollView.horizontalScrollIndicatorInsets.bottom = bottomInset
    }

    /// The height that shows the header, content and buttons without scrolling, excluding safe areas.
    func fittingHeight(forWidth width: CGFloat) -> CGFloat {
        func height(of view: UIView, width: CGFloat) -> CGFloat {
            view.systemLayoutSizeFitting(
                CGSize(width: width, height: UIView.layoutFittingCompressedSize.height),
                withHorizontalFittingPriority: .required,
                verticalFittingPriority: .fittingSizeLevel
            ).height
        }
        return height(of: scrollContainerStackView, width: width)
            + Style.buttonSpacing
            + height(of: buttonTopBackgroundView, width: width)
            + height(of: buttonStackView, width: width)
    }

    override func layoutSubviews() {
        super.layoutSubviews()

        // Update the scrollView's inset based on the height of the button
        // container so that the content displays above the container plus
        // buttonSpacing when scrolled all the way to the bottom
        let bottomInset = buttonBackgroundView.frame.height + Style.buttonSpacing + buttonTopBackgroundView.frame.height

        scrollView.verticalScrollIndicatorInsets.bottom = bottomInset
        scrollView.contentInset.bottom = bottomInset

        if scrollView.contentSize.height > 0 {
            flowViewDelegate?.scrollViewFullyLaidOut(scrollView)
        }

        initialScrollViewBottomInsect = scrollView.contentInset.bottom
    }
}

// MARK: - UIGestureRecognizerDelegate
extension IdentityFlowView: UIGestureRecognizerDelegate {
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        // Allow the tap gesture recognizer to recognize the tap
        // only if the touch is outside the subviews of the scrollView
        if let touchedView = touch.view, touchedView === scrollView {
            return true
        }
        return false
    }
}

// MARK: - Private Helpers

extension IdentityFlowView {
    fileprivate func setUpScollView() {
        let tapGesture = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        tapGesture.delegate = self
        scrollView.addGestureRecognizer(tapGesture)
    }

    @objc func handleTap(_ gestureRecognizer: UITapGestureRecognizer) {
        // Dismiss the keyboard when the scrollView is tapped
        scrollView.endEditing(true)
    }

    fileprivate func installViews() {
        // Install scroll subviews: header + content
        scrollContainerStackView.addArrangedSubview(headerView)
        scrollContainerStackView.addArrangedSubview(insetContentView)
        scrollView.addSubview(scrollContainerStackView)
        scrollContainerStackView.translatesAutoresizingMaskIntoConstraints = false

        // Arrange container stack view: scroll + button
        addAndPinSubview(scrollView)
        addSubview(buttonTopBackgroundView)
        buttonTopBackgroundView.addSubview(buttonTopContentView)

        addSubview(buttonBackgroundView)
        buttonStackView.addArrangedSubview(buttonBottomContentContainer)
        buttonBackgroundView.addAndPinSubviewToSafeArea(buttonStackView)
    }

    fileprivate func installConstraints() {
        buttonBackgroundView.translatesAutoresizingMaskIntoConstraints = false
        buttonTopBackgroundView.translatesAutoresizingMaskIntoConstraints = false
        buttonTopContentView.translatesAutoresizingMaskIntoConstraints = false

        NSLayoutConstraint.activate([
            scrollContainerStackView.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            scrollContainerStackView.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            scrollContainerStackView.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor),
            scrollContainerStackView.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor),

            // Constrain buttonTop top of buttons
            buttonTopBackgroundView.leadingAnchor.constraint(equalTo: leadingAnchor),
            buttonTopBackgroundView.trailingAnchor.constraint(equalTo: trailingAnchor),
            buttonTopBackgroundView.bottomAnchor.constraint(equalTo: buttonBackgroundView.topAnchor),

            buttonTopContentView.centerXAnchor.constraint(equalTo: safeAreaLayoutGuide.centerXAnchor),
            // Limit width without pinning
            buttonTopContentView.widthAnchor.constraint(lessThanOrEqualTo: safeAreaLayoutGuide.widthAnchor, constant: -(Style.buttonInsets.leading + Style.buttonInsets.trailing)),
            buttonTopContentView.topAnchor.constraint(equalTo: buttonTopBackgroundView.topAnchor, constant: Style.buttontopInsets.top),
            buttonTopContentView.bottomAnchor.constraint(equalTo: buttonTopBackgroundView.bottomAnchor, constant: Style.buttontopInsets.bottom),

            // Constrain buttons to bottom
            buttonBackgroundView.leadingAnchor.constraint(equalTo: leadingAnchor),
            buttonBackgroundView.trailingAnchor.constraint(equalTo: trailingAnchor),
            buttonBackgroundView.bottomAnchor.constraint(equalTo: bottomAnchor),

            // Make scroll view's content full-width
            scrollView.contentLayoutGuide.leadingAnchor.constraint(
                equalTo: scrollView.leadingAnchor
            ),
            scrollView.contentLayoutGuide.trailingAnchor.constraint(
                equalTo: scrollView.trailingAnchor
            ),
        ])
    }

    @objc fileprivate func didTapButton(button: Button) {
        buttonTapActions.stp_boundSafeObject(at: button.index)?()
    }
}

// MARK: - Private Helpers: View Configurations

extension IdentityFlowView {
    fileprivate func configureButtons(
        with buttonViewModels: [ViewModel.Button],
        primaryButtonStyle: IdentityVerificationSheet.Configuration.PrimaryButtonStyle,
        secondaryButtonStyle: IdentityVerificationSheet.Configuration.SecondaryButtonStyle
    ) {
        // Configure buttons and tapActions based from models after we ensure
        // there are the right number of buttons
        defer {
            // Configure buttons
            zip(buttonViewModels, buttons).forEach { (viewModel, button) in
                button.configure(
                    with: viewModel,
                    primaryButtonStyle: primaryButtonStyle,
                    secondaryButtonStyle: secondaryButtonStyle
                )
            }

            // Cache tap actions
            buttonTapActions = buttonViewModels.map { $0.didTap }
        }

        // Only rebuild buttons if the number of buttons has changed
        guard buttonViewModels.count != buttons.count else {
            return
        }

        // Remove old buttons and create new ones and add them to the stack view
        buttons.forEach { $0.removeFromSuperview() }
        buttons = buttonViewModels.indices.map { index in
            let button = Button(
                index: index,
                target: self,
                action: #selector(didTapButton(button:))
            )
            // The buttons already sit inside the safe area; a stale inset would push the title off-centre.
            button.insetsLayoutMarginsFromSafeArea = false
            // After the accessory, and before the bottom content.
            buttonStackView.insertArrangedSubview(button, at: index + (buttonTopAccessoryView == nil ? 0 : 1))
            return button
        }
    }

    fileprivate func configureContentView(with contentViewModel: ContentViewModel) {
        guard self.contentViewModel != contentViewModel else {
            // Nothing to do if view hasn't changed
            return
        }

        self.contentViewModel?.view.removeFromSuperview()
        self.contentViewModel = contentViewModel

        insetContentView.addAndPinSubview(
            contentViewModel.view,
            insets: contentViewModel.inset ?? Style.defaultContentViewInsets
        )
    }

    fileprivate func configureHeaderView(with viewModel: HeaderView.ViewModel?) {
        if let headerViewModel = viewModel {
            headerView.configure(with: headerViewModel)
            headerView.isHidden = false
        } else {
            headerView.isHidden = true
        }
    }

    fileprivate func configureButtonTop(with viewModel: HTMLTextView.ViewModel?) throws {
        buttonTopContentView.isHidden = true
        if let viewModel = viewModel {
            do {
                try buttonTopContentView.configure(with: viewModel)
                buttonTopContentView.isHidden = false
            } catch {
                throw error
            }
        }
    }

    fileprivate func configureButtonBottom(with contentView: UIView?) {
        if buttonBottomContentContainer.subviews.first !== contentView {
            buttonBottomContentContainer.subviews.forEach { $0.removeFromSuperview() }

            if let contentView = contentView {
                buttonBottomContentContainer.addSubview(contentView)
                contentView.translatesAutoresizingMaskIntoConstraints = false
                NSLayoutConstraint.activate([
                    contentView.topAnchor.constraint(equalTo: buttonBottomContentContainer.topAnchor),
                    contentView.leadingAnchor.constraint(greaterThanOrEqualTo: buttonBottomContentContainer.leadingAnchor),
                    contentView.trailingAnchor.constraint(lessThanOrEqualTo: buttonBottomContentContainer.trailingAnchor),
                    contentView.centerXAnchor.constraint(equalTo: buttonBottomContentContainer.centerXAnchor),
                    contentView.bottomAnchor.constraint(equalTo: buttonBottomContentContainer.bottomAnchor),
                ])
            }
        }

        buttonBottomContentContainer.isHidden = contentView == nil
        if contentView != nil, let lastButton = buttons.last {
            buttonStackView.setCustomSpacing(Style.buttonBottomSpacing, after: lastButton)
        }
    }

    fileprivate func configureButtonTopAccessory(_ view: UIView?) {
        guard view !== buttonTopAccessoryView else {
            return
        }
        buttonTopAccessoryView?.removeFromSuperview()
        buttonTopAccessoryView = view
        if let view {
            buttonStackView.insertArrangedSubview(view, at: 0)
        }
    }

    static func privacyPolicyLineContentStyle() -> HTMLStyle {
        let boldFont = IdentityUI.preferredFont(forTextStyle: UIFont.TextStyle.caption1, weight: .bold)
        let contentColor = IdentityUI.htmlLineTextColor
        return .init(
            bodyFont: IdentityUI.preferredFont(forTextStyle: UIFont.TextStyle.caption1),
            bodyColor: contentColor,
            h1Font: boldFont,
            h2Font: boldFont,
            h3Font: boldFont,
            h4Font: boldFont,
            h5Font: boldFont,
            h6Font: boldFont,
            isLinkUnderlined: true,
            shouldCenterText: true,
            linkColor: contentColor
        )
    }
}

extension IdentityFlowView.ViewModel {
    init(
        headerViewModel: HeaderView.ViewModel?,
        contentView: UIView,
        buttonText: String,
        state: Button.State = .enabled,
        buttonTopContentViewModel: HTMLTextView.ViewModel? = nil,
        buttonBottomContentView: UIView? = nil,
        didTapButton: @escaping () -> Void
    ) {
        self.init(
            headerViewModel: headerViewModel,
            contentViewModel: .init(view: contentView, inset: nil),
            buttons: [
                .init(
                    text: buttonText,
                    state: state,
                    isPrimary: true,
                    didTap: didTapButton
                ),
            ],
            buttonTopContentViewModel: buttonTopContentViewModel,
            buttonBottomContentView: buttonBottomContentView
        )
    }

    init(
        headerViewModel: HeaderView.ViewModel?,
        contentView: UIView,
        buttons: [Button]
    ) {
        self.init(
            headerViewModel: headerViewModel,
            contentViewModel: .init(view: contentView, inset: nil),
            buttons: buttons
        )
    }
}

extension IdentityFlowView.ViewModel.Button {
    static func continueButton(
        state: State = .enabled,
        didTap: @escaping () -> Void
    ) -> Self {
        return .init(
            text: String.Localized.continue,
            state: state,
            isPrimary: true,
            didTap: didTap
        )
    }
}

extension StripeUICore.Button {
    fileprivate convenience init(
        index: Int,
        target: Any?,
        action: Selector
    ) {
        self.init()
        self.tag = index
        addTarget(target, action: action, for: .touchUpInside)
    }

    fileprivate var index: Int {
        return tag
    }

    fileprivate func configure(
        with viewModel: IdentityFlowView.ViewModel.Button,
        primaryButtonStyle: IdentityVerificationSheet.Configuration.PrimaryButtonStyle,
        secondaryButtonStyle: IdentityVerificationSheet.Configuration.SecondaryButtonStyle
    ) {
        self.title = viewModel.text
        self.configuration = viewModel.configuration
            ?? IdentityFlowView.Style.buttonConfiguration(
                isPrimary: viewModel.isPrimary,
                primaryButtonStyle: primaryButtonStyle,
                secondaryButtonStyle: secondaryButtonStyle
            )
        if viewModel.configuration != nil {
            // Restore the configured corners when reusing a button with a different style.
            #if compiler(>=6.2)
            if #available(iOS 26.0, visionOS 26.0, *) {
                cornerConfiguration = .uniformCorners(radius: .fixed(Double(configuration.cornerRadius)))
            }
            #endif
        } else {
            let minimumHeight: CGFloat?
            switch (viewModel.isPrimary, primaryButtonStyle, secondaryButtonStyle) {
            case (true, .custom(_, _, let height), _), (false, _, .custom(_, _, let height)):
                minimumHeight = height
            default:
                minimumHeight = nil
            }
            applyIdentityButtonShape(minimumHeight: minimumHeight)
        }
        self.isEnabled = viewModel.state == .enabled
        self.isLoading = viewModel.state == .loading
    }

    private func updateMinimumHeightConstraint(to minimumHeight: CGFloat?) {
        let identifier = "IdentityFlowView.minimumButtonHeight"
        constraints.first { $0.identifier == identifier }?.isActive = false

        guard let minimumHeight else {
            return
        }

        let constraint = heightAnchor.constraint(greaterThanOrEqualToConstant: minimumHeight)
        constraint.identifier = identifier
        constraint.isActive = true
    }
}

// MARK: - Button.Configuration
extension StripeUICore.Button {
    func applyIdentityButtonShape(minimumHeight: CGFloat?) {
        updateMinimumHeightConstraint(to: minimumHeight)
        if LiquidGlassDetector.isEnabledInMerchantApp {
            ios26_applyCapsuleCornerConfiguration()
        }
    }
}

extension Button.Configuration {

    static var buttonFont: UIFont {
        return IdentityUI.preferredFont(forTextStyle: .body, weight: .medium)
    }

    /// The default button configuration.
    static func identityPrimary(style: IdentityVerificationSheet.Configuration.PrimaryButtonStyle = .default) -> Self {
        var configuration: Button.Configuration = .primary()
        configuration.font = buttonFont
        configuration.disabledForegroundColor = .systemGray
        if case let .custom(backgroundColor, textColor, _) = style {
            configuration.backgroundColor = backgroundColor
            configuration.foregroundColor = textColor
        }
        return configuration
    }

    /// A less prominent button.
    static func identitySecondary(style: IdentityVerificationSheet.Configuration.SecondaryButtonStyle = .default) -> Self {
        var configuration: Button.Configuration = .secondary()
        configuration.font = buttonFont
        if case let .custom(backgroundColor, textColor, _) = style {
            configuration.backgroundColor = backgroundColor
            configuration.foregroundColor = textColor
            configuration.disabledBackgroundColor = .secondarySystemFill
        }
        return configuration
    }
}
