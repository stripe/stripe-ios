//
//  CheckoutElementsController.swift
//  StripePaymentSheet
//
//  Created by Nick Porter on 2/25/26.
//  Copyright © 2026 Stripe, Inc. All rights reserved.
//

import Combine
import Foundation
@_spi(InternalOnlyAPI) import StripeApplePay
@_spi(InternalOnlyAPI) import StripeCore
@_spi(InternalOnlyAPI) import StripePayments
import UIKit

/// Use this class to build a [Checkout elements](todo) integration.
/// It manages a CheckoutSession object and UI elements (e.g. PaymentElement, ShippingAddressElement).
@_spi(ReactNativeSDK)
@_spi(CheckoutSessionPreview)
@MainActor
public final class CheckoutElementsController: ObservableObject {
    // MARK: - Public Properties

    /// True while a Checkout Session update or confirmation is in progress or queued.
    /// Use this to disable interactive UI e.g. your buy button.
    @Published public internal(set) var isUpdating: Bool = false {
        didSet {
            expressCheckoutElement?.uiView.setEnabled(!isUpdating)
        }
    }

    /// The Session object is a view of the Checkout Session API object and represents your customer's session in your checkout flow.
    @Published public private(set) var session: Session

    /// The configuration supplied at initialization.
    let configuration: Configuration

    // MARK: - Internal Properties

    /// The PaymentElement for this CheckoutElementsController instance
    private(set) var paymentElement: PaymentElement?

    /// The ExpressCheckoutElement for this CheckoutElementsController instance.
    private var expressCheckoutElement: ExpressCheckoutElement?

    /// The CurrencySelectorElement for this CheckoutElementsController instance, when Adaptive Pricing is available.
    private var currencySelectorElement: CurrencySelectorElement?

    /// The ShippingAddressElement for this CheckoutElementsController instance.
    private let shippingAddressElement: ShippingAddressElement?

    private(set) var confirmationChallenge: ConfirmationChallenge?

    let clientSecret: String
    let apiClient: STPAPIClient
    let analyticsHelper: CheckoutElementsControllerAnalyticsHelper
    let experimentAnalyticsHelper: ExperimentAnalyticsHelper
    lazy var paymentHandler: STPPaymentHandler = STPPaymentHandler(apiClient: apiClient)
    var effectiveMerchantDisplayName: String {
        configuration.merchantDisplayName ?? session.businessName ?? Bundle.displayName ?? ""
    }

    /// Serial queue of in-flight session updates. Each task waits for the previous task before running.
    var pendingOperations: [Task<Void, Error>] = [] {
        didSet {
            // If the queue has gone from empty to non-empty, we set
            //  isUpdating to true. We avoid setting it if the queue
            //  was already non-empty to prevent duplicate loading emissions.
            if !pendingOperations.isEmpty && !isUpdating {
                isUpdating = true
            }

            // If the queue has gone from non-empty to empty, we set
            //  isUpdating to false. There shouldn't be a situation in
            //  which the isUpdating is already false, but we check just in case.
            if pendingOperations.isEmpty && isUpdating {
                isUpdating = false
            }
        }
    }

    /// Guards confirmation across Payment Element and Express Checkout entry points.
    var confirmationInProgress = false

    /// The last tax region successfully sent by this CheckoutElementsController.
    var currentTaxRegion: Address?

    /// Default timeout used by ``awaitPendingOperations(timeout:)``.
    nonisolated static let defaultPendingOperationsTimeout: TimeInterval = 30

    /// Timeout enforced on the merchant's closure in ``runServerUpdate(_:)``.
    nonisolated static let serverUpdateTimeout: TimeInterval = 20

    // MARK: - Initialization

    /// Initializes a CheckoutElementsController instance
    public convenience init(configuration: Configuration) async throws {
        try await self.init(
            configuration: configuration,
            experimentAnalyticsHelper: ExperimentAnalyticsHelper(integrationShape: .checkoutElements)
        )
    }

    /// Allows injecting experiment analytics for testing.
    init(configuration: Configuration, experimentAnalyticsHelper: ExperimentAnalyticsHelper) async throws {
        // TODO(MOBILESDK-5054): Own the analytics session in the surface's analytics helper and pass it to other consumers
        // instead of using a singleton.
        AnalyticsHelper.shared.generateSessionID()
        // Register the Checkout SDK before logging init.started, so it and every later event report checkout_elements in product_usage.
        STPAnalyticsClient.sharedClient.addClass(toProductUsageIfNecessary: CheckoutElementsController.self)
        let clientSecret = configuration.clientSecret
        let analyticsHelper = CheckoutElementsControllerAnalyticsHelper(
            apiClient: configuration.apiClient,
            checkoutSessionId: clientSecret.contains("_secret_") ? Self.extractSessionId(from: clientSecret) : ""
        )
        self.analyticsHelper = analyticsHelper
        self.experimentAnalyticsHelper = experimentAnalyticsHelper
        let configurationParams = configuration.checkoutAnalyticsPayload
        let startedAction = analyticsHelper.logStarted(.initialize, additionalParams: configurationParams)
        guard !clientSecret.isEmpty else {
            analyticsHelper.logFailed(startedAction, error: CheckoutError.invalidClientSecret, additionalParams: configurationParams)
            throw CheckoutError.invalidClientSecret
        }
        #if DEBUG
        configuration.validateReturnURL()
        #endif
        assert(!configuration.apiClient.publishableKeyIsUserKey, "Dashboard isn't supported.")
        self.clientSecret = configuration.clientSecret
        self.configuration = configuration
        self.apiClient = configuration.apiClient

        var analyticsSession: Session?
        do {
            // 1. Initialize the session
            let session = try await CheckoutElementsControllerLoader.initCheckoutSession(configuration: configuration)
            self.session = session
            analyticsSession = session

            // 2. Initialize SAE first so it can normalize the default shipping address before we apply it to the session.
            let (shippingAddressElement, normalizedDefaultShippingAddress) = await Self.makeShippingAddressElement(
                configuration: configuration,
                session: session
            )
            self.shippingAddressElement = shippingAddressElement
            self.shippingAddressElement?.delegate = self
            defer { analyticsSession = self.session }

            // 3. Apply defaults; note this can trigger tax updates that change the session total.
            try await applyDefaults(shippingAddress: normalizedDefaultShippingAddress)

            // 4. Resolve Link before evaluating experiments that depend on its login state.
            await CheckoutElementsControllerLoader.loadLink(
                session: self.session,
                configuration: configuration,
                analyticsHelper: experimentAnalyticsHelper
            )

            // 5. The session and Link account are now finalized - do post-session-change stuff.
            let handleSessionChangeResult = CheckoutElementsControllerLoader.handleSessionChange(checkout: self, isUpdate: false)
            confirmationChallenge = handleSessionChangeResult.confirmationChallenge
            CheckoutElementsControllerLoader.logStripeBalanceUnsupportedIfNeeded(checkout: self)

            CheckoutElementsControllerLoader.logLinkAvailability(
                session: self.session,
                configuration: configuration,
                paymentElementConfiguration: handleSessionChangeResult.paymentElement?.flowController.configuration
            )
            // 6. Initialize PE
            if let paymentElementInitParameters = handleSessionChangeResult.paymentElement {
                self.paymentElement = try PaymentElement(
                    checkout: self,
                    flowControllerInitParameters: paymentElementInitParameters.flowController,
                    embeddedPaymentElementInitParameters: paymentElementInitParameters.embedded
                )
                // The initial payment selection's billing address may require another tax update.
                try await syncBillingAddress(from: paymentElement?.embeddedPaymentElement._paymentOption?.checkoutBillingDetails)
            }

            // 7. Initialize remaining elements
            let sessionSource = CheckoutSessionSource(initialSession: self.session, sessionPublisher: $session)

            if let expressCheckoutElementConfiguration = configuration.expressCheckoutElement {
                self.expressCheckoutElement = ExpressCheckoutElement(
                    sessionSource: sessionSource,
                    configuration: expressCheckoutElementConfiguration,
                    userInterfaceStyle: configuration.userInterfaceStyle,
                    delegate: self,
                    apiClient: apiClient
                )
                self.expressCheckoutElement?.uiView.setEnabled(!isUpdating)
            }

            if let currencySelectorConfiguration = configuration.currencySelectorElement {
                self.currencySelectorElement = await CurrencySelectorElement(
                    sessionSource: sessionSource,
                    configuration: currencySelectorConfiguration,
                    userInterfaceStyle: configuration.userInterfaceStyle,
                    delegate: self
                )
            }
            var params = configurationParams
            params["ordered_lpms"] = paymentElement?.embeddedPaymentElement.loadResult.paymentMethodTypes.map { $0.identifier }.joined(separator: ",")
                ?? (configuration.expressCheckoutElement != nil
                    ? session.availableExpressCheckoutPaymentMethodsOrdered.map(\.rawValue).joined(separator: ",")
                    : nil)
            analyticsHelper.logSucceeded(startedAction, session: self.session, additionalParams: params)
        } catch {
            analyticsHelper.logFailed(startedAction, error: error, session: analyticsSession, additionalParams: configurationParams)
            throw CheckoutError.apiError(message: error.nonGenericDescription, underlyingError: error)
        }
    }

    private static func makeShippingAddressElement(
        configuration: Configuration,
        session: Session
    ) async -> (ShippingAddressElement?, Session.ShippingAddress?) {
        let defaultShippingAddress: Session.ShippingAddress?
        if let shippingDetails = configuration.defaults.shippingDetails,
           let address = shippingDetails.address {
            defaultShippingAddress = Session.ShippingAddress(
                name: shippingDetails.name,
                address: address
            )
        } else {
            defaultShippingAddress = nil
        }

        guard let shippingAddressElementConfiguration = configuration.shippingAddressElement else {
            return (nil, defaultShippingAddress)
        }

        // Initialize the SAE with the raw default so its form can normalize the address.
        let shippingAddressElement = ShippingAddressElement(
            configuration: shippingAddressElementConfiguration,
            userInterfaceStyle: configuration.userInterfaceStyle,
            initialShippingAddress: defaultShippingAddress ?? session.shippingAddress,
            allowedCountries: session.allowedShippingCountries,
            checkoutSessionId: session.id,
            apiClient: configuration.apiClient,
            useAutocompleteEndpoints: session.elementsSession.shouldUseAutocompleteProxyEndpoints
        )
        let normalizedDefaultShippingAddress: Session.ShippingAddress?
        if defaultShippingAddress != nil {
            normalizedDefaultShippingAddress = await shippingAddressElement.normalizedInitialShippingAddress()
        } else {
            normalizedDefaultShippingAddress = nil
        }

        return (shippingAddressElement, normalizedDefaultShippingAddress)
    }

    // MARK: - Customer

    /// Deletes all persisted authentication state associated with a customer.
    ///
    /// You must call this method when the user logs out from your app.
    /// This will ensure that any persisted authentication state in CheckoutElementsController
    /// is also cleared during logout.
    nonisolated public static func clearLocalCustomerData() {
        // Merchants can call this before initializing CheckoutElementsController, so register the Checkout SDK here too.
        STPAnalyticsClient.sharedClient.addClass(toProductUsageIfNecessary: CheckoutElementsController.self)
        STPAnalyticsClient.sharedClient.log(
            analytic: PaymentSheetAnalytic(event: .checkoutElementsClearLocalCustomerData, additionalParams: [:])
        )
        LinkAccountContext.shared.resetCustomer()
    }

    // MARK: - Payment Option

    /// Clears the currently selected payment option.
    public func clearPaymentOption() async throws {
        analyticsHelper.logClearPaymentOption(session: session)
        try await paymentElement?.clearPaymentOption()
    }

    // MARK: - Email

    /// Use this method to update the Customer's email address.
    /// - Important: You cannot use this method if the Checkout Session was created with
    ///   `customer_email` or a Customer with an email. Those emails are immutable.
    public func updateEmail(_ email: String?) async throws {
        try await analyticsHelper.track(.updateEmail, checkout: self) {
            try await enqueueSessionUpdate {
                guard self.canSetLocalEmail() else { return }
                guard self.session.localState.email != email else { return }
                try self.requireSheetNotPresented()
                // Look up the new email in Link before the Payment Element is rebuilt, so Link UI and Link flows use
                // the new email's Link account instead of the one looked up for the previous email.
                var sessionWithUpdatedEmail = self.session
                sessionWithUpdatedEmail.localState.email = email
                await CheckoutElementsControllerLoader.loadLink(
                    session: sessionWithUpdatedEmail,
                    configuration: self.configuration,
                    analyticsHelper: self.experimentAnalyticsHelper
                )
                try await self.performUnqueuedUpdate(mutateLocalState: { localState in
                    localState.email = email
                })
            }
        }
    }

    // MARK: - Addresses

    /// Updates the billing tax region for this checkout, if billing is the session's tax address source.
    ///
    /// If automatic tax is enabled and the tax address source is "billing",
    /// the address is sent to the server to compute updated tax amounts.
    ///
    /// - Parameter address: The billing address to use for tax calculation. Pass `nil` when
    ///   removing the selected payment option's billing address.
    /// - Throws: ``CheckoutError`` if the session is not open, or if
    ///   the server request fails.
    func updateBillingTaxRegionIfNecessary(
        address: Address?,
        canUpdateWhileSheetPresented: Bool = false,
        source: CheckoutElementsControllerAnalyticsHelper.InvocationSource = .merchant
    ) async throws {
        let startedAction = analyticsHelper.logStarted(.updateBillingAddress, session: session, additionalParams: ["invocation_source": source.rawValue])
        var didRequestTaxUpdate = false
        var failure: Error?
        defer {
            analyticsHelper.logAddressUpdateFinished(startedAction, session: session, source: source, didRequestTaxUpdate: didRequestTaxUpdate, error: failure)
        }
        do {
            guard session.shouldSendTaxRegion(for: "billing") else { return }
            try await performQueuedUpdate(
                .setTaxRegion(address),
                canUpdateWhileSheetPresented: canUpdateWhileSheetPresented,
                onRequest: { didRequestTaxUpdate = true }
            )
        } catch {
            failure = error
            throw error
        }
    }

    /// Use this method to update the Customer's shipping address.
    public func updateShippingAddress(name: String?, address: Address?) async throws {
        try await updateShippingAddress(name: name, address: address, source: .merchant)
    }

    func updateShippingAddress(
        name: String?,
        address: Address?,
        source: CheckoutElementsControllerAnalyticsHelper.InvocationSource
    ) async throws {
        let startedAction = analyticsHelper.logStarted(.updateShippingAddress, session: session, additionalParams: ["invocation_source": source.rawValue])
        var didRequestTaxUpdate = false
        var failure: Error?
        defer {
            analyticsHelper.logAddressUpdateFinished(startedAction, session: session, source: source, didRequestTaxUpdate: didRequestTaxUpdate, error: failure)
        }
        do {
            guard let address else {
                try await clearShippingAddress(onRequest: { didRequestTaxUpdate = true })
                return
            }
            if let allowedCountries = session.allowedShippingCountries,
               !allowedCountries.contains(address.country.uppercased()) {
                throw CheckoutError.invalidShippingCountry(countryCode: address.country)
            }
            let shippingAddress = Session.ShippingAddress(name: name, address: address)
            guard session.shippingAddress != shippingAddress else { return }
            if session.shouldSendTaxRegion(for: "shipping") {
                try await performQueuedUpdate(.setTaxRegion(address), onRequest: { didRequestTaxUpdate = true }) {
                    $0.shippingAddress = shippingAddress
                }
            } else {
                try await performQueuedUpdate(mutateLocalState: {
                    $0.shippingAddress = shippingAddress
                })
            }
        } catch {
            failure = error
            throw error
        }
    }

    private func clearShippingAddress(onRequest: @escaping @MainActor () -> Void) async throws {
        guard session.shippingAddress != nil else { return }
        if session.shouldSendTaxRegion(for: "shipping") {
            try await performQueuedUpdate(.setTaxRegion(nil), onRequest: onRequest) {
                $0.shippingAddress = nil
            }
        } else {
            // No server update is needed when shipping isn't the tax address source.
            try await performQueuedUpdate(mutateLocalState: {
                $0.shippingAddress = nil
            })
        }
    }

    // MARK: - Server Updates

    /// Use this method to wrap an async closure that makes a request to your server to update the Checkout Session.
    /// The closure must return when your server has completed the update or throw an error if the update fails.
    public func runServerUpdate(
        _ update: @escaping () async throws -> Void
    ) async throws {
        let startedAction = analyticsHelper.logStarted(.runServerUpdate, session: session)
        var analyticsParams: [String: Any] = [:]
        do {
            try await enqueueSessionUpdate {
                try self.requireSheetNotPresented()
                let merchantStart = ProcessInfo.processInfo.systemUptime
                let result = await withTimeout(Self.serverUpdateTimeout) {
                    try await update()
                }
                analyticsParams["merchant_update_duration"] = ProcessInfo.processInfo.systemUptime - merchantStart
                if case .failure(let error) = result {
                    if error is TimeoutError {
                        throw CheckoutError.timedOut
                    }
                    throw CheckoutError.apiError(message: error.localizedDescription, underlyingError: error)
                }
                let sessionId = Self.extractSessionId(from: self.clientSecret)
                let refreshedCheckoutSession: CheckoutClientAPIResponse
                do {
                    let refreshStart = ProcessInfo.processInfo.systemUptime
                    defer { analyticsParams["refresh_duration"] = ProcessInfo.processInfo.systemUptime - refreshStart }
                    refreshedCheckoutSession = try await self.apiClient.initCheckoutSession(
                        checkoutSessionId: sessionId,
                        clientSecret: self.clientSecret,
                        adaptivePricingAllowed: self.configuration.currencySelectorElement != nil
                    )
                } catch {
                    throw CheckoutError.apiError(message: error.nonGenericDescription, underlyingError: error)
                }
                self.commitSession(refreshedCheckoutSession)
                self.updateForSessionChange()
            }
            analyticsHelper.logSucceeded(startedAction, session: session, additionalParams: analyticsParams)
        } catch {
            analyticsHelper.logFailed(startedAction, error: error, session: session, additionalParams: analyticsParams)
            throw error
        }
    }

    // MARK: - Element methods

    /// Returns a PaymentElement instance.
    /// Multiple invocations return the same instance.
    public func getPaymentElement() -> PaymentElement {
        assert(configuration.paymentElement != nil, "Set Configuration.paymentElement before calling getPaymentElement().")
        stpAssert(paymentElement != nil, "PaymentElement should be initialized when Configuration.paymentElement is set.")
        return paymentElement!
    }

    /// Returns the ExpressCheckoutElement for this CheckoutElementsController instance.
    public func getExpressCheckoutElement() -> ExpressCheckoutElement {
        assert(configuration.expressCheckoutElement != nil, "Set Configuration.expressCheckoutElement before calling getExpressCheckoutElement().")
        stpAssert(expressCheckoutElement != nil, "ExpressCheckoutElement should be initialized when Configuration.expressCheckoutElement is set.")
        return expressCheckoutElement!
    }

    /// Returns Currency Selector Element when it was configured and Adaptive
    /// Pricing is available for this Checkout instance.
    public func getCurrencySelectorElement() -> CurrencySelectorElement? {
        assert(
            configuration.currencySelectorElement != nil,
            "Set Configuration.currencySelectorElement before calling getCurrencySelectorElement()."
        )
        return currencySelectorElement
    }

    /// Returns the ShippingAddressElement for this CheckoutElementsController instance.
    public func getShippingAddressElement() -> ShippingAddressElement {
        assert(
            configuration.shippingAddressElement != nil,
            "Set Configuration.shippingAddressElement before initializing the CheckoutElementsController to use ShippingAddressElement."
        )
        return shippingAddressElement!
    }

    // MARK: - Confirm

    /// Use this method to confirm the Checkout Session.
    /// - Parameter presentingViewController: The view controller used to present any view controllers required e.g. to authenticate the customer. If you're using SwiftUI, you may pass nil and it will use the topmost UIViewController from the key window.
    /// Returns a ConfirmResult enum - either completed, canceled, or failed.
    public func confirm(from presentingViewController: UIViewController? = nil) async -> ConfirmResult {
        return await confirm(source: .merchant) {
            guard let presentingViewController = presentingViewController ?? UIWindow.visibleViewController else {
                let errorMessage = "CheckoutElementsController.confirm(from:) could not find a presenting view controller."
                assertionFailure(errorMessage)
                throw PaymentSheetError.integrationError(nonPIIDebugDescription: errorMessage)
            }

            guard let flow = makeConfirmationFlow(
                for: paymentElement,
                presentingViewController: presentingViewController
            ) else {
                throw PaymentSheetError.confirmingWithInvalidPaymentOption
            }
            return flow
        }
    }

    /// The result of an attempt to confirm a Checkout Session.
    /// This is a convenience abstraction over the underlying Checkout Session's status and paymentStatus properties.
    public enum ConfirmResult {
        /// The Checkout Session completed.
        /// - Parameter paymentStatus: The payment status of the Checkout Session, one of `paid`, `unpaid`, or `no_payment_required`.
        case completed(paymentStatus: Session.Status.PaymentStatus)
        /// The customer canceled the confirmation attempt.
        case canceled
        /// Confirmation failed with an error.
        case failed(Error)
    }
}

// MARK: - Promotion Codes

// Not yet supported in CheckoutSessionPreview; exposed only to other Stripe modules and the React Native SDK.
@_spi(InternalOnlyAPI)
@_spi(ReactNativeSDK)
extension CheckoutElementsController {

    /// Use this method to apply a promotion code that your customer enters.
    /// Leading and trailing whitespace is trimmed. Applying a code replaces any promotion code already applied.
    public func applyPromotionCode(_ promotionCode: String) async throws {
        let code = promotionCode.trimmingCharacters(in: .whitespacesAndNewlines)
        try await analyticsHelper.track(.applyPromotionCode, checkout: self) {
            try await enqueueSessionUpdate {
                // Check this before minting, so a call that will be rejected doesn't run a captcha.
                try self.requireSheetNotPresented()
                // TODO: Temporary solution. Captcha for promotion codes will be reworked before launch (for example,
                // to share confirmation's token or to prefetch its own). Until then, each apply mints a fresh token,
                // inside the queue so it uses the latest session's captcha settings.
                let passiveCaptchaToken = await self.confirmationChallenge?.mintPassiveCaptchaToken()
                try await self.performUnqueuedUpdate(
                    .applyPromotionCode(code: code, passiveCaptchaToken: passiveCaptchaToken)
                )
            }
        }
    }

    /// Use this method to remove the currently applied promotion code, if applicable.
    public func removePromotionCode() async throws {
        try await analyticsHelper.track(.removePromotionCode, checkout: self) {
            try await performQueuedUpdate(.removePromotionCode)
        }
    }
}

// MARK: - Defaults

extension CheckoutElementsController {
    func applyDefaults(shippingAddress: Session.ShippingAddress?) async throws {
        let defaults = configuration.defaults

        // Apply the default email locally
        if let email = defaults.email,
           canSetLocalEmail() {
            commitSession { localState in
                localState.email = email
            }
        }

        // Update tax from the default billing address, if needed
        if let address = defaults.billingDetails?.address {
            let startedAction = analyticsHelper.logStarted(.updateBillingAddress, session: session, additionalParams: ["invocation_source": "merchant"])
            var didRequestTaxUpdate = false
            var failure: Error?
            defer {
                analyticsHelper.logAddressUpdateFinished(startedAction, session: session, source: .merchant, didRequestTaxUpdate: didRequestTaxUpdate, error: failure)
            }
            do {
                if session.shouldSendTaxRegion(for: "billing") {
                    didRequestTaxUpdate = true
                    let response = try await apiClient.updateCheckoutSession(
                        checkoutSessionId: Self.extractSessionId(from: clientSecret),
                        clientSecret: clientSecret,
                        parameters: SessionUpdate.setTaxRegion(address).parameters
                    )
                    currentTaxRegion = address
                    commitSession(response)
                }
            } catch {
                failure = error
                throw error
            }
        }

        // Apply the default shipping address
        if let shippingAddress {
            let startedAction = analyticsHelper.logStarted(.updateShippingAddress, session: session, additionalParams: ["invocation_source": "merchant"])
            var didRequestTaxUpdate = false
            var failure: Error?
            defer {
                analyticsHelper.logAddressUpdateFinished(startedAction, session: session, source: .merchant, didRequestTaxUpdate: didRequestTaxUpdate, error: failure)
            }
            // Check that the shipping country is allowed
            if let allowedCountries = session.allowedShippingCountries,
               !allowedCountries.contains(shippingAddress.address.country.uppercased()) {
                // Treat a default address with a disallowed country as nil.
                failure = CheckoutError.invalidShippingCountry(countryCode: shippingAddress.address.country)
                return
            }
            guard session.shippingAddress != shippingAddress else { return }

            do {
                // Update tax from the default shipping address, if needed
                if session.shouldSendTaxRegion(for: "shipping") {
                    didRequestTaxUpdate = true
                    let response = try await apiClient.updateCheckoutSession(
                        checkoutSessionId: Self.extractSessionId(from: clientSecret),
                        clientSecret: clientSecret,
                        parameters: SessionUpdate.setTaxRegion(shippingAddress.address).parameters
                    )
                    currentTaxRegion = shippingAddress.address
                    commitSession(response) {
                        $0.shippingAddress = shippingAddress
                    }
                } else {
                    // No tax update needed; only store the default shipping address locally
                    commitSession {
                        $0.shippingAddress = shippingAddress
                    }
                }
            } catch {
                failure = error
                throw error
            }
        }
    }
}
// MARK: - Internal session setters
// These exist here because `session` is private(set) to enforce that session can only be mutated through these sanctioned paths.
// Normal update paths commit the session, then call updateForSessionChange to update derived state and elements.
extension CheckoutElementsController {
    /// Stores an API response and local state without processing the session or updating elements.
    ///
    /// Existing local state is preserved unless explicitly replaced.
    /// TODO: Rename to `setSession` or delete this and just inline, it's unnecessarily complex.
    func commitSession(
        _ apiResponse: CheckoutClientAPIResponse? = nil,
        mutateLocalState: LocalStateMutation = { _ in }
    ) {
        var localState = session.localState
        mutateLocalState(&localState)

        if let apiResponse {
            let checkoutConfigID = apiResponse.checkoutConfigID ?? session.checkoutConfigID
            var updatedSession = Session(
                apiResponse: apiResponse,
                clientSecret: clientSecret,
                localState: localState,
                configuration: configuration
            )
            updatedSession.checkoutConfigID = checkoutConfigID
            session = updatedSession
        } else {
            session.localState = localState
        }
    }

    /// Updates everything necessary after a session change.
    /// Call this after committing a 'normal' session update; not for initialization or confirmation.
    func updateForSessionChange() {
        guard sessionIsOpen else { return }
        let result = CheckoutElementsControllerLoader.handleSessionChange(checkout: self, isUpdate: true)
        CheckoutElementsControllerLoader.logLinkAvailability(
            session: session,
            configuration: configuration,
            paymentElementConfiguration: result.paymentElement?.flowController.configuration
        )
        // Update confirmation challenge. I'm not sure if this is necessary, but the intents integration does it too on `update`
        confirmationChallenge = result.confirmationChallenge
        // Update PE
        if let paymentElementInitParameters = result.paymentElement {
            paymentElement?.apply(
                flowControllerInitParameters: paymentElementInitParameters.flowController,
                embeddedPaymentElementInitParameters: paymentElementInitParameters.embedded,
                checkout: self
            )
        }
    }

    /// - Warning: Replaces the entire session without processing it or updating Checkout elements.
    func dangerouslySetSessionDirectly(_ session: Session) {
        self.session = session
    }

    private func canSetLocalEmail() -> Bool {
        guard session.serverEmail == nil else {
            assertionFailure(
                "Email cannot be set locally when the Checkout Session was created with customer_email or a Customer with an email."
            )
            return false
        }
        return true
    }
}

// MARK: - STPAnalyticsProtocol
/// :nodoc:
@_spi(InternalOnlyAPI) extension CheckoutElementsController: STPAnalyticsProtocol {

    /// The Checkout SDK's product_usage token, shared with Android.
    @_spi(InternalOnlyAPI) public nonisolated static let stp_analyticsIdentifier: String = "checkout_elements"
}
