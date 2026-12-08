//
//  ManualEntryMicrodepositInfoViewController.swift
//  StripeFinancialConnections
//
//  Created by Mat Schmid on 2026-12-07.
//

import Foundation
@_spi(InternalOnlyAPI) import StripeCore
@_spi(InternalOnlyAPI) import StripeUICore
import UIKit

protocol ManualEntryMicrodepositInfoViewControllerDelegate: AnyObject {
    func manualEntryMicrodepositInfoViewController(
        _ viewController: ManualEntryMicrodepositInfoViewController,
        didSelectPrimaryCtaWithAction action: String?
    )
}

/// Renders a server-driven instant microdeposit pane that only shows content and a single CTA:
/// - `manual_entry_sending_microdeposit_pane`
/// - `manual_entry_failed_pane`
final class ManualEntryMicrodepositInfoViewController: UIViewController {

    /// Body entry IDs that carry metadata for the client instead of displayable text.
    private static let nonDisplayableBodyEntryIds: Set<String> = [
        FailureType.bodyEntryId,
    ]

    /// The reason the `manual_entry_failed_pane` is shown.
    enum FailureType: String {
        static let bodyEntryId = "manual_entry_failed_failure_type"

        /// The deposits could not be delivered over RTP.
        case sendingFailure = "sending_failure"
        /// The customer used all of their verification attempts.
        case verificationFailure = "verification_failure"
        /// The customer chose to verify later.
        case deferredVerification = "deferred_verification"
    }

    let pane: FinancialConnectionsSessionManifest.NextPane
    weak var delegate: ManualEntryMicrodepositInfoViewControllerDelegate?

    private let screen: FinancialConnectionsGenericInfoScreen
    private let appearance: FinancialConnectionsAppearance
    private let analyticsClient: FinancialConnectionsAnalyticsClient
    private var primaryButton: StripeUICore.Button?

    var failureType: FailureType? {
        screen.bodyText(withId: FailureType.bodyEntryId).flatMap(FailureType.init(rawValue:))
    }

    init(
        pane: FinancialConnectionsSessionManifest.NextPane,
        screen: FinancialConnectionsGenericInfoScreen,
        appearance: FinancialConnectionsAppearance,
        analyticsClient: FinancialConnectionsAnalyticsClient
    ) {
        self.pane = pane
        self.screen = screen
        self.appearance = appearance
        self.analyticsClient = analyticsClient
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = FinancialConnectionsAppearance.Colors.surfacePrimary
        // The bank account is already attached by the time these panes are shown,
        // so going back to the manual entry form would create a second attachment.
        navigationItem.hidesBackButton = true

        let footer = GenericInfoFooterViewAndPrimaryButton(
            footer: screen.footer,
            appearance: appearance,
            didSelectPrimaryButton: { [weak self] in
                self?.didSelectPrimaryCta()
            },
            didSelectSecondaryButton: nil,
            didSelectURL: { [weak self] url in
                self?.didSelectURLInTextFromBackend(url)
            }
        )
        primaryButton = footer.primaryButton

        let contentView = PaneLayoutView.createContentView(
            iconView: createIconView(),
            title: screen.header?.title,
            subtitle: screen.header?.subtitle,
            headerAlignment: .center,
            contentView: GenericInfoBodyView(
                body: displayableBody,
                didSelectURL: { [weak self] url in
                    self?.didSelectURLInTextFromBackend(url)
                }
            ),
            appearance: appearance
        )
        // Center the content vertically, while still allowing it to scroll if it doesn't fit.
        let centeringView = UIView()
        centeringView.addSubview(contentView)
        contentView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            contentView.leadingAnchor.constraint(equalTo: centeringView.leadingAnchor),
            contentView.trailingAnchor.constraint(equalTo: centeringView.trailingAnchor),
            contentView.centerYAnchor.constraint(equalTo: centeringView.centerYAnchor),
            contentView.topAnchor.constraint(greaterThanOrEqualTo: centeringView.topAnchor),
            contentView.bottomAnchor.constraint(lessThanOrEqualTo: centeringView.bottomAnchor),
        ])
        let paneLayoutView = PaneLayoutView(contentView: centeringView, footerView: footer.footerView)
        paneLayoutView.addTo(view: view)
        centeringView.heightAnchor.constraint(
            greaterThanOrEqualTo: paneLayoutView.scrollView.frameLayoutGuide.heightAnchor
        ).isActive = true

        analyticsClient.log(
            eventName: "pane.loaded",
            parameters: {
                var parameters: [String: Any] = [:]
                parameters["failure_type"] = failureType?.rawValue
                return parameters
            }(),
            pane: pane
        )
    }

    /// Shows a loading state on the primary button while the CTA's action is in progress.
    func setPrimaryButtonLoading(_ isLoading: Bool) {
        primaryButton?.isLoading = isLoading
    }

    private var displayableBody: FinancialConnectionsGenericInfoScreen.Body? {
        guard let body = screen.body else { return nil }
        return FinancialConnectionsGenericInfoScreen.Body(
            entries: body.entries.filter { entry in
                if case .text(let textEntry) = entry {
                    return !Self.nonDisplayableBodyEntryIds.contains(textEntry.id)
                }
                return true
            }
        )
    }

    private func createIconView() -> UIView? {
        // Prefer the icon from the backend. The icon from the designs is used when the backend
        // doesn't send one, and as a placeholder while the backend icon loads.
        let fallbackImage: Image
        switch (pane, failureType) {
        case (.manualEntrySendingMicrodepositPane, _):
            fallbackImage = .paperplane
        case (.manualEntryFailedPane, .sendingFailure), (.manualEntryFailedPane, .deferredVerification):
            // The account can still be verified later.
            fallbackImage = .clock
        case (.manualEntryFailedPane, _):
            fallbackImage = .warning_triangle
        default:
            return nil
        }
        let image: RoundedIconView.ImageType
        if let iconUrl = screen.header?.icon?.default {
            image = .imageUrl(iconUrl, placeholder: fallbackImage)
        } else {
            image = .image(fallbackImage)
        }
        // The designs use a 24pt glyph, but `warning_triangle` is only a 16pt asset,
        // so it stays at the default size to avoid upscaling it further.
        let iconSize: CGFloat = (fallbackImage == .warning_triangle && screen.header?.icon?.default == nil) ? 20 : 24
        return RoundedIconView(
            image: image,
            style: .circle,
            appearance: appearance,
            diameter: 64,
            iconSize: iconSize
        )
    }

    private func didSelectPrimaryCta() {
        let action = screen.footer?.primaryCta?.action
        analyticsClient.log(
            eventName: "click.primary_cta",
            parameters: {
                var parameters: [String: Any] = [:]
                parameters["action"] = action
                parameters["failure_type"] = failureType?.rawValue
                return parameters
            }(),
            pane: pane
        )
        delegate?.manualEntryMicrodepositInfoViewController(self, didSelectPrimaryCtaWithAction: action)
    }

    private func didSelectURLInTextFromBackend(_ url: URL) {
        AuthFlowHelpers.handleURLInTextFromBackend(
            url: url,
            pane: pane,
            analyticsClient: analyticsClient,
            handleURL: { _, _ in
                // These panes don't support any Stripe-scheme URLs.
            }
        )
    }
}
