//
//  NotificationBannerExampleViewController.swift
//  StripeConnect Example
//

@_spi(PrivatePreviewConnect) import StripeConnect
import UIKit

/// A sample home screen with the notification banner above the app's own content, which is placeholder data.
/// The screen takes its colors, font, and corner radius from the selected appearance, so the banner blends in.
/// Debug details under the banner tell testers what it should show for the account.
class NotificationBannerExampleViewController: UIViewController {

    fileprivate struct Activity {
        let title: String
        let detail: String
        let amount: String
    }

    private static let activities = [
        Activity(title: "Jordan Lee", detail: "Payment · Today, 9:41 AM", amount: "+$84.00"),
        Activity(title: "Bank account ••6789", detail: "Payout · Yesterday", amount: "−$3,000.00"),
        Activity(title: "Sam Park", detail: "Payment · Yesterday", amount: "+$126.50"),
        Activity(title: "Alex Kim", detail: "Refund · Nov 20", amount: "−$24.50"),
        Activity(title: "Riley Chen", detail: "Payment · Nov 19", amount: "+$310.00"),
    ]

    private let notificationBanner: NotificationBannerViewController
    private let merchantId: String
    private let stackView = UIStackView()
    private let debugPanel = BannerDebugPanel()
    private let placeholderDivider = PlaceholderDivider()
    private var style = Style(appearance: AppSettings.shared.appearanceInfo.appearance)

    init(embeddedComponentManager: EmbeddedComponentManager, merchantId: String) {
        notificationBanner = embeddedComponentManager.createNotificationBannerViewController()
        self.merchantId = merchantId
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        stackView.axis = .vertical
        stackView.spacing = 16
        stackView.isLayoutMarginsRelativeArrangement = true
        stackView.directionalLayoutMargins = .init(top: 16, leading: 16, bottom: 24, trailing: 16)
        stackView.translatesAutoresizingMaskIntoConstraints = false

        let scrollView = UIScrollView()
        scrollView.alwaysBounceVertical = true
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(stackView)
        view.addSubview(scrollView)
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            stackView.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            stackView.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
            stackView.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
            stackView.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            stackView.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor),
        ])

        notificationBanner.delegate = self
        addChild(notificationBanner)
        stackView.addArrangedSubview(notificationBanner.view)
        // No gap while the banner has nothing to show
        stackView.setCustomSpacing(0, after: notificationBanner.view)
        notificationBanner.didMove(toParent: self)

        stackView.addArrangedSubview(debugPanel)
        stackView.addArrangedSubview(placeholderDivider)
        loadRequirements()

        reloadContent()
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(appearanceDidChange),
                                               name: .appearanceDidChange,
                                               object: nil)
    }

    @objc private func appearanceDidChange() {
        style = Style(appearance: AppSettings.shared.appearanceInfo.appearance)
        reloadContent()
    }

    /// Rebuilds the placeholder content below the banner with the current style
    private func reloadContent() {
        view.backgroundColor = style.background
        stackView.arrangedSubviews
            .filter { ![notificationBanner.view, debugPanel, placeholderDivider].contains($0) }
            .forEach { $0.removeFromSuperview() }
        placeholderDivider.color = style.secondaryText

        let sectionHeader = makeLabel("Recent activity", textStyle: .headline, weight: .semibold)
        [makeBalanceCard(), sectionHeader, makeActivityCard()].forEach(stackView.addArrangedSubview)
        stackView.setCustomSpacing(8, after: sectionHeader)
    }

    private func loadRequirements() {
        Task { @MainActor in
            switch await API.accountRequirements(merchantId: merchantId) {
            case .success(let requirements):
                debugPanel.expectedBanner = requirements.expectedBanner
                debugPanel.requirements = "\(requirements.currentlyDue.count) due · \(requirements.pastDue.count) past due · "
                    + "\(requirements.pendingVerification.count) pending"
                debugPanel.disabledReason = requirements.disabledReason
            case .failure(let error):
                debugPanel.expectedBanner = "Unknown"
                debugPanel.requirements = "Couldn't load (\(error))"
            }
        }
    }
}

// MARK: - NotificationBannerViewControllerDelegate

extension NotificationBannerExampleViewController: NotificationBannerViewControllerDelegate {
    func notificationBanner(_ notificationBanner: NotificationBannerViewController,
                            didChangeContentHeight height: CGFloat) {
        stackView.setCustomSpacing(height > 0 ? stackView.spacing : 0, after: notificationBanner.view)
        debugPanel.bannerHeight = height
        UIView.animate(withDuration: 0.25) { self.view.layoutIfNeeded() }
    }

    func notificationBanner(_ notificationBanner: NotificationBannerViewController,
                            didChangeNotificationsWithTotal total: Int,
                            actionRequired: Int) {
        debugPanel.setNotifications(total: total, actionRequired: actionRequired)
    }

    func notificationBanner(_ notificationBanner: NotificationBannerViewController,
                            didFailLoadWithError error: Error) {
        notificationBanner.view.isHidden = true
        ToastManager.shared.show("Error loading the notification banner")
    }
}

// MARK: - Placeholder content

private extension NotificationBannerExampleViewController {
    /// The appearance values the placeholder content uses, with the same defaults as the components
    struct Style {
        let background: UIColor
        let text: UIColor
        let secondaryText: UIColor
        let border: UIColor
        let cornerRadius: CGFloat
        let font: UIFont?

        init(appearance: EmbeddedComponentManager.Appearance) {
            background = appearance.colors.background ?? .white
            text = appearance.colors.text ?? UIColor(red: 0.21, green: 0.25, blue: 0.32, alpha: 1)
            secondaryText = appearance.colors.secondaryText ?? UIColor(red: 0.42, green: 0.45, blue: 0.5, alpha: 1)
            border = appearance.colors.border ?? UIColor(red: 0.84, green: 0.85, blue: 0.87, alpha: 1)
            cornerRadius = appearance.cornerRadius.base ?? 6
            font = appearance.typography.font
        }
    }

    func makeBalanceCard() -> UIView {
        let caption = makeLabel("Available balance", textStyle: .subheadline, color: style.secondaryText)
        let balance = makeLabel("$12,480.55", textStyle: .largeTitle, weight: .bold)
        let payout = makeLabel("Next payout of $3,210.00 on Dec 2", textStyle: .footnote, color: style.secondaryText)

        let stackView = UIStackView(arrangedSubviews: [caption, balance, payout])
        stackView.axis = .vertical
        stackView.spacing = 4
        stackView.setCustomSpacing(8, after: balance)
        return makeCard(containing: stackView)
    }

    func makeActivityCard() -> UIView {
        let stackView = UIStackView()
        stackView.axis = .vertical
        for (index, activity) in Self.activities.enumerated() {
            if index > 0 {
                let separator = UIView()
                separator.backgroundColor = style.border
                separator.heightAnchor.constraint(equalToConstant: 1 / UIScreen.main.scale).isActive = true
                stackView.addArrangedSubview(separator)
            }
            stackView.addArrangedSubview(makeActivityRow(activity))
        }
        return makeCard(containing: stackView, margins: .init(top: 4, leading: 16, bottom: 4, trailing: 16))
    }

    func makeActivityRow(_ activity: Activity) -> UIView {
        let text = UIStackView(arrangedSubviews: [
            makeLabel(activity.title, textStyle: .body),
            makeLabel(activity.detail, textStyle: .footnote, color: style.secondaryText),
        ])
        text.axis = .vertical
        text.spacing = 2

        let amount = makeLabel(activity.amount, textStyle: .body, weight: .semibold)
        amount.setContentHuggingPriority(.required, for: .horizontal)
        amount.setContentCompressionResistancePriority(.required, for: .horizontal)

        let row = UIStackView(arrangedSubviews: [text, amount])
        row.alignment = .center
        row.spacing = 12
        row.isLayoutMarginsRelativeArrangement = true
        row.directionalLayoutMargins = .init(top: 12, leading: 0, bottom: 12, trailing: 0)
        return row
    }

    func makeCard(containing content: UIView,
                  margins: NSDirectionalEdgeInsets = .init(top: 16, leading: 16, bottom: 16, trailing: 16)) -> UIView {
        let card = UIView()
        card.layer.borderWidth = 1
        card.layer.borderColor = style.border.resolvedColor(with: traitCollection).cgColor
        card.layer.cornerRadius = style.cornerRadius
        card.directionalLayoutMargins = margins
        content.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: card.layoutMarginsGuide.topAnchor),
            content.leadingAnchor.constraint(equalTo: card.layoutMarginsGuide.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: card.layoutMarginsGuide.trailingAnchor),
            content.bottomAnchor.constraint(equalTo: card.layoutMarginsGuide.bottomAnchor),
        ])
        return card
    }

    func makeLabel(_ text: String,
                   textStyle: UIFont.TextStyle,
                   weight: UIFont.Weight = .regular,
                   color: UIColor? = nil) -> UILabel {
        let label = UILabel()
        label.text = text
        label.textColor = color ?? style.text
        label.numberOfLines = 0
        label.adjustsFontForContentSizeCategory = true
        let size = UIFont.preferredFont(forTextStyle: textStyle).pointSize
        let font = style.font.map { font in
            UIFont(descriptor: font.fontDescriptor.addingAttributes([
                .traits: [UIFontDescriptor.TraitKey.weight: weight],
            ]), size: size)
        } ?? .systemFont(ofSize: size, weight: weight)
        label.font = UIFontMetrics(forTextStyle: textStyle).scaledFont(for: font)
        return label
    }
}

// MARK: - Debug details

/// Tells testers what the banner should show for the account, and how tall it is. Tap to expand.
private class BannerDebugPanel: UIView {
    private let summary = UILabel()
    private let chevron = UIImageView(image: UIImage(systemName: "chevron.down"))
    private let details = UIStackView()
    private var isExpanded = false
    private let expectedRow = Row(title: "Expected banner")
    private let requirementsRow = Row(title: "Requirements")
    private let disabledRow = Row(title: "Disabled")
    private let heightRow = Row(title: "Banner height")
    private let notificationsRow = Row(title: "Notifications")

    var expectedBanner = "Loading…" {
        didSet {
            expectedRow.value = expectedBanner
            summary.text = expectedBanner
        }
    }
    var requirements = "Loading…" { didSet { requirementsRow.value = requirements } }
    var disabledReason: String? {
        didSet {
            disabledRow.value = disabledReason ?? ""
            disabledRow.isHidden = disabledReason == nil
        }
    }
    var bannerHeight: CGFloat = 0 { didSet { heightRow.value = "\(Int(bannerHeight.rounded())) pt" } }

    /// The counts the banner reports through its delegate
    func setNotifications(total: Int, actionRequired: Int) {
        notificationsRow.value = "\(total) total · \(actionRequired) action required"
    }

    init() {
        super.init(frame: .zero)
        backgroundColor = UIColor.systemYellow.withAlphaComponent(0.12)
        layer.cornerRadius = 10
        layer.borderWidth = 1
        layer.borderColor = UIColor.systemYellow.withAlphaComponent(0.45).cgColor

        let icon = UIImageView(image: UIImage(systemName: "ladybug.fill"))
        icon.tintColor = .systemOrange
        icon.preferredSymbolConfiguration = .init(textStyle: .footnote)
        icon.contentMode = .scaleAspectFit
        icon.setContentHuggingPriority(.required, for: .horizontal)
        icon.setContentCompressionResistancePriority(.required, for: .horizontal)
        let title = UILabel()
        title.text = "Debug info"
        title.font = .preferredFont(forTextStyle: .footnote).withWeight(.semibold)
        title.textColor = .secondaryLabel
        title.adjustsFontForContentSizeCategory = true
        title.setContentHuggingPriority(.required, for: .horizontal)
        title.setContentCompressionResistancePriority(.required, for: .horizontal)

        summary.text = expectedBanner
        summary.font = .preferredFont(forTextStyle: .footnote)
        summary.textColor = .secondaryLabel
        summary.textAlignment = .right
        summary.adjustsFontForContentSizeCategory = true
        summary.lineBreakMode = .byTruncatingTail

        chevron.tintColor = .secondaryLabel
        chevron.preferredSymbolConfiguration = .init(textStyle: .caption1, scale: .small)
        chevron.setContentHuggingPriority(.required, for: .horizontal)
        chevron.setContentCompressionResistancePriority(.required, for: .horizontal)

        let header = UIStackView(arrangedSubviews: [icon, title, summary, chevron])
        header.spacing = 6
        header.setCustomSpacing(12, after: title)
        header.alignment = .center
        header.isAccessibilityElement = true
        header.accessibilityLabel = "Debug info"
        header.accessibilityTraits = .button
        header.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(toggle)))

        disabledRow.isHidden = true
        expectedRow.value = expectedBanner
        requirementsRow.value = requirements
        heightRow.value = "0 pt"
        notificationsRow.value = "Not reported yet"

        details.axis = .vertical
        details.spacing = 8
        details.isLayoutMarginsRelativeArrangement = true
        details.directionalLayoutMargins = .init(top: 10, leading: 0, bottom: 0, trailing: 0)
        [expectedRow, requirementsRow, disabledRow, notificationsRow, heightRow].forEach(details.addArrangedSubview)
        details.isHidden = true

        let stack = UIStackView(arrangedSubviews: [header, details])
        stack.axis = .vertical
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func toggle() {
        isExpanded.toggle()
        UIView.animate(withDuration: 0.25) {
            self.details.isHidden = !self.isExpanded
            self.summary.alpha = self.isExpanded ? 0 : 1
            self.chevron.transform = self.isExpanded ? CGAffineTransform(rotationAngle: .pi) : .identity
            self.superview?.layoutIfNeeded()
        }
    }

    /// A title on the left and its value on the right
    private class Row: UIStackView {
        private let valueLabel = UILabel()

        var value: String {
            get { valueLabel.text ?? "" }
            set { valueLabel.text = newValue }
        }

        init(title: String) {
            super.init(frame: .zero)
            let titleLabel = UILabel()
            titleLabel.text = title
            titleLabel.font = .preferredFont(forTextStyle: .footnote)
            titleLabel.textColor = .secondaryLabel
            titleLabel.adjustsFontForContentSizeCategory = true
            titleLabel.setContentHuggingPriority(.required, for: .horizontal)
            titleLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

            valueLabel.font = .preferredFont(forTextStyle: .footnote).withWeight(.medium)
            valueLabel.textColor = .label
            valueLabel.textAlignment = .right
            valueLabel.numberOfLines = 0
            valueLabel.adjustsFontForContentSizeCategory = true

            addArrangedSubview(titleLabel)
            addArrangedSubview(valueLabel)
            spacing = 12
            alignment = .firstBaseline
        }

        required init(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
    }
}

/// A dashed line with a caption, where the placeholder app content starts
private class PlaceholderDivider: UIView {
    private let caption = UILabel()
    private let leadingLine = DashedLineView()
    private let trailingLine = DashedLineView()

    var color: UIColor = .secondaryLabel {
        didSet {
            caption.textColor = color
            leadingLine.color = color
            trailingLine.color = color
        }
    }

    init() {
        super.init(frame: .zero)
        caption.text = "Placeholder app content below"
        caption.font = .preferredFont(forTextStyle: .caption1)
        caption.adjustsFontForContentSizeCategory = true
        caption.setContentHuggingPriority(.required, for: .horizontal)
        let stack = UIStackView(arrangedSubviews: [leadingLine, caption, trailingLine])
        stack.spacing = 8
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            leadingLine.heightAnchor.constraint(equalToConstant: 1),
            trailingLine.heightAnchor.constraint(equalToConstant: 1),
            leadingLine.widthAnchor.constraint(equalTo: trailingLine.widthAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        color = .secondaryLabel
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

/// A dashed horizontal line
private class DashedLineView: UIView {
    private let shapeLayer = CAShapeLayer()

    var color: UIColor = .secondaryLabel {
        didSet { shapeLayer.strokeColor = color.resolvedColor(with: traitCollection).cgColor }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        shapeLayer.lineWidth = 1
        shapeLayer.lineDashPattern = [4, 4]
        shapeLayer.strokeColor = color.cgColor
        layer.addSublayer(shapeLayer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let path = UIBezierPath()
        path.move(to: CGPoint(x: 0, y: bounds.midY))
        path.addLine(to: CGPoint(x: bounds.width, y: bounds.midY))
        shapeLayer.path = path.cgPath
    }
}

private extension UIFont {
    func withWeight(_ weight: UIFont.Weight) -> UIFont {
        UIFont(descriptor: fontDescriptor.addingAttributes([.traits: [UIFontDescriptor.TraitKey.weight: weight]]), size: 0)
    }
}
