//
//  IdentityVerificationSheet.swift
//  StripeIdentity
//
//  Created by Mel Ludowise on 3/3/21.
//  Copyright © 2021 Stripe, Inc. All rights reserved.
//

@_spi(InternalOnlyAPI) import StripeCore
@_spi(InternalOnlyAPI) import StripeUICore
import UIKit

/// A drop-in class that presents a sheet for a user to verify their identity.
/// This class is in beta; see https://stripe.com/docs/identity for access
final public class IdentityVerificationSheet {
    /// The result of an attempt to finish an identity verification flow
    @frozen public enum VerificationFlowResult {
        /// User completed the verification flow
        case flowCompleted
        /// User canceled out of the flow or declined to give consent
        case flowCanceled
        /// Failed with error
        case flowFailed(error: Error)
    }

    /// Configuration for an IdentityVerificationSheet
    public struct Configuration {
        /// The appearance of primary action buttons throughout the native verification flow.
        @_spi(InternalOnlyAPI) public enum PrimaryButtonStyle {
            /// Uses the app's tint color.
            case `default`
            /// Uses the supplied background and text colors, and an optional minimum height.
            /// Provide dynamic colors to support different colors in light and dark mode.
            case custom(backgroundColor: UIColor, textColor: UIColor, height: CGFloat? = nil)
        }

        /// The appearance of secondary action buttons throughout the native verification flow.
        @_spi(InternalOnlyAPI) public enum SecondaryButtonStyle {
            /// Uses the default secondary button appearance.
            case `default`
            /// Uses the supplied background and text colors, and an optional minimum height.
            /// Provide dynamic colors to support different colors in light and dark mode.
            case custom(backgroundColor: UIColor, textColor: UIColor, height: CGFloat? = nil)
        }

        /// Configuration for the biometric consent screen.
        @_spi(InternalOnlyAPI) public struct BiometricConsentConfiguration {
            /// Whether to hide the branding header above the consent title.
            public var hideBrandingHeader: Bool

            /// Whether to hide the decline button on the consent welcome screen.
            public var hideDeclineButton: Bool

            /// Initializes a biometric consent configuration.
            /// - Parameters:
            ///   - hideBrandingHeader: Whether to hide the branding header above the consent title.
            ///   - hideDeclineButton: Whether to hide the decline button on the consent welcome screen.
            public init(
                hideBrandingHeader: Bool,
                hideDeclineButton: Bool = false
            ) {
                self.hideBrandingHeader = hideBrandingHeader
                self.hideDeclineButton = hideDeclineButton
            }
        }

        /// An image of your customer-facing business logo.
        ///
        /// - Note: The recommended image size is 32 x 32 points. The image will be
        /// displayed in both light and dark modes, if the app supports it. Use a
        /// dynamic UIImage to support different images in light vs dark mode.
        public var brandLogo: UIImage
        /// Optional background color for the native flow's primary action buttons.
        /// Their text is black or white, whichever contrasts more with this color.
        public var brandColor: UIColor?

        /// The style of primary action buttons throughout the native verification flow.
        /// Disabled buttons retain the default disabled appearance. Secondary buttons are unaffected.
        @_spi(InternalOnlyAPI) public var primaryButtonStyle: PrimaryButtonStyle = .default

        /// The style of secondary action buttons throughout the native verification flow.
        /// Disabled buttons retain the default disabled appearance. Primary buttons are unaffected.
        @_spi(InternalOnlyAPI) public var secondaryButtonStyle: SecondaryButtonStyle = .default

        /// Configuration for the biometric consent screen.
        ///
        /// When `nil`, the biometric consent screen uses its default layout.
        @_spi(InternalOnlyAPI) public var biometricConsent: BiometricConsentConfiguration?

        /// Initializes a Configuration.
        /// - Parameters:
        ///   - brandLogo: An image of your customer-facing business logo.
        ///     The recommended image size is 32 x 32 points. The image will be
        ///     displayed in both light and dark modes, if the app supports it.
        public init(brandLogo: UIImage) {
            self.init(brandLogo: brandLogo, brandColor: nil)
        }

        /// Initializes a Configuration with a primary action button color.
        /// - Parameters:
        ///   - brandLogo: An image of your customer-facing business logo.
        ///     The recommended image size is 32 x 32 points. The image will be
        ///     displayed in both light and dark modes, if the app supports it.
        ///   - brandColor: Optional background color for the native flow's primary action buttons.
        public init(
            brandLogo: UIImage,
            brandColor: UIColor?
        ) {
            self.brandLogo = brandLogo
            self.brandColor = brandColor
            self.biometricConsent = nil
        }

        /// The primary button style the native flow uses. `brandColor`, when set, replaces the
        /// colors of `primaryButtonStyle` and keeps its height.
        var resolvedPrimaryButtonStyle: PrimaryButtonStyle {
            guard let brandColor else {
                return primaryButtonStyle
            }
            var height: CGFloat?
            if case let .custom(_, _, customHeight) = primaryButtonStyle {
                height = customHeight
            }
            let textColor = UIColor { traitCollection in
                let backgroundColor = brandColor.resolvedColor(with: traitCollection)
                return backgroundColor.contrastRatio(to: .black) > backgroundColor.contrastRatio(to: .white)
                    ? .black
                    : .white
            }
            return .custom(backgroundColor: brandColor, textColor: textColor, height: height)
        }
    }

    /// The client secret of the Stripe VerificationSession object.
    /// See https://stripe.com/docs/api/identity/verification_sessions
    public let verificationSessionClientSecret: String

    // TODO(mludowise|IDPROD-2542): Make non-optional when native component
    // experience is ready for release.
    // This is required to be non-null for native experience.
    let verificationSheetController: VerificationSheetControllerProtocol?

    /// Initializes a web-based `IdentityVerificationSheet`.
    ///
    /// - Parameters:
    ///   - verificationSessionClientSecret: The [client secret](https://stripe.com/docs/api/identity/verification_sessions) of a Stripe VerificationSession object.
    public convenience init(
        verificationSessionClientSecret: String
    ) {
        self.init(
            verificationSessionClientSecret: verificationSessionClientSecret,
            verificationSheetController: nil,
            analyticsClient: STPAnalyticsClient.sharedClient
        )
    }

    /// Initializes an `IdentityVerificationSheet` from native iOS components.
    ///
    /// - Note: This initializer and creating an ephemeral key for a
    /// VerificationSession is available on an invite only basis. Please contact
    /// [support+identity@stripe.com](mailto:support+identity@stripe.com) to learn
    /// more.
    ///
    /// - Parameters:
    ///   - verificationSessionId: The id of a Stripe [VerificationSession](https://stripe.com/docs/api/identity/verification_sessions) object.
    ///   - ephemeralKeySecret: A short-lived token that allows the SDK to access a [VerificationSession](https://stripe.com/docs/api/identity/verification_sessions) object.
    ///   - configuration: Configuration for the `IdentityVerificationSheet` including your brand logo.
    public convenience init(
        verificationSessionId: String,
        ephemeralKeySecret: String,
        configuration: Configuration
    ) {
        self.init(
            verificationSessionClientSecret: "",
            verificationSheetController: VerificationSheetController(
                apiClient: IdentityAPIClientImpl(
                    verificationSessionId: verificationSessionId,
                    ephemeralKeySecret: ephemeralKeySecret
                ),
                flowController: VerificationSheetFlowController(
                    configuration: configuration
                ),
                mlModelLoader: IdentityMLModelLoader(),
                analyticsClient: IdentityAnalyticsClient(
                    verificationSessionId: verificationSessionId
                )
            ),
            analyticsClient: STPAnalyticsClient.sharedClient
        )
    }

    init(
        verificationSessionClientSecret: String,
        verificationSheetController: VerificationSheetControllerProtocol?,
        analyticsClient: STPAnalyticsClientProtocol
    ) {
        self.verificationSessionClientSecret = verificationSessionClientSecret
        self.clientSecret = VerificationClientSecret(string: verificationSessionClientSecret)
        self.verificationSheetController = verificationSheetController
        self.analyticsClient = analyticsClient

        analyticsClient.addClass(toProductUsageIfNecessary: IdentityVerificationSheet.self)
        verificationSheetController?.delegate = self
    }

    /// Presents a sheet for a customer to verify their identity.
    /// - Parameters:
    ///   - presentingViewController: The view controller to present the identity verification sheet.
    ///   - completion: Called with the result of the verification session after the identity verification sheet is dismissed.
    public func present(
        from presentingViewController: UIViewController,
        completion: @escaping (VerificationFlowResult) -> Void
    ) {
        guard !isEmbedded else {
            completion(.flowFailed(error: IdentityVerificationSheetError.unknown(
                debugDescription: "An embedded identity verification sheet cannot be presented again"
            )))
            return
        }
        hasStarted = true
        if let sheetController = verificationSheetController {
            sheetController.analyticsClient.startTrackingTimeToScreen(from: nil, sheetController: sheetController)
        }

        // The caller does not need to keep the sheet alive after presenting it.
        self.completion = { result in
            withExtendedLifetime(self) { completion(result) }
        }

        // Guard against basic user error
        guard presentingViewController.presentedViewController == nil else {
            assertionFailure("presentingViewController is already presenting a view controller")
            let error = IdentityVerificationSheetError.unknown(
                debugDescription: "presentingViewController is already presenting a view controller"
            )
            finish(.flowFailed(error: error))
            return
        }

        // Navigation Controller to present
        let navigationController: UINavigationController

        // VS id used to log analytics
        let verificationSessionId: String

        if let verificationSheetController = verificationSheetController {
            // Use native UI
            verificationSessionId = verificationSheetController.apiClient.verificationSessionId
            navigationController = verificationSheetController.flowController.navigationController
            verificationSheetController.loadAndUpdateUI(skipTestMode: false)

            verificationSheetController.analyticsClient.logSheetPresented(sheetController: verificationSheetController)
        } else {
            // Validate client secret
            guard let clientSecret = clientSecret else {
                finish(.flowFailed(error: IdentityVerificationSheetError.invalidClientSecret))
                return
            }

            verificationSessionId = clientSecret.verificationSessionId

            navigationController = VerificationFlowWebViewController.makeInNavigationController(
                clientSecret: clientSecret,
                delegate: self
            )
            analyticsClient.log(
                analytic: VerificationSheetPresentedAnalytic(
                    verificationSessionId: verificationSessionId
                ),
                apiClient: .shared
            )
        }
        presentingViewController.present(navigationController, animated: true)
    }

    /// Starts a native verification flow and returns its navigation controller for the caller to host.
    /// Create a new sheet for each attempt and retain it until completion. The caller owns removal of
    /// the view controller, and must call `cancelEmbeddedFlow()` if it removes it before completion.
    @MainActor @_spi(InternalOnlyAPI) public func makeEmbeddedViewController(
        completion: @escaping (VerificationFlowResult) -> Void
    ) throws -> UIViewController {
        guard let sheetController = verificationSheetController,
            let navigationController = sheetController.flowController.navigationController as? IdentityFlowNavigationController
        else {
            throw IdentityVerificationSheetError.unknown(debugDescription: "Embedding requires a native identity verification sheet")
        }
        guard !hasStarted else {
            throw IdentityVerificationSheetError.unknown(debugDescription: "Create a new identity verification sheet before embedding")
        }

        hasStarted = true
        isEmbedded = true
        navigationController.isEmbedded = true
        navigationController.modalPresentationStyle = .automatic
        self.completion = completion
        sheetController.analyticsClient.startTrackingTimeToScreen(from: nil, sheetController: sheetController)
        sheetController.analyticsClient.logSheetPresented(sheetController: sheetController)
        sheetController.loadAndUpdateUI(skipTestMode: false)
        return navigationController
    }

    /// Cancels an embedded flow when the caller removes its view controller.
    @MainActor @_spi(InternalOnlyAPI) public func cancelEmbeddedFlow() {
        if isEmbedded {
            finish(.flowCanceled)
        }
    }

    // MARK: - Private

    /// Analytics client to use for logging analytics
    /// TODO(mludowise|IDPROD-2542): Delete when deprecating web experience
    private let analyticsClient: STPAnalyticsClientProtocol

    /// Completion block called when the sheet is closed or fails to open
    private var completion: ((VerificationFlowResult) -> Void)?
    private var hasStarted = false
    private var isEmbedded = false

    /// Parsed client secret string
    private let clientSecret: VerificationClientSecret?

    private func finish(_ result: VerificationFlowResult) {
        guard let completion else { return }
        self.completion = nil

        if let sheetController = verificationSheetController {
            sheetController.analyticsClient.logSheetClosedFailedOrCanceled(
                result: result,
                sheetController: sheetController
            )
        } else {
            analyticsClient.log(
                analytic: VerificationSheetCompletionAnalytic.make(
                    verificationSessionId: clientSecret?.verificationSessionId,
                    sessionResult: result
                ),
                apiClient: .shared
            )
        }
        completion(result)
    }

    // MARK: - Simulator Mocking

    #if targetEnvironment(simulator)
        /// When running on the simulator, mocks the camera output for document scanning with these images
        public static var simulatorDocumentCameraImages: [UIImage] = []
        /// When running on the simulator, mocks the camera output for selfie scanning with these images
        public static var simulatorSelfieCameraImages: [UIImage] = []
    #endif

    // MARK: - API Mocking

}

// MARK: - VerificationFlowWebViewControllerDelegate

extension IdentityVerificationSheet: VerificationFlowWebViewControllerDelegate {
    func verificationFlowWebViewController(
        _ viewController: VerificationFlowWebViewController,
        didFinish result: VerificationFlowResult
    ) {
        finish(result)
    }
}

// MARK: - VerificationSheetControllerDelegate

extension IdentityVerificationSheet: VerificationSheetControllerDelegate {
    func verificationSheetController(
        _ controller: VerificationSheetControllerProtocol,
        didFinish result: VerificationFlowResult
    ) {
        finish(result)
    }
}

// MARK: - STPAnalyticsProtocol

/// :nodoc:
@_spi(InternalOnlyAPI) extension IdentityVerificationSheet: STPAnalyticsProtocol {
    @_spi(InternalOnlyAPI) public static var stp_analyticsIdentifier = "IdentityVerificationSheet"
}
