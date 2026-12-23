//
//  SelfieWelcomeViewController.swift
//  StripeIdentity
//
//  Created by Chen Cen on 8/15/23.
//

import Foundation
@_spi(InternalOnlyAPI) import StripeCore
@_spi(InternalOnlyAPI) import StripeUICore
import UIKit

final class SelfieWarmupViewController: IdentityFlowViewController {
    let flowViewModel: IdentityFlowView.ViewModel
    private var isStartingSelfieCapture = false

    init(
        sheetController: VerificationSheetControllerProtocol,
        usesBiometricConsentLayout: Bool = false,
        trainingConsentText: String? = nil,
        declineAndContinueButtonText: String? = nil
    ) throws {
        var didOpenURLHandler: ((URL) -> Void)?
        var didTapButtonHandler: ((_ buttonIndex: Int, _ trainingConsent: Bool?) -> Void)?
        let warmupView = SelfieWarmupView(
            layout: usesBiometricConsentLayout ? .biometricConsent : .standard
        )
        let showsTrainingConsent = trainingConsentText?.isEmpty == false
        let declineButtonText = usesBiometricConsentLayout
            ? declineAndContinueButtonText ?? String.Localized.decline
            : String.Localized.decline

        let buttons: [IdentityFlowView.ViewModel.Button] = {
            if showsTrainingConsent {
                return [
                    .init(
                        text: String.Localized.allow,
                        state: .enabled,
                        didTap: { didTapButtonHandler?(0, true) }
                    ),
                    .init(
                        text: declineButtonText,
                        state: .enabled,
                        isPrimary: false,
                        didTap: { didTapButtonHandler?(1, false) }
                    ),
                ]
            }

            return [
                .continueButton { didTapButtonHandler?(0, nil) },
            ]
        }()
        let buttonTopContentViewModel: HTMLTextView.ViewModel? = {
            guard let trainingConsentText, !trainingConsentText.isEmpty else {
                return nil
            }

            return .init(
                text: usesBiometricConsentLayout
                    ? trainingConsentText
                    : Self.trainingConsentHTMLText(trainingConsentText),
                style: .html(makeStyle: Self.trainingConsentHTMLStyle),
                didOpenURL: { url in
                    didOpenURLHandler?(url)
                }
            )
        }()
        flowViewModel = .init(
            headerViewModel: nil,
            contentViewModel: .init(
                view: warmupView,
                inset: .zero
            ),
            buttons: buttons,
            buttonTopContentViewModel: buttonTopContentViewModel
        )
        super.init(sheetController: sheetController, analyticsScreenName: .selfieWarmup)
        didOpenURLHandler = { [weak self] url in
            self?.openInSafariViewController(url: url)
        }
        didTapButtonHandler = { [weak self] buttonIndex, trainingConsent in
            self?.startSelfieCapture(tappedButtonIndex: buttonIndex, trainingConsent: trainingConsent)
        }
        configure(
            backButtonTitle: nil,
            viewModel: flowViewModel
        )
    }

    required init?(
        coder: NSCoder
    ) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // The user came back from the selfie screen, so enable the buttons again.
        guard isStartingSelfieCapture else { return }
        isStartingSelfieCapture = false
        configure(backButtonTitle: nil, viewModel: flowViewModel)
    }
}

private extension SelfieWarmupViewController {
    func startSelfieCapture(tappedButtonIndex: Int, trainingConsent: Bool?) {
        // The face model can still be downloading. Show a spinner, and ignore more taps:
        // each tap would open one more selfie screen when the model is ready.
        guard !isStartingSelfieCapture else { return }
        isStartingSelfieCapture = true
        configure(
            backButtonTitle: nil,
            viewModel: .init(
                headerViewModel: flowViewModel.headerViewModel,
                contentViewModel: flowViewModel.contentViewModel,
                buttons: flowViewModel.buttons.enumerated().map { index, button in
                    .init(
                        text: button.text,
                        state: index == tappedButtonIndex ? .loading : .disabled,
                        isPrimary: button.isPrimary,
                        didTap: {}
                    )
                },
                buttonTopContentViewModel: flowViewModel.buttonTopContentViewModel
            )
        )
        sheetController?.transitionToSelfieCapture(trainingConsent: trainingConsent)
    }

    static func trainingConsentHTMLText(_ trainingConsentText: String) -> String {
        return """
            <b>\(String.Localized.selfieWarmupTrainingConsentTitle)</b><br/><br/>\(trainingConsentText)
            """
    }

    static func trainingConsentHTMLStyle() -> HTMLStyle {
        let contentColor = IdentityUI.htmlLineTextColor
        return .init(
            bodyFont: IdentityUI.preferredFont(forTextStyle: .caption1),
            bodyColor: contentColor,
            isLinkUnderlined: true,
            shouldCenterText: true,
            linkColor: contentColor
        )
    }
}
