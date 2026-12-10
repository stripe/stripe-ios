//
//  NativeSheetContainerViewController.swift
//  StripePaymentSheet
//
//  Created by George Birch on 9/30/26.
//  Copyright © 2026 Stripe, Inc. All rights reserved.
//

import SafariServices
@_spi(InternalOnlyAPI) import StripeCore
@_spi(InternalOnlyAPI) import StripePayments
@_spi(InternalOnlyAPI) import StripePaymentsUI
@_spi(InternalOnlyAPI) import StripeUICore
import UIKit

/// A VC containing a content view controller and manages the layout of its SheetNavigationBar.
/// For internal SDK use only
@objc(STP_Internal_NativeSheetContainerViewController)
class NativeSheetContainerViewController: UIViewController, PaymentSheetContainer {

    // Native navigation follows the merchant app's design, independently of the payment form's appearance.
    private let usesLiquidGlass = LiquidGlassDetector.isEnabledInMerchantApp

    var sheetCornerRadius: CGFloat? {
        appearance.sheetCornerRadius
    }

    /// Lets the system's sheet material show when the merchant kept the default background, as Apple recommends for
    /// Liquid Glass sheets. A merchant's own background color still paints the sheet.
    private lazy var usesSystemSheetMaterial: Bool = usesLiquidGlass && appearance.keepsSystemSheetBackground

    private var sheetBackgroundColor: UIColor? {
        usesSystemSheetMaterial ? nil : appearance.colors.background
    }

    /// Content views paint the appearance's background color themselves. Clear those so the sheet material shows
    /// through, while components with their own colors, such as fields and buttons, keep them.
    private func clearContentBackgrounds(in view: UIView) {
        guard usesSystemSheetMaterial else { return }
        if view.backgroundColor === appearance.colors.background {
            view.backgroundColor = .clear
        }
        view.subviews.forEach(clearContentBackgrounds(in:))
    }

    /// Space between the pinned footer and the content above it, and below it while the keyboard shows,
    /// where the sheet's bottom padding would otherwise leave a gap above the keyboard.
    static let pinnedFooterSpacing: CGFloat = 12

    /// UIKit's standard form sheet width.
    static let regularWidthSheetWidth: CGFloat = 540

    /// How much footer growth, such as a decline message, a centered sheet covers with the form's empty bottom
    /// padding before it grows. A taller centered sheet re-centers, which would move the form the buyer is re-reading.
    static let centeredFooterGrowthAllowance: CGFloat = 20

    #if !os(visionOS)
    static let contentDetentIdentifier = UISheetPresentationController.Detent.Identifier(
        "com.stripe.paymentsheet.content"
    )

    // UIKit caps content-sized sheets at the available height; 3DS may request that full height.
    lazy var contentSizedDetent: UISheetPresentationController.Detent = {
        // For iOS 15 devices, we can't set custom detents and instead conservatively use the largest
        guard #available(iOS 16.0, *) else {
            return .large()
        }
        return .custom(identifier: Self.contentDetentIdentifier) { [weak self] context in
            guard let self else {
                return context.maximumDetentValue
            }
            guard !self.contentRequiresFullScreen else {
                return context.maximumDetentValue
            }
            // Since the form may change before a resize starts, we use the last measured height.
            // UIKit adds its own bottom safe area padding, and so we remove that since our content already includes the intended bottom padding.
            let fittedHeight = max(0, self.presentedContentHeight - self.view.safeAreaInsets.bottom)
            return min(fittedHeight, self.maximumHeightClearingSideStatusBar(in: context))
        }
    }()

    // Only the iOS 27.1 SDK reports which edge holds a vertical system bar, so the measurement below is read
    // only where that is available. Declaring it there too keeps older toolchains from seeing it as unused.
    #if compiler(>=6.4.2)
    /// The height of the status bar at the top of a vertical system bar, such as the folded iPhone Duo's side column,
    /// measured on the iPhone Duo's outer display. UIKit reports no frame for it (`statusBarFrame` is a 2 pt strip).
    static let sideColumnStatusBarHeight: CGFloat = 164
    #endif

    /// With vertical system bars and a full-width sheet, the status bar sits beside the sheet's top edge.
    /// Keep a content-sized sheet's top edge below it so the sheet's corner doesn't run into the clock.
    @available(iOS 16.0, *)
    private func maximumHeightClearingSideStatusBar(in context: UISheetPresentationControllerDetentResolutionContext) -> CGFloat {
        #if compiler(>=6.4.2)
        if #available(iOS 27.1, *),
           SheetImplementationResolver.isRequiredForDevice,
           context.containerTraitCollection.verticalBarEdge != .unspecified,
           context.containerTraitCollection.horizontalSizeClass == .compact,
           let window = view.window {
            // Detent values exclude the bottom safe area, which UIKit adds back to the sheet's height.
            let heightBelowStatusBar = window.bounds.height - Self.sideColumnStatusBarHeight - view.safeAreaInsets.bottom
            return max(0, min(context.maximumDetentValue, heightBelowStatusBar))
        }
        #endif
        return context.maximumDetentValue
    }
    #endif

    // MARK: - Views
    /// Holds the content's pinned footer (the primary button) above the keyboard while the form scrolls beneath it.
    private let footerContainerView = UIView()
    private var footerBottomConstraint: NSLayoutConstraint?
    private var footerLeadingConstraint: NSLayoutConstraint?
    /// The footer's one row: the pinned footer, or a spacer without one, then the keyboard's Done button.
    private lazy var footerRow: UIStackView = {
        let row = UIStackView()
        row.axis = .horizontal
        row.alignment = .bottom
        row.spacing = Self.pinnedFooterSpacing
        row.translatesAutoresizingMaskIntoConstraints = false
        return row
    }()
    private let footerSpacer = UIView()
    private var isKeyboardShowing = false {
        didSet {
            guard isKeyboardShowing != oldValue else { return }
            view.setNeedsLayout()
        }
    }
    /// Closes a keyboard that has no return key. Native-sheet fields drop the Done toolbar, so the button sits in
    /// the footer's row beside Pay instead of on a row of its own above the keyboard.
    private lazy var keyboardDoneButton: UIButton = {
        var configuration: UIButton.Configuration
        if #available(iOS 26.0, *) {
            configuration = .prominentGlass()
        } else {
            configuration = .filled()
        }
        configuration.image = UIImage(systemName: "checkmark")
        configuration.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(textStyle: .headline)
        configuration.cornerStyle = .capsule
        let button = UIButton(configuration: configuration, primaryAction: UIAction { [weak self] _ in
            self?.view.endEditing(true)
        })
        button.tintColor = appearance.colors.primary
        button.accessibilityLabel = UIButton.doneButtonTitle
        // The sheet's Edit control also reads "Done", so UI tests need a way to tell them apart.
        button.accessibilityIdentifier = "keyboard_done_button"
        button.isHidden = true
        let size = appearance.primaryButton.height
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: size),
            button.heightAnchor.constraint(equalToConstant: size),
        ])
        return button
    }()
    private var footerTrailingConstraint: NSLayoutConstraint?
    /// The scroll view spans the sheet so the footer's edge effect does too. These keep the content clear of a
    /// vertical system bar, such as the folded iPhone Duo's side column, without safe-area-derived margins, which
    /// loop on that device.
    private var contentLeadingConstraint: NSLayoutConstraint?
    private var contentTrailingConstraint: NSLayoutConstraint?
    private var contentWidthConstraint: NSLayoutConstraint?
    lazy var scrollView: UIScrollView = {
        let scrollView = UIScrollView()
        scrollView.automaticallyAdjustsScrollIndicatorInsets = false
        #if !os(visionOS)
        scrollView.keyboardDismissMode = .onDrag
        #endif
        scrollView.delegate = self
        return scrollView
    }()

    private lazy var contentContainerView: UIStackView = {
        return UIStackView()
    }()

    // Navigation updates this logical stack immediately; native presentation may defer the visible child change.
    private(set) var contentStack: [BottomSheetContentViewController] = []

    /// Content offset of the scroll view as a percentage (0 - 1.0) of the total height.
    var contentOffsetPercentage: CGFloat {
        get {
            // The pinned footer sits in the bottom inset, so the furthest offset includes it.
            let scrollableHeight = scrollView.contentSize.height + scrollView.adjustedContentInset.top + scrollView.adjustedContentInset.bottom - scrollView.bounds.height
            guard scrollableHeight > 0 else { return 0 }
            return (scrollView.contentOffset.y + scrollView.adjustedContentInset.top) / scrollableHeight
        }
        set {
            let maxContentOffset = max(0, scrollView.contentSize.height + scrollView.adjustedContentInset.top + scrollView.adjustedContentInset.bottom - scrollView.bounds.height)
            let newContentOffset = maxContentOffset * newValue - scrollView.adjustedContentInset.top
            scrollView.setContentOffset(CGPoint(x: 0, y: newContentOffset), animated: false)
        }
    }

    private var pendingNativeContentViewController: BottomSheetContentViewController?
    private var pendingNativeContentCompletions: [() -> Void] = []
    private var isWaitingForNativePresentation = false
    private var isUpdatingNativeContent = false

    func setViewControllers(_ viewControllers: [BottomSheetContentViewController]) {
        contentStack = viewControllers
        if let top = viewControllers.first {
            updateContent(to: top)
        }
    }

    func pushContentViewController(_ contentViewController: BottomSheetContentViewController) {
        contentStack.insert(contentViewController, at: 0)
        updateContent(to: contentViewController)
    }

    func popContentViewController(completion: (() -> Void)? = nil) -> BottomSheetContentViewController? {
        guard contentStack.count > 1,
              let toVC = contentStack.stp_boundSafeObject(at: 1)
        else {
            return nil
        }

        let popped = contentStack.remove(at: 0)
        updateContent(to: toVC, completion: completion)
        return popped
    }

    let appearance: PaymentSheet.Appearance
    private let checkoutSessionID: String?

    private var contentViewController: BottomSheetContentViewController

    var contentRequiresFullScreen: Bool {
        return contentViewController.requiresFullScreen
    }

    let didCancelNative3DS2: () -> Void

    func setUserInteractionEnabled(_ enabled: Bool) {
        view.isUserInteractionEnabled = enabled
        // Native controls live in the navigation controller, outside our content view.
        contentViewController.navigationBar.isUserInteractionEnabled = enabled
    }

    required init(
        contentViewController: BottomSheetContentViewController,
        appearance: PaymentSheet.Appearance,
        checkoutSessionID: String? = nil,
        didCancelNative3DS2: @escaping () -> Void
    ) {
        self.contentViewController = contentViewController
        self.appearance = appearance
        self.checkoutSessionID = checkoutSessionID
        self.didCancelNative3DS2 = didCancelNative3DS2
        super.init(nibName: nil, bundle: nil)

        contentStack = [contentViewController]

        addChild(contentViewController)
        contentViewController.didMove(toParent: self)
        contentContainerView.addArrangedSubview(contentViewController.view)
        contentViewController.navigationBar.checkoutSessionID = checkoutSessionID
        contentViewController.navigationBar.systemNavigationItem = navigationItem
        self.view.backgroundColor = sheetBackgroundColor
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - Blur

    // Blur view over sheet
    private lazy var blurView: UIView = {
        return UIView(frame: .zero)
    }()

    private let spinnerSize = CGSize(width: 48, height: 48)
    private lazy var checkProgressView: CheckProgressView = {
        let view = CheckProgressView(frame: CGRect(origin: .zero, size: spinnerSize),
                                                   baseLineWidth: 2.5)
        view.color = UIColor.dynamic(light: .black, dark: .white)
        return view
    }()

    func addBlurEffect(animated: Bool, backgroundColor: UIColor, completion: @escaping () -> Void) {
        if let containingSuperview = self.view {
            [self.blurView].forEach {
                $0.translatesAutoresizingMaskIntoConstraints = false
                containingSuperview.addSubview($0)
            }
            NSLayoutConstraint.activate([
                self.blurView.topAnchor.constraint(equalTo: containingSuperview.topAnchor),
                self.blurView.leadingAnchor.constraint(equalTo: containingSuperview.leadingAnchor),
                self.blurView.trailingAnchor.constraint(equalTo: containingSuperview.trailingAnchor),
                self.blurView.bottomAnchor.constraint(equalTo: containingSuperview.bottomAnchor),
            ])

            [self.checkProgressView].forEach {
                $0.translatesAutoresizingMaskIntoConstraints = false
                self.blurView.addSubview($0)
            }
            NSLayoutConstraint.activate([
                self.checkProgressView.centerXAnchor.constraint(equalTo: self.blurView.centerXAnchor),
                self.checkProgressView.centerYAnchor.constraint(equalTo: self.blurView.centerYAnchor),
                self.checkProgressView.heightAnchor.constraint(equalToConstant: spinnerSize.height),
                self.checkProgressView.widthAnchor.constraint(equalToConstant: spinnerSize.width),
            ])

            UIView.animate(withDuration: PaymentSheetUI.defaultAnimationDuration, animations: {
                self.blurView.backgroundColor = backgroundColor
            }, completion: { _ in
                completion()
            })
        }
    }

    func updateContent(to newContentViewController: BottomSheetContentViewController, completion: (() -> Void)? = nil) {
        // Keep only the latest visual destination, but complete every requested operation.
        pendingNativeContentViewController = newContentViewController
        if let completion {
            pendingNativeContentCompletions.append(completion)
        }
        updateNativeContentIfPossible()
    }

    private func updateNativeContentIfPossible() {
        // Don't update content if:
        //  a) we are already waiting for sheet presentation/dismissal
        //  b) we are already doing a content transition
        //  c) we are out of content updates to perform
        guard !isWaitingForNativePresentation,
              !isUpdatingNativeContent,
              let newContentViewController = pendingNativeContentViewController else {
            return
        }

        // If the sheet is currently being presented or dismissed, we wait until that's done
        if rootParent.isBeingPresented || rootParent.isBeingDismissed, let transitionCoordinator = rootParent.transitionCoordinator {
            isWaitingForNativePresentation = true
            transitionCoordinator.animate(alongsideTransition: nil) { [weak self] _ in
                // UIKit must finish forwarding the parent's appearance callbacks before we change its children.
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.isWaitingForNativePresentation = false
                    self.updateNativeContentIfPossible()
                }
            }
            return
        }

        let completions = pendingNativeContentCompletions
        pendingNativeContentViewController = nil
        pendingNativeContentCompletions = []
        isUpdatingNativeContent = true
        updateDisplayedContent(to: newContentViewController) {
            self.removeUnusedNativeContentViewControllers()
            completions.forEach { $0() }
            self.isUpdatingNativeContent = false
            self.updateNativeContentIfPossible()
        }
    }

    private func removeUnusedNativeContentViewControllers() {
        // Wait until the visual transition finishes before detaching popped or replaced children.
        for child in children where child is BottomSheetContentViewController
            && child !== contentViewController
            && !contentStack.contains(where: { $0 === child }) {
            child.willMove(toParent: nil)
            child.removeFromParent()
        }
    }

    private func updateDisplayedContent(to newContentViewController: BottomSheetContentViewController, completion: (() -> Void)? = nil) {
        guard contentViewController !== newContentViewController else {
            completion?()
            return
        }
        let oldContentViewController = contentViewController
        contentViewController = newContentViewController

        // Take a snapshot of the old content and add it to our container - we'll fade it out
        let oldView = oldContentViewController.view!
        let oldViewImage = oldView.snapshotView(afterScreenUpdates: false) ?? UIView()
        contentContainerView.addSubview(oldViewImage)

        // Remove the old VC
        oldContentViewController.beginAppearanceTransition(false, animated: true)
        oldContentViewController.view.removeFromSuperview()
        oldContentViewController.endAppearanceTransition()

        // Add the new VC
        newContentViewController.beginAppearanceTransition(true, animated: true)
        // When your custom container calls the addChild(_:) method, it automatically calls the willMove(toParent:) method of the view controller to be added as a child before adding it.
        addChild(newContentViewController)
        contentContainerView.addArrangedSubview(self.contentViewController.view)
        updatePinnedFooter()
        clearContentBackgrounds(in: newContentViewController.view)

        contentContainerView.layoutIfNeeded()
        scrollView.layoutIfNeeded()
        scrollView.updateConstraintsIfNeeded()
        oldContentViewController.navigationBar.removeFromSuperview()
        oldContentViewController.navigationBar.systemNavigationItem = nil
        newContentViewController.navigationBar.checkoutSessionID = checkoutSessionID
        newContentViewController.navigationBar.systemNavigationItem = navigationItem
        newContentViewController.view.alpha = 0

        let transitionCompletion: (Bool) -> Void = { _ in
            // If you are implementing your own container view controller, it must call the didMove(toParent:) method of the child view controller after the transition to the new controller is complete or, if there is no transition, immediately after calling the addChild(_:) method.
            newContentViewController.didMove(toParent: self)
            newContentViewController.endAppearanceTransition()

            // Remove the old content snapshot
            oldViewImage.removeFromSuperview()

            // Inform accessibility
            UIAccessibility.post(notification: .screenChanged, argument: newContentViewController.view)
            completion?()
        }

        invalidateContentDetent()
        UIView.animate(withDuration: 0.2, animations: {
            oldViewImage.alpha = 0
            newContentViewController.view.alpha = 1
        }, completion: transitionCompletion)
    }

    func startSpinner() {
        self.checkProgressView.beginProgress()
    }

    func transitionSpinnerToComplete(animated: Bool, completion: @escaping () -> Void) {
        self.checkProgressView.completeProgress(completion: {
            completion()
        })
    }

    func removeBlurEffect(animated: Bool, completion: (() -> Void)? = nil) {
        if self.blurView.superview != nil {
            self.blurView.translatesAutoresizingMaskIntoConstraints = true
            self.blurView.removeConstraints(self.blurView.constraints)

            if checkProgressView.superview != nil {
                self.checkProgressView.translatesAutoresizingMaskIntoConstraints = true
                self.checkProgressView.removeConstraints(self.checkProgressView.constraints)
            }

            UIView.animate(withDuration: PaymentSheetUI.defaultAnimationDuration, animations: {
                self.blurView.backgroundColor = .clear
            }, completion: { _ in
                self.blurView.removeFromSuperview()
                if let completion {
                    completion()
                }
            })
        } else {
            if let completion {
                completion()
            }
        }
    }

    // MARK: -
    private var scrollViewHeightConstraint: NSLayoutConstraint?
    private var keyboardAvoidanceConstraint: NSLayoutConstraint?
    private var contentSizeObservation: NSKeyValueObservation?

    private var lastFittedContentHeight: CGFloat = 0 {
        didSet {
            coveredFooterGrowth = isCenteredSheet ? min(centeredFooterGrowth, Self.centeredFooterGrowthAllowance) : 0
            updateCenteredSheetSize()
        }
    }

    /// Footer growth that a centered sheet covers with the form's bottom padding instead of growing.
    private var coveredFooterGrowth: CGFloat = 0

    /// The height the sheet presents at.
    private var presentedContentHeight: CGFloat {
        return lastFittedContentHeight - coveredFooterGrowth
    }

    /// A centered sheet on a wide display sizes itself from its preferred content size rather than its detents.
    /// Compact widths keep the content-sized detent, so leave their preferred size alone to avoid extra presentation updates.
    private func updateCenteredSheetSize() {
        guard let navigationController, isCenteredSheet else {
            return
        }
        let size = CGSize(width: Self.regularWidthSheetWidth, height: centeredSheetHeight)
        if navigationController.preferredContentSize != size {
            navigationController.preferredContentSize = size
        }
    }

    /// Content that asks for the full screen, the 3DS2 challenge, pins its own view to its host's edges and so
    /// reports no height to fit. The content detent answers `maximumDetentValue` for it, but a centered sheet is
    /// sized by its preferred content size instead and needs the same answer, or the challenge keeps the height of
    /// the screen it replaced and clips.
    private var centeredSheetHeight: CGFloat {
        guard contentRequiresFullScreen else {
            return presentedContentHeight
        }
        // UIKit caps the sheet at the room its container leaves, so asking for the container's height asks for all of it.
        let availableHeight = rootParent.presentationController?.containerView?.bounds.height
            ?? view.window?.bounds.height
            ?? 0
        return max(presentedContentHeight, availableHeight)
    }

    private var isCenteredSheet: Bool {
        guard let navigationController else { return false }
        return (navigationController.presentingViewController ?? navigationController).traitCollection.horizontalSizeClass == .regular
    }

    /// The footer row's smallest height so far, with no message above Pay.
    private var restingFooterRowHeight: CGFloat?

    /// How much taller the footer row is than at rest.
    private var centeredFooterGrowth: CGFloat {
        guard footerRow.superview != nil, footerRow.bounds.width > 0 else { return 0 }
        let height = footerRow.systemLayoutSizeFitting(
            CGSize(width: footerRow.bounds.width, height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel
        ).height
        let restingHeight = min(restingFooterRowHeight ?? height, height)
        restingFooterRowHeight = restingHeight
        return height - restingHeight
    }

    public override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if previousTraitCollection?.horizontalSizeClass != traitCollection.horizontalSizeClass {
            updateCenteredSheetSize()
        }
    }
    private var hasScheduledDetentInvalidation = false
    private var isWaitingForDetentTransition = false

    /// Natural form and navigation height, also used to premeasure animated visibility changes.
    private var fittedContentHeight: CGFloat {
        // A vertical system bar narrows the usable content width, which can increase wrapped content height.
        // Use the scroll view hasn't laid out yet, estimate the width by subtracting the insets from the sheet width.
        let width = scrollView.bounds.width > 0
            ? scrollView.bounds.width
            : view.bounds.inset(by: view.safeAreaInsets).width
        // Handle case where initial layout hasn't happened yet.
        guard width > 0 else {
            return 0
        }
        let fittingSize = CGSize(width: width, height: UIView.layoutFittingCompressedSize.height)

        // Calculate the height of the native navigation bar
        let navigationBarHeight: CGFloat
        if let navigationController {
            if view.window != nil {
                // Only include space above the content. A vertical bar (iPhone Duo) consumes width, not height.
                let contentTop = view.convert(CGPoint(x: 0, y: view.safeAreaInsets.top), to: navigationController.view).y
                navigationBarHeight = max(0, contentTop - navigationController.view.safeAreaInsets.top)
            } else {
                // Use sizeThatFits to estimate if presentation hasn't happened yet.
                navigationBarHeight = navigationController.navigationBar.sizeThatFits(fittingSize).height
            }
        } else {
            navigationBarHeight = 0
        }
        let contentHeight = contentContainerView.systemLayoutSizeFitting(
            fittingSize,
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel
        ).height
        let footerHeight = footerContainerView.subviews.isEmpty ? 0 : footerContainerView.systemLayoutSizeFitting(
            fittingSize,
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel
        ).height
        return navigationBarHeight + contentHeight + footerHeight
    }

    @objc private func keyboardWillShow() {
        isKeyboardShowing = true
    }

    @objc private func keyboardWillHide() {
        isKeyboardShowing = false
    }

    @objc private func editingFieldDidChange() {
        view.setNeedsLayout()
    }

    /// The pinned footer covers the bottom of the scroll view, so keep the field being edited visible above it.
    @objc private func keyboardDidShow() {
        guard !footerContainerView.subviews.isEmpty,
              let field = view.firstResponder(),
              field.isDescendant(of: scrollView) else {
            return
        }
        // Only scroll when the footer actually covers the field; a small nudge would fade the content under the title.
        let fieldFrame = field.convert(field.bounds, to: scrollView)
        let visibleBottom = scrollView.contentOffset.y + scrollView.bounds.height - scrollView.adjustedContentInset.bottom
        guard fieldFrame.maxY > visibleBottom else {
            return
        }
        scrollView.scrollRectToVisible(fieldFrame.insetBy(dx: 0, dy: -Self.pinnedFooterSpacing), animated: true)
    }

    /// Whether the field being edited has a keyboard with no return key and no toolbar of its own to close it.
    private var keyboardNeedsDoneButton: Bool {
        // A centered sheet moves above the keyboard, so the keyboard layout guide can't tell whether one is up.
        // On iOS 26 the first responder is the text field's internal editor view, so look for the field around it.
        var responder = view.firstResponder()
        while let candidate = responder, !(candidate is UITextField) {
            responder = candidate.superview
        }
        guard isKeyboardShowing, let field = responder as? UITextField else {
            return false
        }
        return field.inputAccessoryView == nil && !field.keyboardType.hasReturnKey
    }

    /// Lays out the footer's row: the displayed content's pinned footer and, while a keyboard without a return key
    /// is up, the Done button. With neither, the footer collapses.
    private func updatePinnedFooter() {
        let footer = contentViewController.pinnedFooterView
        let showsDoneButton = keyboardNeedsDoneButton
        let leadingView = footer ?? footerSpacer
        if footerRow.arrangedSubviews.first !== leadingView {
            footerRow.arrangedSubviews.forEach { $0.removeFromSuperview() }
            leadingView.translatesAutoresizingMaskIntoConstraints = false
            footerRow.addArrangedSubview(leadingView)
            footerRow.addArrangedSubview(keyboardDoneButton)
        }
        keyboardDoneButton.setHiddenIfNecessary(!showsDoneButton)

        let wantsRow = footer != nil || showsDoneButton
        guard wantsRow != (footerRow.superview === footerContainerView) else { return }
        guard wantsRow else {
            footerRow.removeFromSuperview()
            return
        }
        footerContainerView.addSubview(footerRow)
        let insets = appearance.formInsets
        let sideInsets = sideBarInsets
        let leading = footerRow.leadingAnchor.constraint(equalTo: footerContainerView.leadingAnchor, constant: insets.leading + sideInsets.leading)
        let trailing = footerRow.trailingAnchor.constraint(equalTo: footerContainerView.trailingAnchor, constant: -(insets.trailing + sideInsets.trailing))
        let bottom = footerRow.bottomAnchor.constraint(equalTo: footerContainerView.bottomAnchor, constant: -insets.bottom)
        footerLeadingConstraint = leading
        footerTrailingConstraint = trailing
        footerBottomConstraint = bottom
        NSLayoutConstraint.activate([
            leading,
            trailing,
            bottom,
            footerRow.topAnchor.constraint(equalTo: footerContainerView.topAnchor, constant: Self.pinnedFooterSpacing),
        ])
    }

    func prepareForPresentation(in availableWidth: CGFloat) {
        // Resolve an initial height before UIKit asks the custom detent for its first value.
        view.bounds.size.width = availableWidth
        view.setNeedsLayout()
        view.layoutIfNeeded()
        lastFittedContentHeight = fittedContentHeight
    }

    /// Measures a visibility change without leaving the sheet in its destination layout.
    func fittedContentHeight(with subview: UIView, isHidden: Bool) -> CGFloat? {
        guard let view = viewIfLoaded, view.window != nil, subview.isDescendant(of: view) else {
            return nil
        }

        var targetHeight: CGFloat?
        // Animated stack visibility keeps its old fitting height until the animation block finishes.
        // Measure the destination first, then restore the starting layout before animating either view.
        UIView.performWithoutAnimation {
            let wasHidden = subview.isHidden
            let contentOffset = scrollView.contentOffset
            defer {
                subview.setHiddenIfNecessary(wasHidden)
                view.setNeedsLayout()
                view.layoutIfNeeded()
                // Measuring shorter content can clamp the scroll offset; preserve the starting position too.
                scrollView.contentOffset = contentOffset
            }
            subview.setHiddenIfNecessary(isHidden)
            view.setNeedsLayout()
            view.layoutIfNeeded()
            targetHeight = fittedContentHeight
        }
        return targetHeight
    }

    func invalidateContentDetent() {
        invalidateContentDetent(to: fittedContentHeight)
    }

    /// Resizes to a destination measured before UIKit defers an animated stack's constraint updates.
    func invalidateContentDetent(to fittedContentHeight: CGFloat) {
        #if !os(visionOS)
        guard #available(iOS 16.0, *) else {
            return
        }
        guard viewIfLoaded?.window != nil else {
            // If the sheet is offscreen, we should just set the height and not perform an animation
            lastFittedContentHeight = fittedContentHeight
            return
        }

        // Prevent multiple animations from happening (for example if this was called repeatedly during presentation or dismissal)
        guard !isWaitingForDetentTransition else {
            return
        }

        if rootParent.isBeingPresented {
            // UIKit establishes the native header's height and safe areas as presentation starts.
            // Refresh the initial estimate now so the sheet opens at its final height instead of
            // waiting until presentation completes and starting a second resize animation.
            lastFittedContentHeight = fittedContentHeight
            rootParent.sheetPresentationController?.invalidateDetents()
            return
        }

        // Wait until UIKit finishes dismissing before starting another height animation.
        if rootParent.isBeingDismissed {
            guard let transitionCoordinator = rootParent.transitionCoordinator else { return }
            // Set `isWaitingForDetentTransition` to true if animation work successfully starts
            isWaitingForDetentTransition = transitionCoordinator.animate(alongsideTransition: nil) { [weak self] _ in
                // UIKit must clear the parent's transition state before we start another sheet animation.
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.isWaitingForDetentTransition = false
                    self.invalidateContentDetent()
                }
            }
            return
        }

        if UIView.inheritedAnimationDuration > 0 {
            // A premeasured form change can resize the sheet using the form's own spring timing.
            lastFittedContentHeight = fittedContentHeight
            rootParent.sheetPresentationController?.invalidateDetents()
            rootParent.presentationController?.containerView?.layoutIfNeeded()
            return
        }
        // UISheetPresentationController.animateChanges(_:) can cause an infinite layout loop
        // when resizing scrollable content on an iPhone Duo with its screen open.
        // Use the Stripe version instead
        animateHeightChange(forceAnimation: true) {
            self.lastFittedContentHeight = fittedContentHeight
            self.rootParent.sheetPresentationController?.invalidateDetents()
        }
        #endif
    }

    /// :nodoc:
    public override func viewDidLoad() {
        super.viewDidLoad()

        view.addSubview(scrollView)
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        // Content view controllers already constrain their contents against the safe area.
        scrollView.contentInsetAdjustmentBehavior = .never
        // Existing form padding extends to the sheet's bottom; only a visible keyboard should shorten it.
        // TODO: When we drop iOS 16 support, set keyboardLayoutGuide.usesBottomSafeArea = false here.
        // The hidden keyboard guide will then reach the view's bottom without the constraint adjustment below.
        // The footer (empty unless the content pins one) rides on the scroll view's bottom edge, which follows the keyboard.
        // Content scrolls beneath it, inset by its height.
        footerContainerView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(footerContainerView)
        // Without pinned content, the footer collapses.
        let emptyFooterHeight = footerContainerView.heightAnchor.constraint(equalToConstant: 0)
        emptyFooterHeight.priority = .fittingSizeLevel
        emptyFooterHeight.isActive = true
        let bottomAnchor = scrollView.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor)
        bottomAnchor.priority = .defaultLow
        keyboardAvoidanceConstraint = bottomAnchor

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: usesLiquidGlass ? view.topAnchor : view.safeAreaLayoutGuide.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            footerContainerView.bottomAnchor.constraint(equalTo: scrollView.bottomAnchor),
            footerContainerView.leadingAnchor.constraint(equalTo: scrollView.leadingAnchor),
            footerContainerView.trailingAnchor.constraint(equalTo: scrollView.trailingAnchor),
            bottomAnchor,
        ])
        if #available(iOS 26.0, *) {
            // Blur the form where it scrolls under the footer, matching the system's bars.
            let edgeInteraction = UIScrollEdgeElementContainerInteraction()
            edgeInteraction.scrollView = scrollView
            edgeInteraction.edge = .bottom
            footerContainerView.addInteraction(edgeInteraction)
            // The hard style, which Apple recommends where pinned text needs legibility: the soft fade leaves a
            // decline message over readable form text.
            scrollView.bottomEdgeEffect.style = .hard
            // Left automatic, the top edge resolves to the hard style here, which draws a hairline under the title.
            scrollView.topEdgeEffect.style = .soft
        } else {
            footerContainerView.backgroundColor = appearance.colors.background
        }
        updatePinnedFooter()
        clearContentBackgrounds(in: contentContainerView)

        contentContainerView.translatesAutoresizingMaskIntoConstraints = false
        contentContainerView.directionalLayoutMargins = appearance.formInsets
        scrollView.addSubview(contentContainerView)

        let contentLeading = contentContainerView.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor)
        let contentTrailing = contentContainerView.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor)
        let contentWidth = contentContainerView.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor)
        contentLeadingConstraint = contentLeading
        contentTrailingConstraint = contentTrailing
        contentWidthConstraint = contentWidth

        // Prefer the content's natural height while allowing UIKit to cap the sheet at the available height.
        let scrollViewHeightConstraint = scrollView.heightAnchor.constraint(equalTo: scrollView.contentLayoutGuide.heightAnchor)
        scrollViewHeightConstraint.priority = .fittingSizeLevel
        self.scrollViewHeightConstraint = scrollViewHeightConstraint

        NSLayoutConstraint.activate([
            contentLeading,
            contentTrailing,
            contentContainerView.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            contentContainerView.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            contentWidth,
            scrollViewHeightConstraint,
        ])

        // Nested stacks can change the scroll content's height without laying out this controller's view.
        // Request a parent layout so those changes use the same coalesced detent update as other layouts.
        contentSizeObservation = scrollView.observe(\.contentSize, options: [.old, .new]) { [weak self] _, change in
            guard change.oldValue?.height != change.newValue?.height else { return }
            self?.view.setNeedsLayout()
        }

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(keyboardDidShow),
            name: UIResponder.keyboardDidShowNotification,
            object: nil
        )

        NotificationCenter.default.addObserver(self, selector: #selector(keyboardWillShow), name: UIResponder.keyboardWillShowNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardWillHide), name: UIResponder.keyboardWillHideNotification, object: nil)
        // Moving between fields can swap keyboards without showing or hiding one, so re-check the Done button.
        for name in [UITextField.textDidBeginEditingNotification, UITextField.textDidEndEditingNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(editingFieldDidChange), name: name, object: nil)
        }

        let hideKeyboardGesture = UITapGestureRecognizer(target: self, action: #selector(didTapAnywhere))
        hideKeyboardGesture.cancelsTouchesInView = false
        hideKeyboardGesture.delegate = self
        view.addGestureRecognizer(hideKeyboardGesture)
    }

    /// The sheet's horizontal safe-area insets, which are nonzero beside a vertical system bar.
    private var sideBarInsets: NSDirectionalEdgeInsets {
        let insets = view.safeAreaInsets
        let isRightToLeft = view.effectiveUserInterfaceLayoutDirection == .rightToLeft
        return NSDirectionalEdgeInsets(
            top: 0,
            leading: isRightToLeft ? insets.right : insets.left,
            bottom: 0,
            trailing: isRightToLeft ? insets.left : insets.right
        )
    }

    private func updateSideBarInsets() {
        let sideInsets = sideBarInsets
        guard contentLeadingConstraint?.constant != sideInsets.leading
            || contentTrailingConstraint?.constant != -sideInsets.trailing else { return }
        contentLeadingConstraint?.constant = sideInsets.leading
        contentTrailingConstraint?.constant = -sideInsets.trailing
        contentWidthConstraint?.constant = -(sideInsets.leading + sideInsets.trailing)
        let formInsets = appearance.formInsets
        footerLeadingConstraint?.constant = formInsets.leading + sideInsets.leading
        footerTrailingConstraint?.constant = -(formInsets.trailing + sideInsets.trailing)
        scrollView.verticalScrollIndicatorInsets.right = view.safeAreaInsets.right
        scrollView.verticalScrollIndicatorInsets.left = view.safeAreaInsets.left
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()

        if usesLiquidGlass, scrollView.contentInset.top != view.safeAreaInsets.top {
            // Reserve space for the native controls at rest while letting content scroll behind them.
            // Adjust only the top inset: the forms already include their bottom safe-area padding.
            let insetChange = view.safeAreaInsets.top - scrollView.contentInset.top
            let contentOffset = scrollView.contentOffset
            scrollView.contentInset.top = view.safeAreaInsets.top
            scrollViewHeightConstraint?.constant = view.safeAreaInsets.top + scrollView.contentInset.bottom
            scrollView.contentOffset = CGPoint(x: contentOffset.x, y: contentOffset.y - insetChange)
        }
        updateNavigationBarShadow()
        updateSideBarInsets()
        updatePinnedFooter()

        clearContentBackgrounds(in: contentContainerView)

        let footerHeight = footerContainerView.subviews.isEmpty ? 0 : footerContainerView.bounds.height
        if scrollView.contentInset.bottom != footerHeight {
            scrollView.contentInset.bottom = footerHeight
            scrollView.verticalScrollIndicatorInsets.bottom = footerHeight
            scrollViewHeightConstraint?.constant = scrollView.contentInset.top + footerHeight
        }

        // The keyboard guide reserves the bottom safe area by default, even with the keyboard hidden.
        // TODO: When we drop iOS 16 support, remove this compensation after setting usesBottomSafeArea = false.
        let keyboardHeight = view.keyboardLayoutGuide.layoutFrame.height
        // The guide includes the keyboard's Done toolbar. Its button is opaque, so content stays above it.
        let bottomInset = keyboardHeight <= view.safeAreaInsets.bottom
            ? view.safeAreaInsets.bottom : 0
        let footerBottomPadding: CGFloat
        if isCenteredSheet, !isKeyboardShowing {
            // A centered sheet floats with no bottom safe area. Inset Pay from the bottom edge as from the sides,
            // so its corners nest in the sheet's.
            footerBottomPadding = appearance.formInsets.leading
        } else {
            footerBottomPadding = keyboardHeight > view.safeAreaInsets.bottom ? Self.pinnedFooterSpacing : appearance.formInsets.bottom
        }
        if footerBottomConstraint?.constant != -footerBottomPadding {
            footerBottomConstraint?.constant = -footerBottomPadding
        }
        if keyboardAvoidanceConstraint?.constant != bottomInset {
            keyboardAvoidanceConstraint?.constant = bottomInset
            view.layoutIfNeeded()
        }

        let fittedContentHeight = fittedContentHeight
        // Don't perform a layout update if:
        //  a) The sheet is off screen
        //  b) There is only a small difference in height (this can cause infinite loops)
        //  c) There is already a schedule animation
        guard view.window != nil,
              abs(fittedContentHeight - lastFittedContentHeight) > 0.5,
              !hasScheduledDetentInvalidation else {
            return
        }

        if rootParent.isBeingPresented {
            // Resolve the actual header layout before UIKit captures the opening animation's height.
            // Queuing this correction would animate from the shorter offscreen estimate.
            invalidateContentDetent()
            return
        }

        // Coalesce layout-driven changes and invalidate after the current layout pass completes.
        hasScheduledDetentInvalidation = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.hasScheduledDetentInvalidation = false
            // An explicit content update may already have resized the sheet in its own animation.
            guard abs(self.fittedContentHeight - self.lastFittedContentHeight) > 0.5 else { return }
            self.invalidateContentDetent()
        }
    }

    func didTapOrSwipeToDismiss() {
        // Capture the dismissed screen's policy before its callback can replace the content.
        let shouldLogPaymentSheetAnalyticsOnDismissal = contentViewController.navigationBar.shouldLogPaymentSheetAnalyticsOnDismissal
        contentViewController.didTapOrSwipeToDismiss()
        if shouldLogPaymentSheetAnalyticsOnDismissal {
            STPAnalyticsClient.sharedClient.logPaymentSheetEvent(event: .paymentSheetDismissed, checkoutSessionID: checkoutSessionID)
        }
    }

    private func updateNavigationBarShadow() {
        guard !usesLiquidGlass, let navigationBar = navigationController?.navigationBar else { return }
        // Match the legacy header's soft shadow without drawing a permanent separator.
        navigationBar.layer.shadowPath = CGPath(rect: navigationBar.bounds, transform: nil)
        navigationBar.layer.shadowColor = UIColor.black.cgColor
        navigationBar.layer.shadowOffset = CGSize(width: 0, height: 2)
        navigationBar.layer.shadowOpacity = scrollView.contentOffset.y > 0 ? 0.1 : 0
    }
}

// MARK: - Presentation

extension NativeSheetContainerViewController {

    func present(from presentingViewController: UIViewController, completion: (() -> Void)?) {
        #if !os(visionOS)
        // UIKit adapts navigation items into the appropriate horizontal or vertical system bar.
        let navigationController = navigationController ?? UINavigationController(rootViewController: self)
        // Resolve semantic colors so UIKit doesn't blend the sheet background with its material.
        // Keep the provider dynamic so the header and form still update together in light and dark mode.
        if let backgroundColor = sheetBackgroundColor {
            navigationController.view.backgroundColor = UIColor { traits in
                backgroundColor.resolvedColor(with: traits)
            }
        }
        navigationController.modalPresentationStyle = .automatic
        // Dismissal is handled by the sheet's explicit controls rather than UIKit's interactive gestures.
        navigationController.isModalInPresentation = true
        navigationController.modalPresentationCapturesStatusBarAppearance = true
        navigationController.overrideUserInterfaceStyle = overrideUserInterfaceStyle
        navigationController.navigationBar.tintColor = appearance.colors.icon
        navigationController.navigationBar.isTranslucent = usesLiquidGlass

        let barAppearance = UINavigationBarAppearance()
        if usesLiquidGlass {
            // UIKit provides the glass controls and scroll-edge effect over the transparent header.
            barAppearance.configureWithTransparentBackground()
        } else {
            barAppearance.configureWithOpaqueBackground()
            barAppearance.backgroundColor = appearance.colors.background
            barAppearance.shadowColor = .clear
        }
        barAppearance.titleTextAttributes = [
            .font: appearance.scaledFont(
                for: appearance.font.base.medium,
                style: .headline,
                maximumPointSize: 20
            ),
            .foregroundColor: appearance.colors.text,
        ]
        navigationController.navigationBar.standardAppearance = barAppearance
        navigationController.navigationBar.compactAppearance = barAppearance
        navigationController.navigationBar.scrollEdgeAppearance = barAppearance
        navigationController.navigationBar.compactScrollEdgeAppearance = barAppearance

        if let sheetPresentationController = navigationController.sheetPresentationController {
            if #available(iOS 16.0, *) {
                let presentingWidth = presentingViewController.view.bounds.width
                prepareForPresentation(
                    in: presentingViewController.traitCollection.horizontalSizeClass == .regular
                        ? min(presentingWidth, Self.regularWidthSheetWidth) : presentingWidth
                )
                sheetPresentationController.detents = [contentSizedDetent]
                sheetPresentationController.selectedDetentIdentifier = Self.contentDetentIdentifier
            } else {
                sheetPresentationController.detents = [.large()]
                sheetPresentationController.selectedDetentIdentifier = .large
            }
            // Duo's full-height sheets can meet the screen's rounded corners. Let UIKit adapt
            // their radius to the display instead of forcing the form's smaller corner radius.
            sheetPresentationController.preferredCornerRadius = SheetImplementationResolver.isRequiredForDevice ? nil : sheetCornerRadius
            // On wide displays, such as the unfolded iPhone Duo, center the sheet at form-sheet width instead of spanning
            // the display. UIKit ignores the preferred width in compact width, so folding restores the full-width sheet.
            sheetPresentationController.widthFollowsPreferredContentSizeWhenEdgeAttached = true
            #if compiler(>=6.4)
            if #available(iOS 27.0, *) {
                sheetPresentationController.preferredPlacement = .center
            }
            #endif
            sheetPresentationController.prefersGrabberVisible = false
            sheetPresentationController.prefersScrollingExpandsWhenScrolledToEdge = false
        }
        navigationController.presentationController?.delegate = self

        presentingViewController.viewIfLoaded?.endEditing(true)
        presentingViewController.present(navigationController, animated: true, completion: completion)
        #endif
    }
}

extension NativeSheetContainerViewController: UIAdaptivePresentationControllerDelegate {

    func presentationControllerShouldDismiss(_ presentationController: UIPresentationController) -> Bool {
        // Also prevent UIKit's outside-tap dismissal when the presentation adapts to a form sheet.
        return false
    }
}

// MARK: - UIScrollViewDelegate
extension NativeSheetContainerViewController: UIScrollViewDelegate {
    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        updateNavigationBarShadow()
    }
}

// MARK: - PaymentSheetAuthenticationContext
extension NativeSheetContainerViewController: PaymentSheetAuthenticationContext {

    func authenticationPresentingViewController() -> UIViewController {
        return findTopMostPresentedViewController()
    }

    func configureSafariViewController(_ viewController: SFSafariViewController) {
        // Change to a from bottom modal presentation. This also avoids a bug where the contents is squished when returning
        viewController.modalPresentationStyle = .overFullScreen
    }

    func authenticationContextWillDismiss(_ viewController: UIViewController) {
        view.setNeedsLayout()
    }

    // TODO: Remove these three methods! BottomSheetVC shouldn't be aware of any of these specific VCs; it should expose generic present/dismiss methods
    func present(
        _ authenticationViewController: UIViewController, completion: @escaping () -> Void
    ) {
        let threeDS2ViewController = BottomSheet3DS2ViewController(
            challengeViewController: authenticationViewController, appearance: appearance)
        threeDS2ViewController.delegate = self
        pushContentViewController(threeDS2ViewController)
        // Remove a blur effect, if any
        self.removeBlurEffect(animated: true, completion: completion)
    }

    func presentPollingVCForAction(action: STPPaymentHandlerActionParams, type: STPPaymentMethodType, safariViewController: SFSafariViewController?) {
        let pollingVC = PollingViewController(currentAction: action, viewModel: PollingViewModel(paymentMethodType: type),
                                                      appearance: self.appearance, safariViewController: safariViewController)
        pushContentViewController(pollingVC)
    }

    func dismiss(_ authenticationViewController: UIViewController, completion: (() -> Void)?) {
        guard contentStack.first is BottomSheet3DS2ViewController || contentStack.first is PollingViewController else {
            assertionFailure("Dismiss called, but it will do nothing!")
            return
        }
        _ = popContentViewController(completion: completion)
    }
}

// MARK: - UIGestureRecognizerDelegate
extension NativeSheetContainerViewController: UIGestureRecognizerDelegate {
    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        return true
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch)
        -> Bool
    {
        // I can't find another way to allow custom UIControl subclasses to receive touches
        return !(touch.view is UIControl)
    }

    @objc func didTapAnywhere() {
        view.endEditing(false)
    }
}

// MARK: - BottomSheet3DS2ViewControllerDelegate
extension NativeSheetContainerViewController: BottomSheet3DS2ViewControllerDelegate {
    func bottomSheet3DS2ViewControllerDidCancel(
        _ bottomSheet3DS2ViewController: BottomSheet3DS2ViewController
    ) {
        didCancelNative3DS2()
    }
}
