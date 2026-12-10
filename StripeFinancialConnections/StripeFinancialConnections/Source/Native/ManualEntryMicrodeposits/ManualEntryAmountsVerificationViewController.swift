//
//  ManualEntryAmountsVerificationViewController.swift
//  StripeFinancialConnections
//
//  Created by Mat Schmid on 2026-12-07.
//

import Foundation
@_spi(InternalOnlyAPI) import StripeCore
@_spi(InternalOnlyAPI) import StripeUICore
import UIKit

protocol ManualEntryAmountsVerificationViewControllerDelegate: AnyObject {
    /// The backend confirmed both amounts, so the bank account is verified.
    func manualEntryAmountsVerificationViewController(
        _ viewController: ManualEntryAmountsVerificationViewController,
        didVerifyWithSuccessPane successPane: FinancialConnectionsMicrodepositSuccessPane?,
        nextPane: FinancialConnectionsSessionManifest.NextPane
    )

    /// The account can't be verified in this session: the deposits failed to arrive,
    /// the customer used all of their attempts, or the customer chose to verify later.
    func manualEntryAmountsVerificationViewController(
        _ viewController: ManualEntryAmountsVerificationViewController,
        didRequestFailedPane failedPane: FinancialConnectionsMicrodepositPane
    )

    /// The backend directed the flow to another pane without a recognized outcome.
    func manualEntryAmountsVerificationViewController(
        _ viewController: ManualEntryAmountsVerificationViewController,
        didRequestNextPane nextPane: FinancialConnectionsSessionManifest.NextPane
    )

    func manualEntryAmountsVerificationViewControllerDidSelectVerifyLater(
        _ viewController: ManualEntryAmountsVerificationViewController
    )
}

final class ManualEntryAmountsVerificationViewController: UIViewController {

    private let dataSource: ManualEntryAmountsVerificationDataSource
    weak var delegate: ManualEntryAmountsVerificationViewControllerDelegate?

    private lazy var formView: ManualEntryAmountsFormView = {
        let formView = ManualEntryAmountsFormView(appearance: dataSource.manifest.appearance)
        formView.havingTroubleTitle = dataSource.content.havingTroubleCta
        formView.delegate = self
        return formView
    }()
    private lazy var errorLabel: AttributedTextView = {
        let errorLabel = AttributedTextView(
            font: .label(.small),
            boldFont: .label(.smallEmphasized),
            linkFont: .label(.small),
            textColor: FinancialConnectionsAppearance.Colors.textCritical,
            linkColor: FinancialConnectionsAppearance.Colors.textCritical,
            alignment: .center
        )
        errorLabel.accessibilityIdentifier = "manual_entry_amounts_error_label"
        return errorLabel
    }()
    private lazy var errorContainerView: UIView = {
        let errorContainerView = UIStackView(arrangedSubviews: [errorLabel])
        errorContainerView.isLayoutMarginsRelativeArrangement = true
        // The footer below adds its own top padding, which separates the error from the button.
        errorContainerView.directionalLayoutMargins = NSDirectionalEdgeInsets(
            top: Constants.Layout.defaultVerticalPadding,
            leading: Constants.Layout.defaultHorizontalMargin,
            bottom: 0,
            trailing: Constants.Layout.defaultHorizontalMargin
        )
        errorContainerView.isHidden = true
        return errorContainerView
    }()
    // Held so that the footer stays above the keyboard.
    private var paneLayoutView: PaneLayoutView?
    private var verifyButton: StripeUICore.Button?
    private var didDismissFirstDrawer = false
    private var didAppearOnce = false
    private weak var presentedDrawer: GenericInfoViewController?
    private var isVerifying = false {
        didSet {
            verifyButton?.isLoading = isVerifying
            adjustVerifyButtonStateIfNeeded()
        }
    }

    init(dataSource: ManualEntryAmountsVerificationDataSource) {
        self.dataSource = dataSource
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = FinancialConnectionsAppearance.Colors.surfacePrimary
        // The bank account is already attached, so going back to the manual entry
        // form would create a second attachment.
        navigationItem.hidesBackButton = true

        let content = dataSource.content
        let footer = PaneLayoutView.createFooterView(
            primaryButtonConfiguration: PaneLayoutView.ButtonConfiguration(
                title: content.verifyCta,
                accessibilityIdentifier: "manual_entry_amounts_verify_button",
                action: { [weak self] in
                    self?.didSelectVerify()
                }
            ),
            appearance: dataSource.manifest.appearance
        )
        verifyButton = footer.primaryButton

        let footerStackView = HitTestStackView(
            arrangedSubviews: [errorContainerView, footer.footerView].compactMap { $0 }
        )
        footerStackView.axis = .vertical

        let paneLayoutView = PaneLayoutView(
            contentView: PaneLayoutView.createContentView(
                iconView: nil,
                title: content.title,
                subtitle: content.body,
                headerAlignment: .center,
                contentView: formView,
                appearance: dataSource.manifest.appearance
            ),
            footerView: footerStackView,
            keepFooterAboveKeyboard: true
        )
        paneLayoutView.addTo(view: view)
        #if !os(visionOS)
        paneLayoutView.scrollView.keyboardDismissMode = .onDrag
        #endif
        self.paneLayoutView = paneLayoutView

        adjustVerifyButtonStateIfNeeded()
        dataSource.analyticsClient.logPaneLoaded(pane: .manualEntryAmountsVerificationPane)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !didAppearOnce else { return }
        didAppearOnce = true
        formView.focusFirstAmount()
        dataSource.startPollingForDeliveryFailure { [weak self] update in
            guard let self, let failedPane = update.text?.manualEntryFailedPane else { return }
            self.dataSource.analyticsClient.log(
                eventName: "microdeposit_status.failed",
                pane: .manualEntryAmountsVerificationPane
            )
            self.dismissPresentedDrawerIfNeeded {
                self.delegate?.manualEntryAmountsVerificationViewController(self, didRequestFailedPane: failedPane)
            }
        }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        // Presenting a drawer doesn't remove this pane, so only stop when it actually leaves.
        if presentedDrawer == nil {
            dataSource.stopPollingForDeliveryFailure()
        }
    }

    private func adjustVerifyButtonStateIfNeeded() {
        verifyButton?.isEnabled = !isVerifying && formView.amountsInCents != nil
    }

    private func setError(text: String?) {
        if let text {
            errorLabel.setText(text)
            errorContainerView.isHidden = false
            UIAccessibility.post(notification: .announcement, argument: text)
        } else {
            errorContainerView.isHidden = true
        }
    }

    // MARK: - Verify

    private func didSelectVerify() {
        guard let amountsInCents = formView.amountsInCents, !isVerifying else {
            return
        }
        dataSource.analyticsClient.log(eventName: "click.verify", pane: .manualEntryAmountsVerificationPane)
        setError(text: nil)
        view.endEditing(true)
        isVerifying = true

        dataSource.verifyAmounts(amountsInCents).observe(on: .main) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let update):
                self.handleVerificationOutcome(update.verificationOutcome)
            case .failure(let error):
                self.isVerifying = false
                self.dataSource.analyticsClient.logExpectedError(
                    error,
                    errorName: "VerifyMicrodepositAmountsError",
                    pane: .manualEntryAmountsVerificationPane
                )
                if let stripeError = error as? StripeError, case .apiError(let apiError) = stripeError {
                    self.setError(text: apiError.message ?? stripeError.localizedDescription)
                } else {
                    self.setError(text: error.localizedDescription)
                }
            }
        }
    }

    private func handleVerificationOutcome(_ outcome: FinancialConnectionsMicrodepositUpdate.VerificationOutcome) {
        let analyticsClient = dataSource.analyticsClient
        switch outcome {
        case .verified(let successPane, let nextPane):
            // Leave the button loading because we're about to transition to a different pane.
            analyticsClient.log(eventName: "verify.success", pane: .manualEntryAmountsVerificationPane)
            dataSource.stopPollingForDeliveryFailure()
            delegate?.manualEntryAmountsVerificationViewController(
                self,
                didVerifyWithSuccessPane: successPane,
                nextPane: nextPane
            )
        case .invalidAttempt(let errorMessage):
            isVerifying = false
            analyticsClient.log(eventName: "verify.failed_attempt", pane: .manualEntryAmountsVerificationPane)
            setError(text: errorMessage)
        case .failed(let failedPane):
            analyticsClient.log(eventName: "verify.exhausted_attempts", pane: .manualEntryAmountsVerificationPane)
            dataSource.stopPollingForDeliveryFailure()
            delegate?.manualEntryAmountsVerificationViewController(self, didRequestFailedPane: failedPane)
        case .unrecognized(let nextPane):
            analyticsClient.log(
                eventName: "verify.unrecognized_response",
                parameters: ["next_pane": nextPane.rawValue],
                pane: .manualEntryAmountsVerificationPane
            )
            dataSource.stopPollingForDeliveryFailure()
            delegate?.manualEntryAmountsVerificationViewController(self, didRequestNextPane: nextPane)
        }
    }

    // MARK: - Having trouble drawers

    private func didSelectHavingTrouble() {
        let content = dataSource.content
        if didDismissFirstDrawer {
            dataSource.analyticsClient.log(eventName: "click.still_having_trouble", pane: .manualEntryAmountsVerificationPane)
            presentDrawer(
                id: "manual_entry_amounts_still_having_trouble_drawer",
                title: content.secondDrawerHeading,
                body: content.secondDrawerBody,
                primaryCta: content.drawerCta,
                secondaryCta: content.verifyLaterCta,
                didSelectSecondaryButton: { [weak self] drawer in
                    guard let self else { return }
                    self.dataSource.analyticsClient.log(
                        eventName: "click.verify_later",
                        pane: .manualEntryAmountsVerificationPane
                    )
                    drawer.dismiss(animated: true) {
                        self.delegate?.manualEntryAmountsVerificationViewControllerDidSelectVerifyLater(self)
                    }
                },
                willDismissSheet: nil
            )
        } else {
            dataSource.analyticsClient.log(eventName: "click.having_trouble", pane: .manualEntryAmountsVerificationPane)
            presentDrawer(
                id: "manual_entry_amounts_having_trouble_drawer",
                title: content.firstDrawerHeading,
                body: content.firstDrawerBody,
                primaryCta: content.drawerCta,
                secondaryCta: nil,
                didSelectSecondaryButton: nil,
                willDismissSheet: { [weak self] in
                    guard let self else { return }
                    self.didDismissFirstDrawer = true
                    self.formView.havingTroubleTitle = content.stillHavingTroubleCta
                }
            )
        }
    }

    private func presentDrawer(
        id: String,
        title: String,
        body: String,
        primaryCta: String,
        secondaryCta: String?,
        didSelectSecondaryButton: ((GenericInfoViewController) -> Void)?,
        willDismissSheet: (() -> Void)?
    ) {
        let screen = FinancialConnectionsGenericInfoScreen(
            id: id,
            header: FinancialConnectionsGenericInfoScreen.Header(
                title: title,
                subtitle: nil,
                icon: nil,
                alignment: .left
            ),
            body: FinancialConnectionsGenericInfoScreen.Body(
                entries: [
                    .text(
                        FinancialConnectionsGenericInfoScreen.Body.TextBodyEntry(
                            id: "\(id)_body",
                            text: body,
                            alignment: .left,
                            size: .medium
                        )
                    ),
                ]
            ),
            footer: FinancialConnectionsGenericInfoScreen.Footer(
                disclaimer: nil,
                primaryCta: FinancialConnectionsGenericInfoScreen.Footer.GenericInfoAction(
                    id: "\(id)_primary_cta",
                    label: primaryCta,
                    icon: nil,
                    action: nil,
                    testId: nil
                ),
                secondaryCta: secondaryCta.map {
                    FinancialConnectionsGenericInfoScreen.Footer.GenericInfoAction(
                        id: "\(id)_secondary_cta",
                        label: $0,
                        icon: nil,
                        action: nil,
                        testId: nil
                    )
                },
                belowCta: nil
            ),
            options: nil
        )
        let drawerViewController = GenericInfoViewController(
            genericInfoScreen: screen,
            appearance: dataSource.manifest.appearance,
            panePresentationStyle: .sheet,
            didSelectPrimaryButton: { drawer in
                drawer.dismiss(animated: true)
            },
            didSelectSecondaryButton: didSelectSecondaryButton,
            didSelectURL: { [weak self] url in
                guard let self else { return }
                AuthFlowHelpers.handleURLInTextFromBackend(
                    url: url,
                    pane: .manualEntryAmountsVerificationPane,
                    analyticsClient: self.dataSource.analyticsClient,
                    handleURL: { _, _ in }
                )
            },
            willDismissSheet: willDismissSheet,
            // Shows "Verify later" next to "OK" in the second drawer.
            preferHorizontalButtonsForLink: true
        )
        presentedDrawer = drawerViewController
        drawerViewController.present(on: self)
    }

    private func dismissPresentedDrawerIfNeeded(completion: @escaping () -> Void) {
        if let presentedDrawer {
            presentedDrawer.dismiss(animated: true, completion: completion)
        } else {
            completion()
        }
    }
}

// MARK: - ManualEntryAmountsFormViewDelegate

extension ManualEntryAmountsVerificationViewController: ManualEntryAmountsFormViewDelegate {

    func manualEntryAmountsFormViewTextDidChange(_ view: ManualEntryAmountsFormView) {
        setError(text: nil)
        adjustVerifyButtonStateIfNeeded()
    }

    func manualEntryAmountsFormViewDidSelectHavingTrouble(_ view: ManualEntryAmountsFormView) {
        didSelectHavingTrouble()
    }
}
