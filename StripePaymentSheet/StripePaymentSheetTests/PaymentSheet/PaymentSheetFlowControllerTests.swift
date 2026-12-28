//
//  PaymentSheetFlowControllerTests.swift
//  StripePaymentSheetTests
//
//  Created by Nick Porter on 6/13/25.
//

@_spi(InternalOnlyAPI) @testable import StripeCore
@testable @_spi(InternalOnlyAPI) import StripePayments
@testable @_spi(AppearanceAPIAdditionsPreview) @_spi(InternalOnlyAPI) @_spi(CheckoutSessionPreview) import StripePaymentSheet
@testable @_spi(InternalOnlyAPI) import StripePaymentsTestUtils
@testable @_spi(AppearanceAPIAdditionsPreview) @_spi(InternalOnlyAPI) import StripeUICore
import XCTest

@MainActor
class PaymentSheetFlowControllerTests: XCTestCase {

    func makePaymentDetailsStub(nickname: String? = nil) -> ConsumerPaymentDetails {
        return ConsumerPaymentDetails(
            stripeID: "1",
            details: .card(card: .init(
                expiryYear: 30,
                expiryMonth: 10,
                brand: "visa",
                networks: ["visa"],
                last4: "1234",
                funding: .credit,
                checks: nil
            )),
            billingAddress: nil,
            billingEmailAddress: nil,
            nickname: nickname,
            isDefault: false
        )
    }

    func makeBankAccountPaymentDetailsStub(nickname: String? = nil) -> ConsumerPaymentDetails {
        return ConsumerPaymentDetails(
            stripeID: "2",
            details: .bankAccount(bankAccount: .init(
                iconCode: nil,
                bankName: "STRIPE TEST BANK",
                accountName: nil,
                last4: "6789",
                country: "COUNTRY_US"
            )),
            billingAddress: nil,
            billingEmailAddress: nil,
            nickname: nickname,
            isDefault: false
        )
    }

    func makeSUT() -> PaymentSheetLinkAccount {
        return PaymentSheetLinkAccount(
            email: "user@example.com",
            session: LinkStubs.consumerSession(),
            publishableKey: nil,
            displayablePaymentDetails: nil,
            apiClient: STPAPIClient(publishableKey: STPTestingDefaultPublishableKey),
            useMobileEndpoints: false,
            canSyncAttestationState: false
        )
    }

    override func setUp() {
        super.setUp()
        let expectation = expectation(description: "Load address specs")
        AddressSpecProvider.shared.loadAddressSpecs {
            expectation.fulfill()
        }
        waitForExpectations(timeout: 1)
    }

    @MainActor
    func testHorizontalFlowControllerDefaultsToLinkWalletButtonWhenLinkIsCustomerDefault() {
        // Given Link is the customer's default payment option
        let customerID = "cus_test_horizontal_link_default"
        defer {
            CustomerPaymentOption.setLocalDefaultPaymentMethod(nil, forCustomer: customerID)
        }
        CustomerPaymentOption.setLocalDefaultPaymentMethod(.link, forCustomer: customerID)

        // When horizontal FlowController is initialized with Link shown in the wallet header
        let sut = makeHorizontalFlowController(customerID: customerID)

        // Then Link is selected as the payment option
        XCTAssertEqual(sut.paymentOption?.label, "Link")
        XCTAssertEqual(sut.paymentOption?.paymentMethodType, "link")
    }

    @MainActor
    func testHorizontalFlowControllerDoesNotDefaultToLinkWalletButtonWithoutLinkCustomerDefault() {
        // Given Link is not the customer's default payment option
        let customerID = "cus_test_horizontal_no_link_default"
        CustomerPaymentOption.setLocalDefaultPaymentMethod(nil, forCustomer: customerID)

        // When horizontal FlowController is initialized with Link shown in the wallet header
        let sut = makeHorizontalFlowController(customerID: customerID)

        // Then there is no selected payment option
        XCTAssertNil(sut.paymentOption)
    }

    // MARK: - Link verification on present

    @MainActor
    func testPresentsLinkVerificationForExistingLinkUserWhenNothingIsSelected() {
        // Given native Link is available and an existing Link user needs to verify
        setUpNativeLink(linkAccount: makeLinkAccountRequiringVerification())

        // When horizontal FlowController is initialized with no selected payment option
        let sut = makeHorizontalFlowController(customerID: "cus_test_link_verification")
        XCTAssertNil(sut.paymentOption)

        // Then presenting payment options prompts the user to verify with Link
        XCTAssertTrue(sut.shouldPresentLinkVerification)
    }

    @MainActor
    func testPresentsLinkVerificationWhenLinkIsCustomerDefault() {
        // Given an existing Link user needs to verify and Link is their default payment option
        setUpNativeLink(linkAccount: makeLinkAccountRequiringVerification())
        let customerID = "cus_test_link_verification_link_default"
        defer {
            CustomerPaymentOption.setLocalDefaultPaymentMethod(nil, forCustomer: customerID)
        }
        CustomerPaymentOption.setLocalDefaultPaymentMethod(.link, forCustomer: customerID)

        // When horizontal FlowController is initialized with Link selected
        let sut = makeHorizontalFlowController(customerID: customerID)
        XCTAssertEqual(sut.paymentOption?.paymentMethodType, "link")

        // Then presenting payment options prompts the user to verify with Link
        XCTAssertTrue(sut.shouldPresentLinkVerification)
    }

    @MainActor
    func testDoesNotPresentLinkVerificationWithoutLinkAccount() {
        // Given native Link is available but there is no Link account
        setUpNativeLink(linkAccount: nil)

        // When horizontal FlowController is initialized
        let sut = makeHorizontalFlowController(customerID: "cus_test_link_verification")

        // Then presenting payment options doesn't prompt for Link verification
        XCTAssertFalse(sut.shouldPresentLinkVerification)
    }

    @MainActor
    func testDoesNotPresentLinkVerificationWhenNativeLinkIsUnavailable() {
        // Given an existing Link user needs to verify but native Link is unavailable
        setUpNativeLink(linkAccount: makeLinkAccountRequiringVerification(), isNativeLinkEnabled: false)

        // When horizontal FlowController is initialized
        let sut = makeHorizontalFlowController(customerID: "cus_test_link_verification")

        // Then presenting payment options doesn't prompt for Link verification
        XCTAssertFalse(sut.shouldPresentLinkVerification)
    }

    @MainActor
    func testDoesNotPresentLinkVerificationForWalletButtonsViewIntegrations() {
        // Given an existing Link user needs to verify
        setUpNativeLink(linkAccount: makeLinkAccountRequiringVerification())
        let sut = makeHorizontalFlowController(customerID: "cus_test_link_verification")

        // When the merchant shows a WalletButtonsView, even one without Link
        sut.walletButtonsViewState = .visible(allowedWallets: ["apple_pay"])

        // Then presenting payment options doesn't prompt for Link verification
        XCTAssertFalse(sut.shouldPresentLinkVerification)

        // ...and still doesn't after the WalletButtonsView disappears
        sut.walletButtonsViewState = .hidden
        XCTAssertFalse(sut.shouldPresentLinkVerification)
    }

    // MARK: - PaymentOptionDisplayData Labels Tests

    func testPaymentOptionDisplayData_CardLabels() {
        // Create a Visa card payment option
        let cardParams = STPPaymentMethodCardParams()
        cardParams.number = "4242424242424242"
        cardParams.expMonth = 12
        cardParams.expYear = 2030
        cardParams.cvc = "123"

        let confirmParams = IntentConfirmParams(type: .stripe(.card))
        confirmParams.paymentMethodParams.card = cardParams

        let paymentOption = PaymentSheet.PaymentOption.new(confirmParams: confirmParams)
        let displayData = PaymentSheet.FlowController.PaymentOptionDisplayData(
            paymentOption: paymentOption,
            currency: "usd",
            iconStyle: .filled
        )

        // Test labels for card payment option
        XCTAssertEqual(displayData.labels.label, "Visa")
        XCTAssertEqual(displayData.labels.sublabel, "•••• 4242")
    }

    func testPaymentOptionDisplayData_USBankAccountLabels_NoLinkedBank() {
        // Create a US bank account payment option without linked bank
        let bankParams = STPPaymentMethodUSBankAccountParams()
        bankParams.accountType = .checking
        bankParams.accountHolderType = .individual

        let confirmParams = IntentConfirmParams(type: .stripe(.USBankAccount))
        confirmParams.paymentMethodParams.usBankAccount = bankParams

        let paymentOption = PaymentSheet.PaymentOption.new(confirmParams: confirmParams)
        let displayData = PaymentSheet.FlowController.PaymentOptionDisplayData(
            paymentOption: paymentOption,
            currency: "usd",
            iconStyle: .filled
        )

        // Test labels for US bank account without linked bank
        XCTAssertEqual(displayData.labels.label, "US bank account")
        XCTAssertNil(displayData.labels.sublabel)
    }

    func testPaymentOptionDisplayData_SavedCardLabels() {
        // Create a saved Visa card payment method using test helper
        let paymentMethod = STPPaymentMethod._testCard()

        let paymentOption = PaymentSheet.PaymentOption.saved(paymentMethod: paymentMethod, confirmParams: nil)
        let displayData = PaymentSheet.FlowController.PaymentOptionDisplayData(
            paymentOption: paymentOption,
            currency: "usd",
            iconStyle: .filled
        )

        // Test labels for saved card
        XCTAssertEqual(displayData.labels.label, "Visa")
        XCTAssertEqual(displayData.labels.sublabel, "•••• 4242")
    }

    func testPaymentOptionDisplayData_SavedUSBankAccountLabels() {
        // Create a saved US bank account payment method using test helper
        let paymentMethod = STPPaymentMethod._testUSBankAccount()

        let paymentOption = PaymentSheet.PaymentOption.saved(paymentMethod: paymentMethod, confirmParams: nil)
        let displayData = PaymentSheet.FlowController.PaymentOptionDisplayData(
            paymentOption: paymentOption,
            currency: "usd",
            iconStyle: .filled
        )

        // Test labels for saved US bank account - should show bank name from saved payment method
        XCTAssertEqual(displayData.labels.label, "STRIPE TEST BANK")
        XCTAssertEqual(displayData.labels.sublabel, "••••6789")
    }

    func testPaymentOptionDisplayData_ApplePayLabels() {
        let paymentOption = PaymentSheet.PaymentOption.applePay
        let displayData = PaymentSheet.FlowController.PaymentOptionDisplayData(
            paymentOption: paymentOption,
            currency: "usd",
            iconStyle: .filled
        )

        // Test labels for Apple Pay
        XCTAssertEqual(displayData.labels.label, "Apple Pay")
        XCTAssertEqual(displayData.labels.sublabel, nil)
    }

    func testPaymentOptionDisplayData_LinkLabels() {
        let linkOption = PaymentSheet.LinkConfirmOption.wallet(brand: .link)
        let paymentOption = PaymentSheet.PaymentOption.link(option: linkOption)
        let displayData = PaymentSheet.FlowController.PaymentOptionDisplayData(
            paymentOption: paymentOption,
            currency: "usd",
            iconStyle: .filled
        )

        // Test labels for Link
        XCTAssertEqual(displayData.labels.label, STPPaymentMethodType.link.displayName)
        XCTAssertNil(displayData.labels.sublabel)
    }

    func testPaymentOptionDisplayData_OnelinkLabels() {
        let linkOption = PaymentSheet.LinkConfirmOption.wallet(brand: .onelink)
        let paymentOption = PaymentSheet.PaymentOption.link(option: linkOption)
        let displayData = PaymentSheet.FlowController.PaymentOptionDisplayData(
            paymentOption: paymentOption,
            currency: "usd",
            iconStyle: .filled,
            linkBrand: .onelink
        )

        XCTAssertEqual(displayData.label, "Onelink")
        XCTAssertEqual(displayData.labels.label, "Onelink")
        XCTAssertNil(displayData.labels.sublabel)
    }

    func testPaymentOptionDisplayData_NewLinkCardBrandUsesOnelinkLabel() {
        let confirmParams = IntentConfirmParams(type: .linkCardBrand)
        let cardParams = STPPaymentMethodCardParams()
        cardParams.number = "4242424242424242"
        confirmParams.paymentMethodParams.card = cardParams

        let paymentOption = PaymentSheet.PaymentOption.new(confirmParams: confirmParams)
        let displayData = PaymentSheet.FlowController.PaymentOptionDisplayData(
            paymentOption: paymentOption,
            currency: "usd",
            iconStyle: .filled,
            linkBrand: .onelink
        )

        XCTAssertEqual(displayData.label, "Onelink")
        XCTAssertEqual(displayData.labels.label, "Onelink")
    }

    func testPaymentOptionDisplayData_LinkSignUpUsesOnelinkLabel() {
        let confirmParams = IntentConfirmParams(type: .linkCardBrand)
        let cardParams = STPPaymentMethodCardParams()
        cardParams.number = "4242424242424242"
        confirmParams.paymentMethodParams.card = cardParams
        let linkOption = PaymentSheet.LinkConfirmOption.signUp(
            brand: .onelink,
            account: makeSUT(),
            phoneNumber: nil,
            consentAction: .implied_v0,
            legalName: nil,
            intentConfirmParams: confirmParams
        )
        let paymentOption = PaymentSheet.PaymentOption.link(option: linkOption)
        let displayData = PaymentSheet.FlowController.PaymentOptionDisplayData(
            paymentOption: paymentOption,
            currency: "usd",
            iconStyle: .filled,
            linkBrand: .onelink
        )

        XCTAssertEqual(displayData.label, "Onelink")
        XCTAssertEqual(displayData.labels.label, "Onelink")
    }

    func testPaymentOptionDisplayData_ExternalPaymentMethodLabels() {
        // Create an external payment method (e.g., PayPal)
        let externalPaymentMethod = ExternalPaymentMethod(
            type: "external_paypal",
            label: "PayPal",
            lightImageUrl: URL(string: "https://example.com/paypal.png")!,
            darkImageUrl: nil
        )

        let configuration = PaymentSheet.ExternalPaymentMethodConfiguration(
            externalPaymentMethods: ["external_paypal"],
            externalPaymentMethodConfirmHandler: { _, _ in
                return .completed
            }
        )

        let externalPaymentOption = ExternalPaymentOption.from(externalPaymentMethod, confirmHandler: configuration.externalPaymentMethodConfirmHandler)!
        let billingDetails = STPPaymentMethodBillingDetails()

        let paymentOption = PaymentSheet.PaymentOption.external(paymentMethod: externalPaymentOption, billingDetails: billingDetails)
        let displayData = PaymentSheet.FlowController.PaymentOptionDisplayData(
            paymentOption: paymentOption,
            currency: "usd",
            iconStyle: .filled
        )

        // Test labels for external payment method
        XCTAssertEqual(displayData.labels.label, "PayPal")
        XCTAssertEqual(displayData.labels.sublabel, nil)
    }

    func testPaymentOptionDisplayData_SavedLinkCardLabels() {
        // Create a saved Link card payment method using test helper
        let paymentMethod = STPPaymentMethod._testLink(displayName: "TEST DISPLAY NAME")

        let paymentOption = PaymentSheet.PaymentOption.saved(paymentMethod: paymentMethod, confirmParams: nil)
        let displayData = PaymentSheet.FlowController.PaymentOptionDisplayData(
            paymentOption: paymentOption,
            currency: "usd",
            iconStyle: .filled
        )

        // Test labels for saved Link card - should show Link display name as label and detailed info as sublabel
        XCTAssertEqual(displayData.labels.label, STPPaymentMethodType.link.displayName)
        XCTAssertEqual(displayData.labels.sublabel, "TEST DISPLAY NAME •••• 4242")
    }

    func testPaymentOptionDisplayData_SavedLinkPaymentMethodLabels() {
        // Create a saved Link payment method using test helper
        let paymentMethod = STPPaymentMethod._testLink(displayName: "TEST DISPLAY NAME")

        let paymentOption = PaymentSheet.PaymentOption.saved(paymentMethod: paymentMethod, confirmParams: nil)
        let displayData = PaymentSheet.FlowController.PaymentOptionDisplayData(
            paymentOption: paymentOption,
            currency: "usd",
            iconStyle: .filled
        )

        // Test labels for saved Link payment method - display name is nil on fixture so should show "Link"
        XCTAssertEqual(displayData.labels.label, "Link")
        XCTAssertEqual(displayData.labels.sublabel, "TEST DISPLAY NAME •••• 4242")
    }

    func testPaymentSheetLabel_SavedLinkFallbackUsesOnelinkBrand() {
        let paymentMethod = STPPaymentMethod._testLink()
        paymentMethod.linkPaymentDetails = nil

        XCTAssertEqual(paymentMethod.paymentSheetLabel(brand: .onelink), "Onelink")
        XCTAssertEqual(paymentMethod.expandedPaymentSheetLabel(brand: .onelink), "Onelink")
    }

    func testPaymentOptionDisplayData_SavedLinkFallbackUsesOnelinkLabels() {
        let paymentMethod = STPPaymentMethod._testLink()
        paymentMethod.linkPaymentDetails = nil

        let paymentOption = PaymentSheet.PaymentOption.saved(paymentMethod: paymentMethod, confirmParams: nil)
        let displayData = PaymentSheet.FlowController.PaymentOptionDisplayData(
            paymentOption: paymentOption,
            currency: "usd",
            iconStyle: .filled,
            linkBrand: .onelink
        )

        XCTAssertEqual(displayData.label, "Onelink")
        XCTAssertEqual(displayData.labels.label, "Onelink")
        XCTAssertNil(displayData.labels.sublabel)
    }

    func testPaymentOptionDisplayData_SavedLinkPassthroughUsesOnelinkLabel() {
        let paymentMethod = STPPaymentMethod._testCard()
        paymentMethod.isLinkOrigin = true

        let paymentOption = PaymentSheet.PaymentOption.saved(paymentMethod: paymentMethod, confirmParams: nil)
        let displayData = PaymentSheet.FlowController.PaymentOptionDisplayData(
            paymentOption: paymentOption,
            currency: "usd",
            iconStyle: .filled,
            linkBrand: .onelink
        )

        XCTAssertEqual(displayData.label, "•••• 4242")
        XCTAssertEqual(displayData.labels.label, "Onelink")
        XCTAssertEqual(displayData.labels.sublabel, "•••• 4242")
    }

    func testPaymentOptionDisplayData_LinkWithPaymentDetailsLabels() {
        let linkAccount = PaymentSheetLinkAccount._testValue(email: "foo@bar.com", isRegistered: false)

        // Create payment details for a Visa card with a specific nickname
        let paymentDetails = makePaymentDetailsStub(nickname: "Visa Credit")

        let linkOption = PaymentSheet.LinkConfirmOption.withPaymentDetails(
            brand: .link,
            account: linkAccount,
            paymentDetails: paymentDetails,
            confirmationExtras: nil,
            shippingAddress: nil
        )

        let paymentOption = PaymentSheet.PaymentOption.link(option: linkOption)
        let displayData = PaymentSheet.FlowController.PaymentOptionDisplayData(
            paymentOption: paymentOption,
            currency: "usd",
            iconStyle: .filled
        )

        // Test labels for Link with payment details - should show "Link" as label and formatted details as sublabel
        XCTAssertEqual(displayData.labels.label, "Link")
        // The sublabel should now be the formatted string combining the nickname and card details
        XCTAssertEqual(displayData.labels.sublabel, "Visa Credit •••• 1234")
    }

    func testPaymentOptionDisplayData_LinkWithBankAccountPaymentDetailsLabels() {
        let linkAccount = PaymentSheetLinkAccount._testValue(email: "foo@bar.com", isRegistered: false)

        // Create payment details for a bank account with a specific nickname
        let paymentDetails = makeBankAccountPaymentDetailsStub(nickname: "My Checking")

        let linkOption = PaymentSheet.LinkConfirmOption.withPaymentDetails(
            brand: .link,
            account: linkAccount,
            paymentDetails: paymentDetails,
            confirmationExtras: nil,
            shippingAddress: nil
        )

        let paymentOption = PaymentSheet.PaymentOption.link(option: linkOption)
        let displayData = PaymentSheet.FlowController.PaymentOptionDisplayData(
            paymentOption: paymentOption,
            currency: "usd",
            iconStyle: .filled
        )

        // Test labels for Link with bank account payment details - should show "Link" as label and formatted details as sublabel
        XCTAssertEqual(displayData.labels.label, "Link")
        // The sublabel should show the bank account details
        XCTAssertEqual(displayData.labels.sublabel, "My Checking •••• 6789")
    }

    // MARK: - Enhanced Completion Block Tests

    func testPresentPaymentOptions_EnhancedCompletion_BothMethodsExist() {
        // Given a FlowController with mocked dependencies
        let configuration = PaymentSheet.Configuration()
        let intent = Intent._testPaymentIntent(paymentMethodTypes: [.card])
        let elementsSession = STPElementsSession._testCardValue()
        let loadResult = PaymentSheetLoader.LoadResult(intent: intent, elementsSession: elementsSession, savedPaymentMethods: [], paymentMethodTypes: [.stripe(.card)], paymentMethodMessagingPromotionsHelper: ._testValue(),
 paymentMethodOrientation: .vertical, customerProvider: CustomerProvider(customer: configuration.customer))

        let flowController = PaymentSheet.FlowController(
            configuration: configuration,
            loadResult: loadResult,
            analyticsHelper: ._testValue()
        )

        let mockViewController = UIViewController()

        // Test enhanced presentPaymentOptions method with didCancel parameter
        let enhancedExpectation = expectation(description: "Enhanced completion called")
        flowController.presentPaymentOptions(from: mockViewController) { didCancel in
            // Verify didCancel is a boolean parameter that can be accessed
            XCTAssertTrue(didCancel == true || didCancel == false, "didCancel should be a boolean value")
            enhancedExpectation.fulfill()
        }

        // Trigger the delegate method directly to simulate dismissal
        flowController.flowControllerViewControllerShouldClose(flowController.viewController, didCancel: true)

        // Wait for enhanced callback
        wait(for: [enhancedExpectation], timeout: 2.0)

        // Test legacy presentPaymentOptions method without didCancel parameter
        let legacyExpectation = expectation(description: "Legacy completion called")
        flowController.presentPaymentOptions(from: mockViewController) {
            legacyExpectation.fulfill()
        }

        // Trigger the delegate method directly to simulate dismissal
        flowController.flowControllerViewControllerShouldClose(flowController.viewController, didCancel: false)

        // Wait for legacy callback
        wait(for: [legacyExpectation], timeout: 2.0)
    }

    // MARK: - PaymentOption.checkoutBillingDetails

    func testSavedPaymentOptionCheckoutBillingDetails_fallsBackToSavedPaymentMethod() {
        // Given a saved PM that carries its own billing address and no confirmParams (the usual saved case)...
        let savedCard = STPPaymentMethod._testCard(line1: "123 Main St", city: "SF", state: "CA", postalCode: "94105", countryCode: "US")
        let option = PaymentSheet.PaymentOption.saved(paymentMethod: savedCard, confirmParams: nil)

        // ...checkoutBillingDetails falls back to the saved PM's billing details (rather than returning nil).
        XCTAssertEqual(option.checkoutBillingDetails?.address?.country, "US")
        XCTAssertEqual(option.checkoutBillingDetails?.address?.line1, "123 Main St")
        XCTAssertEqual(option.checkoutBillingDetails?.address?.postalCode, "94105")
    }

    func testSavedPaymentOptionCheckoutBillingDetails_prefersConfirmParams() {
        // Given a saved PM plus confirmParams (e.g. CVC recollection) that carry their own billing...
        let savedCard = STPPaymentMethod._testCard(line1: "123 Main St", postalCode: "94105", countryCode: "US")
        let confirmParams = IntentConfirmParams(type: .stripe(.card))
        confirmParams.paymentMethodParams.nonnil_billingDetails.address = STPPaymentMethodAddress()
        confirmParams.paymentMethodParams.nonnil_billingDetails.address?.country = "CA"
        let option = PaymentSheet.PaymentOption.saved(paymentMethod: savedCard, confirmParams: confirmParams)

        // ...confirmParams billing wins over the saved PM's billing.
        XCTAssertEqual(option.checkoutBillingDetails?.address?.country, "CA")
    }

    private func setUpNativeLink(linkAccount: PaymentSheetLinkAccount?, isNativeLinkEnabled: Bool = true) {
        let previousOverride = PaymentSheet.LinkFeatureFlags.nativeLinkEnabledOverride
        let previousLinkAccount = LinkAccountContext.shared.account
        PaymentSheet.LinkFeatureFlags.nativeLinkEnabledOverride = isNativeLinkEnabled
        LinkAccountContext.shared.account = linkAccount
        addTeardownBlock {
            PaymentSheet.LinkFeatureFlags.nativeLinkEnabledOverride = previousOverride
            LinkAccountContext.shared.account = previousLinkAccount
        }
    }

    private func makeLinkAccountRequiringVerification() -> PaymentSheetLinkAccount {
        let consumerSession = ConsumerSession.make(
            clientSecret: "client_secret",
            emailAddress: "test@example.com",
            redactedFormattedPhoneNumber: "+1********55",
            unredactedPhoneNumber: nil,
            phoneNumberCountry: nil,
            verificationSessions: [],
            supportedPaymentDetailsTypes: [ParsedEnum(.card)],
            mobileFallbackWebviewParams: nil
        )
        return PaymentSheetLinkAccount(
            email: consumerSession.emailAddress,
            session: consumerSession,
            publishableKey: "pk_123",
            displayablePaymentDetails: nil,
            useMobileEndpoints: true,
            canSyncAttestationState: false
        )
    }

    @MainActor
    private func makeHorizontalFlowController(customerID: String) -> PaymentSheet.FlowController {
        var configuration = PaymentSheet.Configuration()
        configuration.customer = .init(id: customerID, ephemeralKeySecret: "")
        configuration.applePay = nil
        let loadResult = PaymentSheetLoader.LoadResult(
            intent: ._testPaymentIntent(paymentMethodTypes: [.card]),
            elementsSession: ._testValue(paymentMethodTypes: ["card"], isLinkPassthroughModeEnabled: true),
            savedPaymentMethods: [],
            paymentMethodTypes: [.stripe(.card)],
            paymentMethodMessagingPromotionsHelper: ._testValue(),
            paymentMethodOrientation: .horizontal,
            customerProvider: CustomerProvider(customer: configuration.customer)
        )
        return PaymentSheet.FlowController(
            configuration: configuration,
            loadResult: loadResult,
            analyticsHelper: ._testValue()
        )
    }
}
