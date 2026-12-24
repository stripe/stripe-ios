//
//  SuccessViewController.swift
//  StripeIdentity
//
//  Created by Mel Ludowise on 11/16/21.
//  Copyright © 2021 Stripe, Inc. All rights reserved.
//

@_spi(InternalOnlyAPI) import StripeCore
@_spi(InternalOnlyAPI) import StripeUICore
import UIKit

final class SuccessViewController: IdentityFlowViewController {

    private enum Styling {
        static let iconSize = CGSize(width: 32, height: 32)
    }

    private let htmlView = HTMLViewWithIconLabels()

    init(
        successContent: StripeAPI.VerificationPageStaticContentTextPage,
        sheetController: VerificationSheetControllerProtocol
    ) {
        super.init(
            sheetController: sheetController,
            analyticsScreenName: .success,
            shouldShowCancelButton: false
        )

        do {
            // In practice, this shouldn't throw an error since HTML copy will
            // be vetted. But in the event that an error occurs parsing the HTML,
            // body text will be empty but user will still see success title and
            // button.
            try htmlView.configure(
                with: .init(
                    bodyHtmlString: successContent.body,
                    shouldCenterBodyText: true,
                    didOpenURL: { [weak self] url in
                        self?.openInSafariViewController(url: url)
                    }
                )
            )
        } catch {
            sheetController.analyticsClient.logGenericError(error: error, sheetController: sheetController)
        }

        let clockIcon = Image.iconClock.makeImage(template: true)
        let largeClockIcon = clockIcon.resized(to: Styling.iconSize) ?? clockIcon
        var flowViewModel = IdentityFlowView.ViewModel(
            headerViewModel: .init(
                backgroundColor: .systemBackground,
                headerType: .banner(
                    iconViewModel: .init(
                        iconType: .plain,
                        iconImage: largeClockIcon,
                        iconImageContentMode: .center,
                        iconTintColor: .white,
                        shouldIconBackgroundMatchTintColor: true,
                        useLargeIcon: true
                    )
                ),
                titleText: successContent.title
            ),
            contentView: htmlView,
            buttonText: successContent.buttonText,
            didTapButton: { [weak self] in
                self?.didTapButton()
            }
        )
        flowViewModel.flowViewDelegate = self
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
}

extension SuccessViewController {
    fileprivate func didTapButton() {
        finishIdentityFlow()
    }
}

extension SuccessViewController: IdentityFlowViewDelegate {
    func scrollViewFullyLaidOut(_ scrollView: UIScrollView) {
        let availableHeight = scrollView.bounds.height - scrollView.adjustedContentInset.bottom
        let centeredTopInset = max(0, (availableHeight - scrollView.contentSize.height) / 2)

        guard scrollView.contentSize.height > 0, scrollView.contentInset.top != centeredTopInset else {
            return
        }

        scrollView.contentInset.top = centeredTopInset
        scrollView.verticalScrollIndicatorInsets.top = centeredTopInset
        scrollView.contentOffset.y = -scrollView.adjustedContentInset.top
    }
}
