//
//  DocumentWarmupViewController.swift
//  StripeIdentity
//
//  Created by Chen Cen on 11/6/23.
//

import Foundation
@_spi(InternalOnlyAPI) import StripeCore
@_spi(InternalOnlyAPI) import StripeUICore

final class DocumentWarmupViewController: IdentityFlowViewController {
    private let contentView: DocumentWarmupView
    private let offersDigitalIdUpload: Bool

    // Document capture opens only after the scanner models load, so block more taps until this screen shows again.
    private var tappedButtonIndex: Int? {
        didSet {
            configure(backButtonTitle: nil, viewModel: flowViewModel)
        }
    }

    var flowViewModel: IdentityFlowView.ViewModel {
        func button(
            _ index: Int,
            _ text: String,
            isPrimary: Bool = true,
            didTap: @escaping (VerificationSheetControllerProtocol) -> Void
        ) -> IdentityFlowView.ViewModel.Button {
            return .init(
                text: text,
                state: tappedButtonIndex.map { $0 == index ? .loading : .disabled } ?? .enabled,
                isPrimary: isPrimary,
                didTap: { [weak self] in
                    guard let self, let sheetController = self.sheetController else { return }
                    self.tappedButtonIndex = index
                    didTap(sheetController)
                }
            )
        }
        return .init(
            headerViewModel: nil,
            contentViewModel: .init(view: contentView, inset: nil),
            buttons: offersDigitalIdUpload
                ? [
                    button(0, String.Localized.uploadDigitalId) { sheetController in
                        sheetController.analyticsClient.logHaveDigitalIdClicked(sheetController: sheetController)
                        sheetController.transitionToDigitalIdUpload()
                    },
                    button(1, String.Localized.scanPhysicalId, isPrimary: false) { sheetController in
                        sheetController.analyticsClient.logHavePhysicalIdClicked(sheetController: sheetController)
                        sheetController.transitionToDocumentCapture()
                    },
                ]
                : [button(0, String.Localized.imReady) { $0.transitionToDocumentCapture() }],
            buttonTopContentViewModel: offersDigitalIdUpload
                ? nil
                : .init(
                    text: String.Localized.documentFrontWarmupBody,
                    style: .plainText(
                        font: IdentityUI.instructionsFont,
                        textColor: IdentityUI.textColor
                    ),
                    didOpenURL: { _ in }
                )
        )
    }

    init(
        sheetController: VerificationSheetControllerProtocol,
        staticContent: StripeAPI.VerificationPageStaticContentDocumentSelectPage,
        offersDigitalIdUpload: Bool
    ) throws {
        contentView = DocumentWarmupView(
            staticContent: staticContent,
            offersDigitalIdUpload: offersDigitalIdUpload
        )
        self.offersDigitalIdUpload = offersDigitalIdUpload
        super.init(
            sheetController: sheetController,
            analyticsScreenName: offersDigitalIdUpload ? .documentChooseId : .documentWarmup
        )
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
        tappedButtonIndex = nil
    }
}
