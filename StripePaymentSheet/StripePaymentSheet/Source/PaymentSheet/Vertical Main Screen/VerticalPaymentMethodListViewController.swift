//
//  VerticalPaymentMethodListViewController.swift
//  StripePaymentSheet
//
//  Created by Yuki Tokuhiro on 5/20/24.
//

@_spi(InternalOnlyAPI) import StripeCore
@_spi(InternalOnlyAPI) import StripePayments
@_spi(InternalOnlyAPI) import StripeUICore
import UIKit

// MARK: - VerticalPaymentMethodListViewController
/// A simple container VC for the VerticalPaymentMethodListView, which displays payment options in a vertical list.
class VerticalPaymentMethodListViewController: UIViewController {
    /// Returns the number of row buttons in the vertical list
    var rowCount: Int {
        return rowButtons.count
    }
    var rowButtons: [RowButton] {
        return stackView.arrangedSubviews.compactMap { $0 as? RowButton }
    }
    private var linkRowButton: RowButton? {
        rowButtons.first(where: { $0.type == .link })
    }
    private(set) var currentSelection: RowButtonType?
    let stackView = UIStackView()
    let appearance: PaymentSheet.Appearance
    let currency: String?
    private(set) var incentive: PaymentMethodIncentive?
    weak var delegate: VerticalPaymentMethodListViewControllerDelegate?

    // Properties moved from initializer captures
    private var overrideHeaderView: UIView?
    /// False when the sheet's navigation bar shows this screen's title, so the list doesn't repeat it.
    private let showsTitle: Bool
    private var savedPaymentMethods: [STPPaymentMethod]
    private var initialSelection: RowButtonType?
    private var savedPaymentMethodAccessoryType: RowButton.RightAccessoryButton.AccessoryType?
    private var shouldShowApplePay: Bool
    private var shouldShowLink: Bool
    private var linkBrand: LinkBrand
    private let linkBrandProvider: () -> LinkBrand
    private var paymentMethodTypes: [PaymentSheet.PaymentMethodType]
    private let paymentMethodMessagingPromotionsHelper: PaymentMethodMessagingPromotionsHelper?
    private let featuredInstitutionsLoader: FeaturedInstitutionsLoader?

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func clearSelection() {
        currentSelection = nil
        initialSelection = nil
        refreshContent()
    }

    init(
        initialSelection: RowButtonType?,
        savedPaymentMethods: [STPPaymentMethod],
        paymentMethodTypes: [PaymentSheet.PaymentMethodType],
        shouldShowApplePay: Bool,
        shouldShowLink: Bool,
        linkBrand: LinkBrand = .link,
        linkBrandProvider: (() -> LinkBrand)? = nil,
        savedPaymentMethodAccessoryType: RowButton.RightAccessoryButton.AccessoryType?,
        overrideHeaderView: UIView?,
        showsTitle: Bool = true,
        appearance: PaymentSheet.Appearance,
        currency: String?,
        amount: Int?,
        incentive: PaymentMethodIncentive?,
        paymentMethodMessagingPromotionsHelper: PaymentMethodMessagingPromotionsHelper? = nil,
        featuredInstitutionsLoader: FeaturedInstitutionsLoader? = nil,
        delegate: VerticalPaymentMethodListViewControllerDelegate
    ) {
        self.appearance = appearance
        self.currency = currency
        self.incentive = incentive
        self.delegate = delegate
        self.overrideHeaderView = overrideHeaderView
        self.showsTitle = showsTitle
        self.savedPaymentMethods = savedPaymentMethods
        self.initialSelection = initialSelection
        self.savedPaymentMethodAccessoryType = savedPaymentMethodAccessoryType
        self.shouldShowApplePay = shouldShowApplePay
        self.shouldShowLink = shouldShowLink
        self.linkBrand = linkBrand
        self.linkBrandProvider = linkBrandProvider ?? { linkBrand }
        self.paymentMethodTypes = paymentMethodTypes
        self.paymentMethodMessagingPromotionsHelper = paymentMethodMessagingPromotionsHelper
        self.featuredInstitutionsLoader = featuredInstitutionsLoader

        super.init(nibName: nil, bundle: nil)
        self.renderContent()
    }

    private func refreshContent() {
        stackView.arrangedSubviews.forEach { subview in
            subview.removeFromSuperview()
        }

        renderContent()
    }

    private func renderContent() {
        // Add the header - either the passed in `header` or "Select payment method"
        let titleLabel = showsTitle
            ? PaymentSheetUI.makeHeaderLabel(title: .Localized.select_payment_method, appearance: appearance)
            : nil // The sheet's navigation bar shows the title instead.
        if let header = overrideHeaderView ?? titleLabel {
            stackView.addArrangedSubview(header)
            stackView.setCustomSpacing(24, after: header)
        }

        // Create stack view views after super.init so that we can reference `self`
        var views = [UIView]()
        // Saved payment method:
        if let firstSavedPaymentMethod = savedPaymentMethods.first {
            let selection = RowButtonType.saved(paymentMethod: firstSavedPaymentMethod)
            let accessoryButton: RowButton.RightAccessoryButton? = {
                if let savedPaymentMethodAccessoryType {
                    return RowButton.RightAccessoryButton(accessoryType: savedPaymentMethodAccessoryType, appearance: appearance, didTap: didTapAccessoryButton)
                } else {
                    return nil
                }
            }()

            let savedPaymentMethodButton = RowButton.makeForSavedPaymentMethod(
                paymentMethod: firstSavedPaymentMethod,
                appearance: appearance,
                subtext: firstSavedPaymentMethod.cardArtProgramName,
                accessoryView: accessoryButton,
                linkBrand: linkBrand
            ) { [weak self] in
                self?.didTap(rowButton: $0, selection: selection)
            }
            if initialSelection == selection {
                savedPaymentMethodButton.updateSelectedState(true, willDisplayForm: delegate?.willDisplayForm(savedPaymentMethodButton.type) == true)
                currentSelection = selection
            }
            views += [
                Self.makeSectionLabel(text: .Localized.saved, appearance: appearance),
                savedPaymentMethodButton,
                .makeSpacerView(height: 12),
                Self.makeSectionLabel(text: .Localized.new_payment_method, appearance: appearance),
            ]
        }

        // Build Apple Pay and Link rows
        let applePay: RowButton? = {
            guard shouldShowApplePay else { return nil }
            let selection = RowButtonType.applePay
            let rowButton = RowButton.makeForApplePay(appearance: appearance) { [weak self] in
                self?.didTap(rowButton: $0, selection: .applePay)
            }
            if initialSelection == selection {
                rowButton.updateSelectedState(true, willDisplayForm: delegate?.willDisplayForm(rowButton.type) == true)
                currentSelection = selection
            }
            return rowButton
        }()
        let link: RowButton? = {
            guard shouldShowLink else { return nil }
            let selection = RowButtonType.link
            let rowButton = RowButton.makeForLink(appearance: appearance, linkBrand: linkBrand) { [weak self] in
                self?.didTap(rowButton: $0, selection: .link)
            }
            if initialSelection == selection {
                rowButton.updateSelectedState(true, willDisplayForm: delegate?.willDisplayForm(rowButton.type) == true)
                currentSelection = selection
            }
            return rowButton
        }()

        // Payment methods
        var indexAfterCards: Int?
        let paymentMethodTypes = paymentMethodTypes
        for paymentMethodType in paymentMethodTypes {
            let selection = RowButtonType.new(paymentMethodType: paymentMethodType)
            let rowButton = RowButton.makeForPaymentMethodType(
                paymentMethodType: paymentMethodType,
                currency: currency,
                hasSavedCard: savedPaymentMethods.contains { $0.type == .card },
                promoText: incentive?.takeIfAppliesTo(paymentMethodType)?.displayText,
                promotionsHelper: paymentMethodMessagingPromotionsHelper,
                featuredInstitutionsLoader: featuredInstitutionsLoader,
                appearance: appearance,
                // Enable press animation if tapping this transitions the screen to a form instead of becoming selected
                shouldAnimateOnPress: delegate?.willDisplayForm(selection) == true
            ) { [weak self] in
                self?.didTap(rowButton: $0, selection: selection)
            }
            views.append(rowButton)
            if paymentMethodType == .stripe(.card), let index = views.firstIndex(of: rowButton) {
                indexAfterCards = index + 1
            }
            if initialSelection == selection {
                rowButton.updateSelectedState(true, willDisplayForm: delegate?.willDisplayForm(rowButton.type) == true)
                currentSelection = selection
            }
        }

        // Insert Apple Pay/Link after card or, if cards aren't present, first
        views.insert(contentsOf: [applePay, link].compactMap({ $0 }), at: indexAfterCards ?? 0)

        for view in views {
            stackView.addArrangedSubview(view)
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        stackView.axis = .vertical
        stackView.spacing = 12.0
        view = stackView
        view.backgroundColor = appearance.colors.background

        if linkRowButton != nil {
            initializeLinkAccountObserver()
        }
    }

    deinit {
        LinkAccountContext.shared.removeObserver(self)
    }

    private func initializeLinkAccountObserver() {
        LinkAccountContext.shared.addObserver(self, selector: #selector(onLinkAccountChange(_:)))

        if let linkAccount = LinkAccountContext.shared.account, linkAccount.isRegistered {
            updateLinkRow(for: linkAccount)
        }
    }

    @objc
    func onLinkAccountChange(_ notification: Notification) {
        DispatchQueue.main.async { [weak self] in
            let linkAccount = notification.object as? PaymentSheetLinkAccount
            self?.updateLinkRow(for: linkAccount)
        }
    }

    private func updateLinkRow(for linkAccount: PaymentSheetLinkAccount?) {
        guard let linkRowButton else {
            return
        }

        let resolvedBrand = linkBrandProvider()
        if resolvedBrand != linkBrand {
            linkBrand = resolvedBrand
            linkRowButton.setLabel(text: resolvedBrand.displayName)
            linkRowButton.setPrimaryAccessibilityLabel(
                resolvedBrand.accessibilityText(from: String.Localized.pay_with_link(brand: resolvedBrand))
            )
        }

        let sublabel = linkAccount?.email ?? .Localized.link_subtitle_text
        linkRowButton.setSublabel(text: sublabel)
    }

    // MARK: - Helpers

    func didTap(rowButton: RowButton, selection: RowButtonType) {
        guard let delegate else { return }
        // We set shouldSelect to be false if the selection is not actually changing to avoid de-selecting and then re-selecting the row
        // We intentionally do not guard / exit early on this condition to preserve the call to delegate.didTapPaymentMethod()
        //      and the analytics logging it does, which historically has been called in this scenario.
        let shouldSelect = !delegate.willDisplayForm(rowButton.type) && currentSelection != selection
        if shouldSelect {
            // Deselect previous row
            rowButtons.forEach {
                $0.updateSelectedState(false, willDisplayForm: delegate.willDisplayForm($0.type))
            }
            // Select new row
            rowButton.updateSelectedState(shouldSelect, willDisplayForm: delegate.willDisplayForm(rowButton.type))
            currentSelection = selection
        }
        delegate.didTapPaymentMethod(selection)
        return
    }

    @objc func didTapAccessoryButton() {
        delegate?.didTapSavedPaymentMethodAccessoryButton()
    }

    func setIncentive(_ incentive: PaymentMethodIncentive?) {
        guard self.incentive != incentive else {
            return
        }

        self.incentive = incentive
        self.refreshContent()
    }
    static func makeSectionLabel(text: String, appearance: PaymentSheet.Appearance) -> UILabel {
        let label = UILabel()
        label.font = appearance.scaledFont(for: appearance.font.base.regular, style: .subheadline, maximumPointSize: 25)
        label.textColor = appearance.colors.text
        label.adjustsFontForContentSizeCategory = true
        label.text = text
        return label
    }
}

// MARK: - VerticalPaymentMethodListViewControllerDelegate
protocol VerticalPaymentMethodListViewControllerDelegate: AnyObject {
    /// Called when a row is tapped, before `didTapPaymentMethod` is called.
    /// - Returns: Whether or not selecting the RowButtonType will cause a form to be displayed.
    func willDisplayForm(_ rowButtonType: RowButtonType) -> Bool

    /// Called after a row is tapped and after `shouldSelectPaymentMethod` is called
    func didTapPaymentMethod(_ selection: RowButtonType)

    /// Called when the accessory button on the saved payment method row is tapped
    func didTapSavedPaymentMethodAccessoryButton()
}
