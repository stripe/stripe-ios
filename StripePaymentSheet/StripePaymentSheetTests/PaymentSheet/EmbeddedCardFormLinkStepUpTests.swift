//
//  EmbeddedCardFormLinkStepUpTests.swift
//  StripePaymentSheetTests
//

@testable @_spi(InternalOnlyAPI) import StripeCore
@_spi(InternalOnlyAPI) import StripeCoreTestUtils
@testable @_spi(InternalOnlyAPI) import StripePayments
@testable @_spi(InternalOnlyAPI) import StripePaymentSheet
@_spi(InternalOnlyAPI) import StripeUICore
import XCTest

/// Embedded's card form offers a returning Link customer the cards they saved to Link, in the experiment's treatment.
@MainActor
final class EmbeddedCardFormLinkStepUpTests: XCTestCase {
    private let analyticsClient = STPTestingAnalyticsClient()
    private let experimentAnalyticsClient = MockAnalyticsClientV2()
    private let experimentName = EmbeddedLinkCardFormStepUpExperiment.experimentName

    override func setUp() async throws {
        try await super.setUp()
        // The card form's country field needs address specs.
        await AddressSpecProvider.shared.loadAddressSpecs()
        EmbeddedLinkInlineAuthRegistry.reset()
        PaymentSheet.LinkFeatureFlags.nativeLinkEnabledOverride = true
    }

    override func tearDown() {
        EmbeddedLinkInlineAuthRegistry.reset()
        PaymentSheet.LinkFeatureFlags.nativeLinkEnabledOverride = nil
        PaymentSheet.LinkFeatureFlags.embeddedCardFormStepUpGroupOverride = nil
        LinkAccountContext.shared.account = nil
        // Selecting Link saves it as the default for customer-less sessions.
        CustomerPaymentOption.setLocalDefaultPaymentMethod(nil, forCustomer: nil)
        super.tearDown()
    }

    // MARK: - Showing the prompt

    func testTreatmentShowsThePromptOnTheCardFormAndLogsExposureOnce() throws {
        // Given a returning Link customer in the treatment
        makeLinkAccount(verified: true)
        let element = makeElement(assignment: "treatment")

        // When they open the card form, close it, and open it again
        let formViewController = try openCardForm(in: element)
        element.embeddedFormViewControllerDidCancel(formViewController)
        let reopenedFormViewController = try openCardForm(in: element)

        // Then the card form shows the prompt with their email
        XCTAssertEqual(reopenedFormViewController.linkStepUpView?.email, "jane.diaz@example.com")
        // ...and exposure is logged once, with the customer's login state
        let exposures = experimentExposures()
        XCTAssertEqual(exposures.count, 1)
        XCTAssertEqual(exposures.first?["assignment_group"] as? String, "treatment")
        XCTAssertEqual(exposures.first?["dimensions-link_login_state"] as? String, "verified")
        XCTAssertEqual(exposures.first?["dimensions-in_app_elements_integration_type"] as? String, "embedded")
    }

    func testCustomersWhoStillNeedToVerifySeeThePrompt() throws {
        makeLinkAccount(verified: false)
        let element = makeElement(assignment: "treatment")

        let formViewController = try openCardForm(in: element)

        XCTAssertNotNil(formViewController.linkStepUpView)
        XCTAssertEqual(experimentExposures().first?["dimensions-link_login_state"] as? String, "requires_verification")
    }

    func testControlGroupsLogExposureWithoutThePrompt() throws {
        for group in ["control", "control_test"] {
            // Given a returning Link customer in a control group
            makeLinkAccount(verified: true)
            let experimentAnalyticsClient = MockAnalyticsClientV2()
            let element = makeElement(assignment: group, experimentAnalyticsClient: experimentAnalyticsClient)

            // When they open the card form
            let formViewController = try openCardForm(in: element)

            // Then it has no prompt, but exposure is logged
            XCTAssertNil(formViewController.linkStepUpView, group)
            let exposures = experimentAnalyticsClient.loggedAnalyticPayloads(withEventName: ExperimentAnalyticsHelper.eventName)
                .filter { $0["experiment_retrieved"] as? String == experimentName }
            XCTAssertEqual(exposures.first?["assignment_group"] as? String, group)
        }
    }

    func testSessionsWithoutAnAssignmentDontShowThePrompt() throws {
        makeLinkAccount(verified: true)
        let element = makeElement(assignment: nil)

        let formViewController = try openCardForm(in: element)

        XCTAssertNil(formViewController.linkStepUpView)
        XCTAssertTrue(experimentExposures().isEmpty)
    }

    func testCustomersWithoutALinkAccountDontSeeThePromptOrLogExposure() throws {
        // Given a customer the lookup didn't find
        let element = makeElement(assignment: "treatment")

        let formViewController = try openCardForm(in: element)

        XCTAssertNil(formViewController.linkStepUpView)
        XCTAssertTrue(experimentExposures().isEmpty)
    }

    func testThePlaygroundOverrideShowsThePromptWithoutLoggingExposure() throws {
        makeLinkAccount(verified: true)
        PaymentSheet.LinkFeatureFlags.embeddedCardFormStepUpGroupOverride = "treatment"
        let element = makeElement(assignment: "control")

        let formViewController = try openCardForm(in: element)

        XCTAssertNotNil(formViewController.linkStepUpView)
        XCTAssertTrue(experimentExposures().isEmpty)
    }

    // MARK: - Preselecting the default card

    func testTheDefaultCardReplacesTheCardFormWithoutOpeningTheWallet() throws {
        // Given a customer who tapped the prompt and is verified
        let linkAccount = makeLinkAccount(verified: true)
        let element = makeElement(assignment: "treatment")
        let formViewController = try openCardForm(in: element)

        // When their default Link card loads
        let card = LinkStubs.paymentMethods()[LinkStubs.PaymentMethodIndices.card]
        element.finishPreselectingDefaultLinkCard(.success(confirmOption(card, linkAccount: linkAccount)), linkAccount: linkAccount, from: formViewController)
        waitForFormToClose()

        // Then Link is the only row, selected with that card, in place of the card form
        XCTAssertTrue(element.showsOnlyLink)
        XCTAssertEqual(element.embeddedPaymentMethodsView.rowButtons.map(\.type), [.link])
        XCTAssertEqual(element.embeddedPaymentMethodsView.selectedRowButton?.type, .link)
        XCTAssertNil(element.selectedFormViewController)
        XCTAssertEqual(element._paymentOption?.currentLinkPaymentMethod, card.stripeID)
        XCTAssertEqual(element.preselectedLinkPaymentDetailsID, card.stripeID)
        // ...and the preselection is logged, rather than a pick in the wallet
        let preselected = analyticsClient.events.first { $0.event == .linkEmbeddedCardFormStepUpPreselected }
        XCTAssertEqual(preselected?.params["payment_details_type"] as? String, "CARD")
        XCTAssertFalse(analyticsClient.events.contains { $0.event == .linkEmbeddedCardFormStepUpWalletSelected })
    }

    func testThePickedCardShowsOnThePromptBeforeTheCardFormCloses() throws {
        // Given `rowSelectionBehavior = .immediateAction`
        var immediateActionCount = 0
        var configuration = makeConfiguration()
        configuration.rowSelectionBehavior = .immediateAction { immediateActionCount += 1 }
        let linkAccount = makeLinkAccount(verified: true)
        let element = makeElement(configuration: configuration, assignment: "treatment")
        let formViewController = try openCardForm(in: element)

        // When the customer's default Link card loads
        let card = LinkStubs.paymentMethods()[LinkStubs.PaymentMethodIndices.card]
        element.finishPreselectingDefaultLinkCard(.success(confirmOption(card, linkAccount: linkAccount)), linkAccount: linkAccount, from: formViewController)

        // Then the prompt shows the picked card, and can't be tapped again
        XCTAssertEqual(formViewController.linkStepUpView?.promptState, .selected(label: card.paymentSheetLabel, sublabel: card.paymentSheetSublabel))
        XCTAssertFalse(formViewController.isUserInteractionEnabled)
        // ...and the list already shows only Link, under the card form
        XCTAssertTrue(element.showsOnlyLink)
        XCTAssertEqual(element.embeddedPaymentMethodsView.selectedRowButton?.type, .link)
        // ...and the merchant hears about the selection once, when the form has closed
        waitForFormToClose()
        XCTAssertEqual(immediateActionCount, 1)
    }

    func testWithConfirmTheDefaultCardIsSelectedWithoutPaying() throws {
        // Given `formSheetAction = .confirm`
        var completionResults: [PaymentSheetResult] = []
        var configuration = makeConfiguration()
        configuration.formSheetAction = .confirm { completionResults.append($0) }
        let linkAccount = makeLinkAccount(verified: true)
        let element = makeElement(configuration: configuration, assignment: "treatment")
        let formViewController = try openCardForm(in: element)

        // When the customer's default Link card loads after they tap the prompt
        let card = LinkStubs.paymentMethods()[LinkStubs.PaymentMethodIndices.card]
        element.finishPreselectingDefaultLinkCard(.success(confirmOption(card, linkAccount: linkAccount)), linkAccount: linkAccount, from: formViewController)
        waitForFormToClose()

        // Then Link is selected with that card, and the merchant hears the form closed without paying
        XCTAssertEqual(element._paymentOption?.currentLinkPaymentMethod, card.stripeID)
        XCTAssertFalse(element.hasConfirmedIntent)
        XCTAssertEqual(completionResults.count, 1)
        guard case .canceled = completionResults.first else {
            return XCTFail("Expected the confirm completion to be called with .canceled")
        }
    }

    func testACardThatCantBeUsedWithoutTheWalletOpensTheWallet() throws {
        // Given a customer who tapped the prompt and is verified
        let linkAccount = makeLinkAccount(verified: true)
        let element = makeElement(assignment: "treatment")
        let formViewController = try openCardForm(in: element)

        // When their default Link card needs its CVC collected again
        element.finishPreselectingDefaultLinkCard(.failure(.needsCardDetails), linkAccount: linkAccount, from: formViewController)

        // Then the fallback is logged, and the card form waits for the wallet, with nothing selected yet
        let fellBack = analyticsClient.events.first { $0.event == .linkEmbeddedCardFormStepUpPreselectionFellBack }
        XCTAssertEqual(fellBack?.params["reason"] as? String, "needs_card_details")
        XCTAssertFalse(formViewController.isUserInteractionEnabled)
        XCTAssertTrue(element.selectedFormViewController === formViewController)
        XCTAssertFalse(element.showsOnlyLink)
    }

    func testAResultForAnotherAccountIsDropped() throws {
        // Given a customer who tapped the prompt
        let linkAccount = makeLinkAccount(verified: true)
        let element = makeElement(assignment: "treatment")
        let formViewController = try openCardForm(in: element)
        formViewController.setLinkStepUpLoading(true)

        // When the Link account changes before their default card loads
        makeLinkAccount(verified: true)
        let card = LinkStubs.paymentMethods()[LinkStubs.PaymentMethodIndices.card]
        element.finishPreselectingDefaultLinkCard(.success(confirmOption(card, linkAccount: linkAccount)), linkAccount: linkAccount, from: formViewController)

        // Then the card form stays, usable, with nothing picked
        XCTAssertTrue(element.selectedFormViewController === formViewController)
        XCTAssertTrue(formViewController.isUserInteractionEnabled)
        XCTAssertEqual(formViewController.linkStepUpView?.promptState, .idle)
        XCTAssertFalse(element.showsOnlyLink)
        XCTAssertFalse(analyticsClient.events.contains { $0.event == .linkEmbeddedCardFormStepUpPreselected })
    }

    func testOnlyCardsArePreselected() throws {
        // Given a verified customer whose Link account has cards and bank accounts
        let linkAccount = makeLinkAccount(verified: true)
        let element = makeElement(assignment: "treatment", linkFundingSources: [ParsedEnum(.card), ParsedEnum(.bankAccount)])
        XCTAssertTrue(element.makeLinkContext(linkAccount: linkAccount).getSupportedPaymentDetailsTypes(linkAccount: linkAccount).contains(ParsedEnum(.bankAccount)))

        // When the prompt loads their default
        let supportedTypes = element.makeLinkContext(linkAccount: linkAccount, supportedPaymentMethodTypes: [.card])
            .getSupportedPaymentDetailsTypes(linkAccount: linkAccount)

        // Then it only asks for cards
        XCTAssertEqual(supportedTypes, [ParsedEnum(.card)])
    }

    // MARK: - Link wallet

    func testPickingACardInTheWalletShowsOnlyLink() throws {
        // Given a customer who opened the Link wallet from the card form
        let linkAccount = makeLinkAccount(verified: true)
        let element = makeElement(assignment: "treatment")
        _ = try openCardForm(in: element)

        // When they pick a card
        let card = LinkStubs.paymentMethods()[LinkStubs.PaymentMethodIndices.card]
        element.linkWalletDidFinish(with: confirmOption(card, linkAccount: linkAccount), revertsSelectionOnClose: false, source: .cardForm)

        // Then Link is the only row, selected with that card, in place of the card form
        XCTAssertTrue(element.showsOnlyLink)
        XCTAssertEqual(element.embeddedPaymentMethodsView.rowButtons.map(\.type), [.link])
        XCTAssertEqual(element.embeddedPaymentMethodsView.selectedRowButton?.type, .link)
        XCTAssertNil(element.selectedFormViewController)
        XCTAssertEqual(element._paymentOption?.currentLinkPaymentMethod, card.stripeID)
        XCTAssertTrue(analyticsClient.events.contains { $0.event == .linkEmbeddedCardFormStepUpWalletSelected })
        XCTAssertFalse(analyticsClient.events.contains { $0.event == .linkEmbeddedInlineAuthWalletSelected })
    }

    func testClosingTheWalletKeepsTheCardForm() throws {
        // Given a customer who opened the Link wallet from the card form
        makeLinkAccount(verified: true)
        let element = makeElement(assignment: "treatment")
        let formViewController = try openCardForm(in: element)
        formViewController.isUserInteractionEnabled = false

        // When they close it
        element.linkWalletDidFinish(with: nil, revertsSelectionOnClose: false, source: .cardForm)

        // Then the card stays selected with its form, which they can use again
        XCTAssertEqual(element.embeddedPaymentMethodsView.selectedRowButton?.type, .new(paymentMethodType: .stripe(.card)))
        XCTAssertTrue(element.selectedFormViewController === formViewController)
        XCTAssertTrue(formViewController.isUserInteractionEnabled)
        XCTAssertFalse(element.showsOnlyLink)
        XCTAssertTrue(analyticsClient.events.contains { $0.event == .linkEmbeddedCardFormStepUpWalletClosed })
    }

    func testPickingACardInTheWalletWithConfirmSelectsItWithoutPaying() throws {
        // Given `formSheetAction = .confirm`, and an element on screen that could pay
        var completionResults: [PaymentSheetResult] = []
        var configuration = makeConfiguration()
        configuration.formSheetAction = .confirm { completionResults.append($0) }
        let linkAccount = makeLinkAccount(verified: true)
        let element = makeElement(configuration: configuration, assignment: "treatment")
        let window = UIWindow.makeForTesting()
        window.rootViewController = element.presentingViewController
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        try openCardForm(in: element)

        // When the customer picks a card in the wallet opened from the card form, which closed the form
        let presenter = try XCTUnwrap(element.presentingViewController)
        waitUntil { presenter.presentedViewController != nil && presenter.presentedViewController?.isBeingPresented == false }
        presenter.dismiss(animated: false)
        waitUntil { presenter.presentedViewController == nil }
        let card = LinkStubs.paymentMethods()[LinkStubs.PaymentMethodIndices.card]
        element.linkWalletDidFinish(with: confirmOption(card, linkAccount: linkAccount), revertsSelectionOnClose: false, source: .cardForm)

        // Then Link is selected with that card, like a card the prompt selects without the wallet,
        // and the merchant hears right away that the form closed without paying
        XCTAssertEqual(element._paymentOption?.currentLinkPaymentMethod, card.stripeID)
        XCTAssertTrue(element.showsOnlyLink)
        XCTAssertFalse(element.hasConfirmedIntent)
        XCTAssertEqual(completionResults.count, 1)
        guard case .canceled = completionResults.first else {
            return XCTFail("Expected the confirm completion to be called with .canceled")
        }
    }

    // MARK: - Helpers

    @discardableResult
    private func openCardForm(in element: EmbeddedPaymentElement) throws -> EmbeddedFormViewController {
        let cardRow = try XCTUnwrap(element.embeddedPaymentMethodsView.rowButtons.first { $0.type == .new(paymentMethodType: .stripe(.card)) })
        element.embeddedPaymentMethodsView.didTap(rowButton: cardRow)
        return try XCTUnwrap(element.selectedFormViewController)
    }

    private func waitUntil(timeout: TimeInterval = 2, _ condition: @escaping () -> Bool) {
        let done = expectation(description: "Condition met")
        func check() {
            if condition() { done.fulfill() } else { DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: check) }
        }
        check()
        wait(for: [done], timeout: timeout)
    }

    /// Waits for the card form, never on screen here, to finish closing.
    private func waitForFormToClose() {
        let closed = expectation(description: "The card form closed")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { closed.fulfill() }
        wait(for: [closed], timeout: 1)
    }

    private func experimentExposures() -> [[String: Any]] {
        experimentAnalyticsClient.loggedAnalyticPayloads(withEventName: ExperimentAnalyticsHelper.eventName)
            .filter { $0["experiment_retrieved"] as? String == experimentName }
    }

    private func confirmOption(_ paymentDetails: ConsumerPaymentDetails, linkAccount: PaymentSheetLinkAccount) -> PaymentSheet.LinkConfirmOption {
        .withPaymentDetails(brand: .link, account: linkAccount, paymentDetails: paymentDetails, confirmationExtras: nil, shippingAddress: nil)
    }

    private func makeElement(
        configuration: EmbeddedPaymentElement.Configuration? = nil,
        assignment: String?,
        linkFundingSources: Set<ParsedEnum<LinkSettings.FundingSource>> = [ParsedEnum(.card)],
        experimentAnalyticsClient: MockAnalyticsClientV2? = nil
    ) -> EmbeddedPaymentElement {
        let element = EmbeddedPaymentElement(
            configuration: configuration ?? makeConfiguration(),
            loadResult: makeLoadResult(assignment: assignment, linkFundingSources: linkFundingSources),
            analyticsHelper: ._testValue(
                integrationShape: .embedded,
                analyticsClient: analyticsClient,
                analyticsClientV2: experimentAnalyticsClient ?? self.experimentAnalyticsClient
            )
        )
        element.view.autosizeHeight(width: 320)
        // Tapping a row with a form presents it. Off screen, this only logs a UIKit warning.
        element.presentingViewController = UIViewController()
        element.cardFormLinkSelectionDisplayDuration = 0
        return element
    }

    @discardableResult
    private func makeLinkAccount(verified: Bool) -> PaymentSheetLinkAccount {
        let linkAccount = PaymentSheetLinkAccount(
            email: "jane.diaz@example.com",
            session: verified ? makeVerifiedSession() : LinkAuthStubs.session(),
            publishableKey: "pk_test_123",
            displayablePaymentDetails: nil,
            useMobileEndpoints: true,
            canSyncAttestationState: false,
            supportedVerificationTypes: [.sms, .email]
        )
        LinkAccountContext.shared.account = linkAccount
        return linkAccount
    }

    private func makeVerifiedSession() -> ConsumerSession {
        ConsumerSession.make(
            clientSecret: "client_secret",
            emailAddress: "jane.diaz@example.com",
            redactedFormattedPhoneNumber: "(***) *** **23",
            unredactedPhoneNumber: nil,
            phoneNumberCountry: "US",
            verificationSessions: [],
            supportedPaymentDetailsTypes: [ParsedEnum(.card), ParsedEnum(.bankAccount)],
            mobileFallbackWebviewParams: nil,
            currentAuthenticationLevel: .oneFactorAuth,
            minimumAuthenticationLevel: .oneFactorAuth
        )
    }

    private func makeLoadResult(assignment: String?, linkFundingSources: Set<ParsedEnum<LinkSettings.FundingSource>>) -> PaymentSheetLoader.LoadResult {
        PaymentSheetLoader.LoadResult(
            intent: ._testPaymentIntent(paymentMethodTypes: [.card]),
            elementsSession: ._testValue(
                paymentMethodTypes: ["card", "link"],
                linkFundingSources: linkFundingSources,
                experimentAssignments: assignment.map { [experimentName: $0] } ?? [:]
            ),
            savedPaymentMethods: [],
            paymentMethodTypes: [.stripe(.card)],
            paymentMethodMessagingPromotionsHelper: ._testValue(),
            paymentMethodOrientation: .vertical,
            customerProvider: CustomerProvider(customer: nil)
        )
    }

    private func makeConfiguration() -> EmbeddedPaymentElement.Configuration {
        var configuration = EmbeddedPaymentElement.Configuration()
        configuration.apiClient = STPAPIClient(publishableKey: "pk_test_123")
        configuration.merchantDisplayName = "Example Merchant"
        configuration.defaultBillingDetails.email = "test@example.com"
        return configuration
    }
}

final class EmbeddedLinkCardFormStepUpExperimentTests: XCTestCase {
    override func tearDown() {
        PaymentSheet.LinkFeatureFlags.embeddedCardFormStepUpGroupOverride = nil
        super.tearDown()
    }

    func testOnlyTreatmentShowsThePrompt() throws {
        func experiment(_ group: ExperimentGroup) throws -> EmbeddedLinkCardFormStepUpExperiment {
            try XCTUnwrap(EmbeddedLinkCardFormStepUpExperiment(elementsSession: makeSession(assignments: [EmbeddedLinkCardFormStepUpExperiment.experimentName: group]), dimensions: [:]))
        }
        XCTAssertTrue(try experiment(.treatment).showsPrompt)
        XCTAssertFalse(try experiment(.control).showsPrompt)
        XCTAssertFalse(try experiment(.controlTest).showsPrompt)
    }

    func testSessionsWithoutAnAssignmentDontShowThePrompt() {
        let experiment = EmbeddedLinkCardFormStepUpExperiment(elementsSession: makeSession(assignments: [:]), dimensions: [:])
        XCTAssertNil(experiment)
        XCTAssertFalse(EmbeddedLinkCardFormStepUpExperiment.showsPrompt(for: experiment))
    }

    func testTheOverrideReplacesTheAssignment() throws {
        PaymentSheet.LinkFeatureFlags.embeddedCardFormStepUpGroupOverride = "treatment"
        let experiment = try XCTUnwrap(EmbeddedLinkCardFormStepUpExperiment(elementsSession: makeSession(assignments: [:]), dimensions: [:]))
        XCTAssertTrue(experiment.showsPrompt)
    }

    func testExposureIncludesCommonDimensions() throws {
        let experiment = try XCTUnwrap(EmbeddedLinkCardFormStepUpExperiment(
            elementsSession: makeSession(assignments: [EmbeddedLinkCardFormStepUpExperiment.experimentName: .treatment]),
            dimensions: ["link_login_state": "verified"]
        ))
        XCTAssertEqual(experiment.name, "ocs_mobile_embedded_link_card_form_step_up")
        XCTAssertEqual(experiment.arbId, "test_arb")
        XCTAssertEqual(experiment.dimensions["link_login_state"], "verified")
        XCTAssertEqual(experiment.dimensions["in_app_elements_integration_type"], "embedded")
        XCTAssertEqual(experiment.dimensions["elements_session_id"], "test_123")
    }

    private func makeSession(assignments: [String: ExperimentGroup]) -> STPElementsSession {
        STPElementsSession._testValue(experimentsData: ExperimentsData(arbId: "test_arb", experimentAssignments: assignments, allResponseFields: [:]))
    }
}

@MainActor
final class EmbeddedLinkCardFormStepUpEligibilityTests: XCTestCase {
    override func setUp() {
        super.setUp()
        PaymentSheet.LinkFeatureFlags.nativeLinkEnabledOverride = true
    }

    override func tearDown() {
        PaymentSheet.LinkFeatureFlags.nativeLinkEnabledOverride = nil
        super.tearDown()
    }

    func testReturningCustomersAreEligibleOnTheCardFormOnly() {
        let linkAccount = makeLinkAccount(email: "jane.diaz@example.com")
        XCTAssertTrue(evaluate(.stripe(.card), linkAccount: linkAccount) === linkAccount)
        XCTAssertNil(evaluate(.stripe(.SEPADebit), linkAccount: linkAccount))
    }

    func testCustomersWithoutARegisteredAccountArentEligible() {
        XCTAssertNil(evaluate(.stripe(.card), linkAccount: nil))
        XCTAssertNil(evaluate(.stripe(.card), linkAccount: makeLinkAccount(email: "new@example.com", session: nil)))
    }

    func testCustomersArentEligibleWithoutNativeLink() {
        PaymentSheet.LinkFeatureFlags.nativeLinkEnabledOverride = false
        XCTAssertNil(evaluate(.stripe(.card), linkAccount: makeLinkAccount(email: "jane.diaz@example.com")))
        PaymentSheet.LinkFeatureFlags.nativeLinkEnabledOverride = true
        XCTAssertNil(evaluate(.stripe(.card), linkAccount: makeLinkAccount(email: "jane.diaz@example.com", useMobileEndpoints: false)))
    }

    func testCustomersArentEligibleWhenLinkCantUseCards() {
        // Given a merchant that takes cards, but whose Link only takes bank accounts
        let linkAccount = makeLinkAccount(email: "jane.diaz@example.com")

        // Then the card form doesn't offer saved cards from Link
        XCTAssertNil(evaluate(.stripe(.card), linkAccount: linkAccount, linkFundingSources: [ParsedEnum(.bankAccount)]))
        // ...unless Link passes cards through to the merchant
        XCTAssertNotNil(evaluate(.stripe(.card), linkAccount: linkAccount, linkFundingSources: [ParsedEnum(.bankAccount)], isLinkPassthroughModeEnabled: true))
    }

    func testCustomersArentEligibleWhenTheLinkRowIsHidden() {
        var configuration = EmbeddedPaymentElement.Configuration()
        configuration.link = PaymentSheet.LinkConfiguration(display: .never)
        XCTAssertNil(evaluate(.stripe(.card), linkAccount: makeLinkAccount(email: "jane.diaz@example.com"), configuration: configuration))
    }

    private func evaluate(
        _ paymentMethodType: PaymentSheet.PaymentMethodType,
        linkAccount: PaymentSheetLinkAccount?,
        configuration: EmbeddedPaymentElement.Configuration = EmbeddedPaymentElement.Configuration(),
        linkFundingSources: Set<ParsedEnum<LinkSettings.FundingSource>> = [ParsedEnum(.card)],
        isLinkPassthroughModeEnabled: Bool? = nil
    ) -> PaymentSheetLinkAccount? {
        EmbeddedLinkCardFormStepUpEligibility.eligibleLinkAccount(
            for: paymentMethodType,
            elementsSession: ._testValue(
                paymentMethodTypes: ["card", "link"],
                isLinkPassthroughModeEnabled: isLinkPassthroughModeEnabled,
                linkFundingSources: linkFundingSources
            ),
            configuration: configuration,
            linkAccount: linkAccount
        )
    }

    private func makeLinkAccount(
        email: String,
        session: ConsumerSession? = LinkAuthStubs.session(),
        useMobileEndpoints: Bool = true
    ) -> PaymentSheetLinkAccount {
        PaymentSheetLinkAccount(
            email: email,
            session: session,
            publishableKey: "pk_test_123",
            displayablePaymentDetails: nil,
            useMobileEndpoints: useMobileEndpoints,
            canSyncAttestationState: false
        )
    }
}
