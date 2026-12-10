//
//  HostController.swift
//  StripeFinancialConnections
//
//  Created by Vardges Avetisyan on 6/3/22.
//

@_spi(InternalOnlyAPI) import StripeCore
import UIKit

/// An internal result type that helps us handle both
/// Financial Connections and Instant Debits
@_spi(InternalOnlyAPI) public enum HostControllerResult {
    case completed(Completed)
    case failed(error: Error)
    case canceled

    @_spi(InternalOnlyAPI) public enum Completed {
        case financialConnections(StripeAPI.FinancialConnectionsSession)
        case instantDebits(InstantDebitsLinkedBank)
        case linkedAccount(id: String)
        case paymentDetails(id: String)
    }

    var linkAccountSessionId: String? {
        guard case .completed(let completed) = self else { return nil }
        switch completed {
        case .financialConnections(let session):
            return session.id
        case .instantDebits(let linkedBank):
            return linkedBank.linkAccountSessionId
        case .linkedAccount(let id):
            return id
        case .paymentDetails:
            return nil
        }
    }
}

extension HostControllerResult {

    /// Updates the `HostControllerResult` from the manifest to populate any fields that aren't part of the actual API response,
    /// but that are still necessary to produce the correct result in the host surface.
    ///
    /// - Parameter microdepositsVerified: Whether the customer verified a manually entered bank account
    ///   with instant microdeposits during the session.
    func updateWith(
        _ manifest: FinancialConnectionsSessionManifest,
        microdepositsVerified: Bool = false
    ) -> Self {
        guard case .completed(.financialConnections(let session)) = self else {
            return self
        }

        let instantlyVerified = !manifest.manualEntryUsesMicrodeposits || microdepositsVerified

        let updatedSession = StripeAPI.FinancialConnectionsSession(
            clientSecret: session.clientSecret,
            id: session.id,
            accounts: session.accounts,
            livemode: session.livemode,
            paymentAccount: session.paymentAccount?.setInstantlyVerifiedIfNeeded(instantlyVerified),
            bankAccountToken: session.bankAccountToken,
            status: session.status,
            statusDetails: session.statusDetails
        )

        return .completed(.financialConnections(updatedSession))
    }
}

private extension StripeAPI.FinancialConnectionsSession.PaymentAccount {

    func setInstantlyVerifiedIfNeeded(_ value: Bool) -> Self {
        guard case .bankAccount(var bankAccount) = self else {
            return self
        }

        bankAccount.instantlyVerified = value
        return .bankAccount(bankAccount)
    }
}

protocol HostControllerDelegate: AnyObject {

    func hostController(
        _ hostController: HostController,
        viewController: UIViewController,
        didFinish result: HostControllerResult,
        linkAccountSessionId: String?
    )

    func hostController(
        _ hostController: HostController,
        didReceiveEvent event: FinancialConnectionsEvent
    )
}

class HostController {

    // MARK: - Properties

    private let apiClient: any FinancialConnectionsAPI
    private let clientSecret: String
    private let returnURL: String?
    private let configuration: FinancialConnectionsSheet.Configuration
    private let elementsSessionContext: ElementsSessionContext?
    private let preCollectedConsent: FinancialConnectionsPreCollectedConsent?
    private let analyticsClient: FinancialConnectionsAnalyticsClient
    private let analyticsClientV1: STPAnalyticsClientProtocol

    private var nativeFlowController: NativeFlowController?
    private var linkAccountSessionId: String?
    lazy var hostViewController = HostViewController(
        analyticsClientV1: analyticsClientV1,
        clientSecret: clientSecret,
        returnURL: returnURL,
        apiClient: apiClient,
        preCollectedConsent: preCollectedConsent,
        delegate: self
    )
    lazy var navigationController: FinancialConnectionsNavigationController = {
        let navigationController = FinancialConnectionsNavigationController(rootViewController: hostViewController)
        configuration.style.configure(navigationController)
        return navigationController
    }()

    weak var delegate: HostControllerDelegate?

    // MARK: - Init

    init(
        apiClient: any FinancialConnectionsAPI,
        analyticsClientV1: STPAnalyticsClientProtocol,
        clientSecret: String,
        returnURL: String?,
        configuration: FinancialConnectionsSheet.Configuration,
        elementsSessionContext: ElementsSessionContext?,
        preCollectedConsent: FinancialConnectionsPreCollectedConsent?,
        publishableKey: String?,
        stripeAccount: String?,
        analyticsClient: FinancialConnectionsAnalyticsClient = FinancialConnectionsAnalyticsClient()
    ) {
        self.apiClient = apiClient
        self.analyticsClientV1 = analyticsClientV1
        self.clientSecret = clientSecret
        self.returnURL = returnURL
        self.configuration = configuration
        self.elementsSessionContext = elementsSessionContext
        self.preCollectedConsent = preCollectedConsent
        self.analyticsClient = analyticsClient
        analyticsClient.setAdditionalParameters(
            publishableKey: publishableKey,
            stripeAccount: stripeAccount
        )
        analyticsClient.delegate = self
    }
}

// MARK: - HostViewControllerDelegate

extension HostController: HostViewControllerDelegate {

    func hostViewControllerDidFinish(_ viewController: HostViewController, lastError: Error?) {
        guard let error = lastError else {
            delegate?.hostController(
                self,
                viewController: viewController,
                didFinish: .canceled,
                linkAccountSessionId: linkAccountSessionId
            )
            return
        }

        delegate?.hostController(
            self,
            viewController: viewController,
            didFinish: .failed(error: error),
            linkAccountSessionId: linkAccountSessionId
        )
    }

    func hostViewController(
        _ viewController: HostViewController,
        didFetch synchronizePayload: FinancialConnectionsSynchronize
    ) {
        guard !synchronizePayload.manifest.id.isEmpty else {
            linkAccountSessionId = nil
            hostViewControllerDidFinish(
                viewController,
                lastError: FinancialConnectionsSheetError.unknown(
                    debugDescription: "The Financial Connections session is missing its identifier."
                )
            )
            return
        }
        self.linkAccountSessionId = synchronizePayload.manifest.id
        analyticsClient.setAdditionalParameters(fromManifest: synchronizePayload.manifest)
        publish(FinancialConnectionsEventPayload(name: .open))

        let flowRouter = FlowRouter(
            synchronizePayload: synchronizePayload,
            analyticsClient: analyticsClient
        )

        let flow = flowRouter.flow
        analyticsClientV1.log(
            analytic: FinancialConnectionsSheetFlowDetermined(
                linkAccountSessionId: synchronizePayload.manifest.id,
                flow: flow,
                killswitchActive: flowRouter.killswitchActive
            ),
            apiClient: apiClient.backingAPIClient
        )

        switch flow {
        case .webInstantDebits, .webFinancialConnections:
            continueWithWebFlow(synchronizePayload.manifest)
        case .nativeInstantDebits, .nativeFinancialConnections:
            continueWithNativeFlow(synchronizePayload)
        }
    }

    func hostViewController(
        _ hostViewController: HostViewController,
        didReceiveEvent event: FinancialConnectionsEventPayload
    ) {
        publish(event)
    }
}

// MARK: - Helpers

private extension HostController {

    func publish(_ payload: FinancialConnectionsEventPayload) {
        guard let linkAccountSessionId, !linkAccountSessionId.isEmpty else {
            return
        }
        let event = FinancialConnectionsEvent(
            name: payload.name,
            financialConnectionsSessionId: linkAccountSessionId,
            metadata: payload.metadata
        )
        analyticsClient.logExternalEvent(
            event,
            pane: FinancialConnectionsAnalyticsClient.paneFromViewController(navigationController.topViewController)
        )
        delegate?.hostController(self, didReceiveEvent: event)
    }

    func continueWithWebFlow(_ manifest: FinancialConnectionsSessionManifest, prefillDetails: WebPrefillDetails? = nil) {
        publish(FinancialConnectionsEventPayload(name: .flowLaunchedInBrowser))

        let accountFetcher = FinancialConnectionsAccountAPIFetcher(api: apiClient, clientSecret: clientSecret)
        let sessionFetcher = FinancialConnectionsSessionAPIFetcher(
            api: apiClient,
            clientSecret: clientSecret,
            accountFetcher: accountFetcher
        )
        let webFlowViewController = FinancialConnectionsWebFlowViewController(
            clientSecret: clientSecret,
            apiClient: apiClient,
            manifest: manifest,
            sessionFetcher: sessionFetcher,
            returnURL: returnURL,
            elementsSessionContext: elementsSessionContext,
            prefillDetailsOverride: prefillDetails
        )
        webFlowViewController.delegate = self
        navigationController.setViewControllers([webFlowViewController], animated: true)
    }

    func continueWithNativeFlow(_ synchronizePayload: FinancialConnectionsSynchronize) {
        navigationController.configureAppearanceForNative()

        let dataManager = NativeFlowAPIDataManager(
            manifest: synchronizePayload.manifest,
            configuration: configuration,
            visualUpdate: synchronizePayload.visual,
            returnURL: returnURL,
            consentPaneModel: synchronizePayload.text?.consentPane,
            accountPickerPane: synchronizePayload.text?.accountPickerPane,
            apiClient: apiClient,
            clientSecret: clientSecret,
            analyticsClient: analyticsClient,
            elementsSessionContext: elementsSessionContext
        )
        nativeFlowController = NativeFlowController(
            dataManager: dataManager,
            navigationController: navigationController
        )
        nativeFlowController?.delegate = self
        nativeFlowController?.startFlow()
    }
}

// MARK: - ConnectionsWebFlowViewControllerDelegate

extension HostController: FinancialConnectionsWebFlowViewControllerDelegate {

    func webFlowViewController(
        _ viewController: FinancialConnectionsWebFlowViewController,
        didFinish result: HostControllerResult
    ) {
        let linkAccountSessionId = result.linkAccountSessionId ?? linkAccountSessionId
        delegate?.hostController(
            self,
            viewController: viewController,
            didFinish: result,
            linkAccountSessionId: linkAccountSessionId
        )
    }

    func webFlowViewController(
        _ webFlowViewController: UIViewController,
        didReceiveEvent event: FinancialConnectionsEventPayload
    ) {
        publish(event)
    }
}

// MARK: - NativeFlowControllerDelegate

extension HostController: NativeFlowControllerDelegate {
    func nativeFlowController(
        _ nativeFlowController: NativeFlowController,
        didFinish result: HostControllerResult
    ) {
        guard let viewController = navigationController.topViewController else {
            assertionFailure("Navigation stack is empty")
            return
        }
        let linkAccountSessionId = result.linkAccountSessionId ?? linkAccountSessionId
        delegate?.hostController(
            self,
            viewController: viewController,
            didFinish: result,
            linkAccountSessionId: linkAccountSessionId
        )
    }

    func nativeFlowController(
        _ nativeFlowController: NativeFlowController,
        didReceiveEvent event: FinancialConnectionsEventPayload
    ) {
        publish(event)
    }

    func nativeFlowController(
        _ nativeFlowController: NativeFlowController,
        shouldLaunchWebFlow manifest: FinancialConnectionsSessionManifest,
        prefillDetails: WebPrefillDetails
    ) {
        continueWithWebFlow(manifest, prefillDetails: prefillDetails)
    }
}

// MARK: - FinancialConnectionsAnalyticsClientDelegate

extension HostController: FinancialConnectionsAnalyticsClientDelegate {

    func analyticsClient(
        _ analyticsClient: FinancialConnectionsAnalyticsClient,
        didReceiveEvent event: FinancialConnectionsEventPayload
    ) {
        publish(event)
    }
}
