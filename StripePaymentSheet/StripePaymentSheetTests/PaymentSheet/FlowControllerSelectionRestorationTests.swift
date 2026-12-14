//
//  FlowControllerSelectionRestorationTests.swift
//  StripePaymentSheetTests
//
//  Created by Nick Porter on 7/23/26.
//

@testable @_spi(InternalOnlyAPI) import StripeCore
import StripeCoreTestUtils
@testable @_spi(InternalOnlyAPI) import StripePayments
@testable @_spi(InternalOnlyAPI) @_spi(CheckoutSessionPreview) import StripePaymentSheet
@_spi(InternalOnlyAPI) import StripePaymentsTestUtils
@_spi(InternalOnlyAPI) import StripeUICore
import XCTest

@MainActor
final class FlowControllerSelectionRestorationTests: XCTestCase {
    override func setUp() async throws {
        try await super.setUp()
        CustomerPaymentOption.setLocalDefaultPaymentMethod(nil, forCustomer: nil)
        await AddressSpecProvider.shared.loadAddressSpecs()
    }

    override func tearDown() {
        CustomerPaymentOption.setLocalDefaultPaymentMethod(nil, forCustomer: nil)
        super.tearDown()
    }

    func testCancelingPaymentOptionsRestoresPreviousSavedPaymentMethod() {
        assertCancelingPaymentOptionsRestoresPreviousSavedPaymentMethod(orientation: .vertical)
    }

    func testCancelingHorizontalPaymentOptionsRestoresPreviousSavedPaymentMethod() {
        assertCancelingPaymentOptionsRestoresPreviousSavedPaymentMethod(orientation: .horizontal)
    }

    func testCancelAfterFailedSavedPaymentMethodTaxUpdatePreservesAcceptedPaymentOption() async throws {
        // Given a FlowController with an accepted saved card
        let acceptedPaymentMethod = STPPaymentMethod._testCard(id: "pm_accepted", country: "US")
        let rejectedPaymentMethod = STPPaymentMethod._testCard(id: "pm_rejected", country: "US")
        CustomerPaymentOption.setLocalDefaultPaymentMethod(.stripeId(acceptedPaymentMethod.stripeId), forCustomer: nil)
        let flowController = makeFlowController(
            savedPaymentMethods: [acceptedPaymentMethod, rejectedPaymentMethod],
            orientation: .horizontal
        )
        let viewController = try XCTUnwrap(
            flowController.viewController as? PaymentSheetFlowControllerViewController
        )
        let updater = FailingCheckoutSessionBillingAddressUpdater()
        viewController.checkout = updater
        viewController.loadViewIfNeeded()
        let completion = present(flowController, expectedDidCancel: true)

        // When selecting another card fails its tax update and the sheet is dismissed
        let savedPaymentOptions = viewController.savedPaymentOptionsViewController
        savedPaymentOptions.collectionView(
            savedPaymentOptions.collectionView,
            didSelectItemAt: IndexPath(item: 2, section: 0)
        )
        await fulfillment(of: [updater.updateStarted])
        await fulfillment(
            of: [
                expectation(
                    for: viewController.view,
                    keyPath: \.isUserInteractionEnabled,
                    equalsToValue: true
                ),
            ]
        )
        XCTAssertEqual(
            savedPaymentMethodID(viewController.selectedPaymentOption),
            acceptedPaymentMethod.stripeId
        )
        XCTAssertNotNil(viewController.error)
        XCTAssertEqual(
            viewController.error?.localizedDescription,
            NSError.stp_genericErrorOccurredMessage()
        )
        flowController.flowControllerViewControllerShouldClose(viewController, didCancel: true)
        await fulfillment(of: [completion])

        // Then the previously accepted card remains usable by the merchant
        XCTAssertEqual(flowController.paymentOption?.labels.sublabel, "•••• 4242")
        XCTAssertEqual(
            savedPaymentMethodID(flowController.internalPaymentOption),
            acceptedPaymentMethod.stripeId
        )
        XCTAssertIdentical(flowController.viewController, viewController)
        XCTAssertNil(viewController.error)
        XCTAssertIdentical(flowController.viewController.checkout, updater)
    }

    func testExternalRestorationParamsPreserveBillingDetails() throws {
        let externalPaymentMethod = ExternalPaymentMethod(
            type: "external_paypal",
            label: "PayPal",
            lightImageUrl: URL(string: "https://example.com/paypal.png")!,
            darkImageUrl: nil
        )
        let externalConfiguration = PaymentSheet.ExternalPaymentMethodConfiguration(
            externalPaymentMethods: ["external_paypal"],
            externalPaymentMethodConfirmHandler: { _, _ in .completed }
        )
        let externalPaymentOption = try XCTUnwrap(
            ExternalPaymentOption.from(externalPaymentMethod, confirmHandler: externalConfiguration.externalPaymentMethodConfirmHandler)
        )
        let billingDetails = STPPaymentMethodBillingDetails()
        billingDetails.name = "Jane Doe"
        let paymentOption = PaymentOption.external(
            paymentMethod: externalPaymentOption,
            billingDetails: billingDetails
        )

        let confirmParams = try XCTUnwrap(
            paymentOption.formConfirmParamsForCancellationRestoration
        )
        XCTAssertEqual(confirmParams.paymentMethodParams.billingDetails?.name, "Jane Doe")
        XCTAssertEqual(
            confirmParams.paymentMethodType,
            .external(externalPaymentOption)
        )
    }

    func testCancelingPaymentOptionsDoesNotRestoreDeletedSavedPaymentMethod() {
        // Given a FlowController with a selected saved payment method
        let deletedPaymentMethod = STPPaymentMethod._testCard(id: "pm_deleted")
        let remainingPaymentMethod = STPPaymentMethod._testCard(id: "pm_remaining")
        CustomerPaymentOption.setLocalDefaultPaymentMethod(.stripeId(deletedPaymentMethod.stripeId), forCustomer: nil)
        let flowController = makeFlowController(savedPaymentMethods: [deletedPaymentMethod, remainingPaymentMethod])
        let completion = present(flowController, expectedDidCancel: true)

        // When the selected method is deleted while the sheet is open
        let presentedViewController = flowController.viewController as! PaymentSheetVerticalViewController
        selectSavedPaymentMethod(
            remainingPaymentMethod,
            from: [remainingPaymentMethod],
            in: presentedViewController
        )
        flowController.flowControllerViewControllerShouldClose(presentedViewController, didCancel: true)
        wait(for: [completion], timeout: 2)

        // Then the deleted method is not restored
        XCTAssertEqual(flowController.viewController.savedPaymentMethods.map(\.stripeId), [remainingPaymentMethod.stripeId])
        XCTAssertEqual(
            savedPaymentMethodID(flowController.viewController.selectedPaymentOption),
            remainingPaymentMethod.stripeId
        )
        XCTAssertEqual(CustomerPaymentOption.localDefaultPaymentMethod(for: nil), .stripeId(remainingPaymentMethod.stripeId))
    }

    func testCancelAfterReplacingLinkedBankRestoresSelectedBank() throws {
        // Given a linked bank was selected from the Instant Debits form
        let customerID = "cus_fc_linked_bank"
        defer { CustomerPaymentOption.setLocalDefaultPaymentMethod(nil, forCustomer: customerID) }
        var configuration = PaymentSheet.Configuration._testValue_MostPermissive(isApplePayEnabled: false)
        configuration.customer = .init(id: customerID, ephemeralKeySecret: "ek_test")
        configuration.defaultBillingDetails.email = "test@example.com"
        let loadResult = makeLoadResult(customerProvider: CustomerProvider(customer: configuration.customer))
        let flowController = PaymentSheet.FlowController(
            configuration: configuration,
            loadResult: loadResult,
            analyticsHelper: ._testValue()
        )
        let viewController = try XCTUnwrap(flowController.viewController as? PaymentSheetVerticalViewController)
        viewController.loadViewIfNeeded()

        let firstClose = present(flowController, expectedDidCancel: false)
        try tapRow(.new(paymentMethodType: .instantDebits), in: viewController)
        let linkedBank = InstantDebitsLinkedBank._testValue()
        let bankForm = try XCTUnwrap(viewController.formCache[.instantDebits] as? InstantDebitsPaymentMethodElement)
        bankForm.setLinkedBank(linkedBank)
        flowController.flowControllerViewControllerShouldClose(viewController, didCancel: false)
        wait(for: [firstClose], timeout: 2)
        XCTAssertEqual(flowController.paymentOption?.labels.sublabel, "••••6789")

        // When the user replaces it with Card, backs out to the list, and cancels
        let secondClose = present(flowController, expectedDidCancel: true)
        viewController.sheetNavigationBarDidBack(viewController.navigationBar)
        try tapRow(.new(paymentMethodType: .stripe(.card)), in: viewController)
        viewController.sheetNavigationBarDidBack(viewController.navigationBar)
        viewController.didTapOrSwipeToDismiss()
        wait(for: [secondClose], timeout: 2)

        // Then FlowController restores the selected linked-bank form, not a saved-PM row
        let restoredViewController = try XCTUnwrap(flowController.viewController as? PaymentSheetVerticalViewController)
        XCTAssertEqual(restoredViewController.paymentMethodFormViewController?.paymentMethodType, .instantDebits)
        XCTAssertEqual(flowController.paymentOption?.labels.sublabel, "••••6789")
        XCTAssertNil(CustomerPaymentOption.localDefaultPaymentMethod(for: customerID))
    }

    func testHorizontalRebuildRestoresSelectedBank() throws {
        // Given a completed Instant Debits selection that must be restored
        let linkedBank = InstantDebitsLinkedBank._testValue()
        let confirmParams = IntentConfirmParams(type: .instantDebits)
        confirmParams.instantDebitsLinkedBank = linkedBank
        let paymentMethod = try XCTUnwrap(linkedBank.paymentMethod.decode())
        var configuration = PaymentSheet.Configuration._testValue_MostPermissive(isApplePayEnabled: false)
        configuration.defaultBillingDetails.email = "test@example.com"

        // When the horizontal controller is rebuilt after cancellation
        let viewController = PaymentSheetFlowControllerViewController(
            configuration: configuration,
            loadResult: makeLoadResult(
                orientation: .horizontal,
                customerProvider: CustomerProvider(customer: configuration.customer)
            ),
            analyticsHelper: ._testValue(),
            initialState: .restoringAfterCancellation(
                .init(
                    paymentOption: .saved(paymentMethod: paymentMethod, confirmParams: confirmParams),
                    formConfirmParams: confirmParams
                )
            )
        )

        // Then it reconstructs the selected bank through its form
        guard case let .saved(restoredPaymentMethod, restoredConfirmParams) = viewController.selectedPaymentOption else {
            return XCTFail("Expected the linked bank to be restored")
        }
        XCTAssertEqual(restoredPaymentMethod.stripeId, paymentMethod.stripeId)
        XCTAssertEqual(restoredConfirmParams?.instantDebitsLinkedBank?.last4, "6789")
    }

    func testHorizontalRebuildPreservesCardSelectionOverLinkCustomerDefault() {
        // Given Link is the customer's default, but the customer completed the card form
        let customerID = "cus_fc_card_over_link_default"
        defer { CustomerPaymentOption.setLocalDefaultPaymentMethod(nil, forCustomer: customerID) }
        CustomerPaymentOption.setLocalDefaultPaymentMethod(.link, forCustomer: customerID)

        var configuration = PaymentSheet.Configuration._testValue_MostPermissive(isApplePayEnabled: false)
        configuration.customer = .init(id: customerID, ephemeralKeySecret: "ek_test")
        configuration.defaultBillingDetails.address.country = "US"
        configuration.defaultBillingDetails.address.postalCode = "12345"
        let confirmParams = IntentConfirmParams(
            params: ._testCardValue(),
            type: .stripe(.card)
        )
        confirmParams.setDefaultBillingDetailsIfNecessary(for: configuration)

        // When an ordinary session update rebuilds the horizontal controller
        let viewController = PaymentSheetFlowControllerViewController(
            configuration: configuration,
            loadResult: makeLoadResult(
                orientation: .horizontal,
                customerProvider: CustomerProvider(customer: configuration.customer)
            ),
            analyticsHelper: ._testValue(),
            initialState: .preservingFormInput(from: .new(confirmParams: confirmParams))
        )

        // Then the customer's card selection wins over the default Link selection
        XCTAssertEqual(viewController.selectedPaymentOption?.paymentMethodType, .stripe(.card))
    }

    func testNativeLinkSelectionInPlaceOfFlowControllerSyncsCheckoutBillingAddressBeforeCompleting() async throws {
        // Given a Checkout FlowController presenting its payment options
        let flowController = makeFlowController(savedPaymentMethods: [])
        let updater = RecordingCheckoutSessionBillingAddressUpdater(suspendsUpdate: true)
        flowController.viewController.checkout = updater
        var didComplete = false
        let completed = expectation(description: "presentPaymentOptions completion")
        flowController.presentPaymentOptions(from: UIViewController()) { didCancel in
            XCTAssertFalse(didCancel)
            didComplete = true
            completed.fulfill()
        }

        // When native Link, presented in place of the payment options, returns payment details with a US billing address
        let confirmOption = makeLinkConfirmOption(billingAddress: BillingAddress(postalCode: "94080", countryCode: "US"))
        flowController.handleNativeLinkSelection(
            confirmOption: confirmOption,
            shouldReturnToPaymentSheet: false,
            returnToPaymentSheet: { XCTFail("Expected the selection to complete") }
        )

        // Then the billing address is synced to Checkout before the selection is reported
        await fulfillment(of: [updater.updateStarted], timeout: 1)
        XCTAssertEqual(updater.addresses.map(\.country), ["US"])
        XCTAssertEqual(updater.addresses.map(\.postalCode), ["94080"])
        XCTAssertFalse(didComplete)
        updater.resumeUpdate()
        await fulfillment(of: [completed], timeout: 1)
        XCTAssertIdentical(selectedLinkPaymentDetails(flowController), linkPaymentDetails(confirmOption))
    }

    func testNativeLinkSelectionInPlaceOfFlowControllerReturnsToPaymentOptionsWhenCheckoutBillingSyncFails() async throws {
        // Given a Checkout FlowController presenting its payment options, whose billing address sync fails
        let flowController = makeFlowController(savedPaymentMethods: [])
        let updater = FailingCheckoutSessionBillingAddressUpdater()
        flowController.viewController.checkout = updater
        flowController.presentPaymentOptions(from: UIViewController()) { _ in
            XCTFail("Expected payment options to stay open")
        }

        // When native Link, presented in place of the payment options, returns payment details with a billing address
        let confirmOption = makeLinkConfirmOption(billingAddress: BillingAddress(postalCode: "94080", countryCode: "US"))
        let returnedToPaymentOptions = expectation(description: "Returned to payment options")
        flowController.handleNativeLinkSelection(
            confirmOption: confirmOption,
            shouldReturnToPaymentSheet: false,
            returnToPaymentSheet: { returnedToPaymentOptions.fulfill() }
        )

        // Then the payment options are shown again with the Link selection kept, so the customer can try again
        await fulfillment(of: [updater.updateStarted, returnedToPaymentOptions], timeout: 1)
        XCTAssertIdentical(selectedLinkPaymentDetails(flowController), linkPaymentDetails(confirmOption))
    }

    private func selectedLinkPaymentDetails(_ flowController: PaymentSheet.FlowController) -> ConsumerPaymentDetails? {
        flowController.viewController.linkConfirmOption.flatMap(linkPaymentDetails)
    }

    private func linkPaymentDetails(_ confirmOption: PaymentSheet.LinkConfirmOption) -> ConsumerPaymentDetails? {
        guard case let .withPaymentDetails(_, _, paymentDetails, _, _) = confirmOption else {
            return nil
        }
        return paymentDetails
    }

    private func makeLinkConfirmOption(billingAddress: BillingAddress) -> PaymentSheet.LinkConfirmOption {
        guard case let .withPaymentDetails(brand, account, paymentDetails, confirmationExtras, shippingAddress) = CheckoutTestHelpers.makeLinkConfirmOption() else {
            preconditionFailure("Expected Link payment details fixture")
        }
        return .withPaymentDetails(
            brand: brand,
            account: account,
            paymentDetails: ConsumerPaymentDetails(
                stripeID: paymentDetails.stripeID,
                details: paymentDetails.details,
                billingAddress: billingAddress,
                billingEmailAddress: paymentDetails.billingEmailAddress,
                nickname: paymentDetails.nickname,
                isDefault: paymentDetails.isDefault
            ),
            confirmationExtras: confirmationExtras,
            shippingAddress: shippingAddress
        )
    }

    private func makeFlowController(
        savedPaymentMethods: [STPPaymentMethod],
        orientation: PaymentSheet.PaymentMethodLayout.ResolvedLayout = .vertical
    ) -> PaymentSheet.FlowController {
        let loadResult = PaymentSheetLoader.LoadResult(
            intent: ._testPaymentIntent(paymentMethodTypes: [.card]),
            elementsSession: ._testCardValue(),
            savedPaymentMethods: savedPaymentMethods,
            paymentMethodTypes: [.stripe(.card)],
            paymentMethodMessagingPromotionsHelper: ._testValue(),
            paymentMethodOrientation: orientation,
            customerProvider: CustomerProvider(customer: nil)
        )
        return PaymentSheet.FlowController(
            configuration: PaymentSheet.Configuration(),
            loadResult: loadResult,
            analyticsHelper: ._testValue()
        )
    }

    private func savedPaymentMethodID(_ paymentOption: PaymentOption?) -> String? {
        guard case let .saved(paymentMethod, _) = paymentOption else {
            return nil
        }
        return paymentMethod.stripeId
    }

    private func selectSavedPaymentMethod(
        _ paymentMethod: STPPaymentMethod,
        from paymentMethods: [STPPaymentMethod],
        in viewController: PaymentSheetVerticalViewController
    ) {
        let reorderedPaymentMethods = [paymentMethod] + paymentMethods.filter { $0.stripeId != paymentMethod.stripeId }
        let manageViewController = VerticalSavedPaymentMethodsViewController(
            configuration: viewController.configuration,
            customerProvider: CustomerProvider(customer: viewController.configuration.customer),
            checkoutSavedPaymentMethodUpdater: nil,
            selectedPaymentMethod: paymentMethod,
            paymentMethods: reorderedPaymentMethods,
            elementsSession: viewController.elementsSession,
            analyticsHelper: viewController.analyticsHelper,
            defaultPaymentMethod: nil
        )
        CustomerPaymentOption.setLocalDefaultPaymentMethod(.stripeId(paymentMethod.stripeId), forCustomer: nil)
        viewController.didComplete(
            viewController: manageViewController,
            with: paymentMethod,
            latestPaymentMethods: reorderedPaymentMethods,
            didTapToDismiss: false,
            defaultPaymentMethod: nil
        )
    }

    private func assertCancelingPaymentOptionsRestoresPreviousSavedPaymentMethod(
        orientation: PaymentSheet.PaymentMethodLayout.ResolvedLayout
    ) {
        // Given a FlowController with a selected saved payment method
        let firstPaymentMethod = STPPaymentMethod._testCard(id: "pm_first")
        let secondPaymentMethod = STPPaymentMethod._testCard(id: "pm_second")
        CustomerPaymentOption.setLocalDefaultPaymentMethod(.stripeId(firstPaymentMethod.stripeId), forCustomer: nil)
        let flowController = makeFlowController(
            savedPaymentMethods: [firstPaymentMethod, secondPaymentMethod],
            orientation: orientation
        )
        XCTAssertEqual(savedPaymentMethodID(flowController.viewController.selectedPaymentOption), firstPaymentMethod.stripeId)
        let completion = present(flowController, expectedDidCancel: true)

        // When a different saved payment method is selected and the sheet is canceled
        switch orientation {
        case .horizontal:
            CustomerPaymentOption.setLocalDefaultPaymentMethod(.stripeId(secondPaymentMethod.stripeId), forCustomer: nil)
            flowController.updateForWalletButtonsView()
        case .vertical:
            selectSavedPaymentMethod(
                secondPaymentMethod,
                from: [firstPaymentMethod, secondPaymentMethod],
                in: flowController.viewController as! PaymentSheetVerticalViewController
            )
        }
        XCTAssertEqual(savedPaymentMethodID(flowController.viewController.selectedPaymentOption), secondPaymentMethod.stripeId)
        flowController.flowControllerViewControllerShouldClose(flowController.viewController, didCancel: true)
        wait(for: [completion], timeout: 2)

        // Then the previous payment option and persisted selection are restored
        XCTAssertEqual(savedPaymentMethodID(flowController.viewController.selectedPaymentOption), firstPaymentMethod.stripeId)
        XCTAssertEqual(CustomerPaymentOption.localDefaultPaymentMethod(for: nil), .stripeId(firstPaymentMethod.stripeId))
    }

    private func makeLoadResult(
        orientation: PaymentSheet.PaymentMethodLayout.ResolvedLayout = .vertical,
        customerProvider: CustomerProvider
    ) -> PaymentSheetLoader.LoadResult {
        return PaymentSheetLoader.LoadResult(
            intent: ._testPaymentIntent(paymentMethodTypes: [.card]),
            elementsSession: ._testValue(paymentMethodTypes: ["card"], isLinkPassthroughModeEnabled: true),
            savedPaymentMethods: [],
            paymentMethodTypes: [.stripe(.card), .instantDebits],
            paymentMethodMessagingPromotionsHelper: ._testValue(),
            paymentMethodOrientation: orientation,
            customerProvider: customerProvider
        )
    }

    private func present(
        _ flowController: PaymentSheet.FlowController,
        expectedDidCancel: Bool
    ) -> XCTestExpectation {
        let closed = expectation(description: "presentPaymentOptions completion")
        flowController.presentPaymentOptions(from: UIViewController()) { didCancel in
            XCTAssertEqual(didCancel, expectedDidCancel)
            closed.fulfill()
        }
        return closed
    }

    private func tapRow(_ type: RowButtonType, in viewController: PaymentSheetVerticalViewController) throws {
        let row = try XCTUnwrap(
            viewController.paymentMethodListViewController?.rowButtons.first(where: { $0.type == type }),
            "No row button of type \(type)"
        )
        viewController.paymentMethodListViewController?.didTap(rowButton: row, selection: row.type)
    }
}

@MainActor
private final class RecordingCheckoutSessionBillingAddressUpdater: CheckoutSessionUpdater {
    let updateStarted = XCTestExpectation(description: "Billing tax region update started")
    private(set) var addresses: [CheckoutElementsController.Address] = []

    private let suspendsUpdate: Bool
    private var updateContinuation: CheckedContinuation<Void, Never>?

    init(suspendsUpdate: Bool) {
        self.suspendsUpdate = suspendsUpdate
    }

    func updateBillingTaxRegionIfNecessaryForPaymentSheet(
        address: CheckoutElementsController.Address,
        canUpdateWhileSheetPresented: Bool
    ) async throws -> CheckoutElementsController.Session {
        addresses.append(address)
        if suspendsUpdate {
            await withCheckedContinuation { continuation in
                updateContinuation = continuation
                updateStarted.fulfill()
            }
        } else {
            updateStarted.fulfill()
        }
        guard case .checkout(let session) = Intent._testCheckoutSession(automaticTaxEnabled: true, automaticTaxAddressSource: "billing") else {
            preconditionFailure("Expected a Checkout Session")
        }
        return session
    }

    func resumeUpdate() {
        updateContinuation?.resume()
        updateContinuation = nil
    }

    // These tests only sync billing tax, so saved payment method changes are unexpected.
    func detachSavedPaymentMethod(_ paymentMethodID: String) async throws {
        XCTFail("Unexpected saved payment method removal")
    }

    func updateSavedPaymentMethod(
        _ paymentMethodID: String,
        billingDetails: CheckoutElementsController.PaymentMethodBillingDetails?,
        expiryDetails: CheckoutElementsController.PaymentMethodExpiryDetails?
    ) async throws -> CheckoutElementsController.Session {
        XCTFail("Unexpected saved payment method update")
        throw CheckoutError.apiError(
            message: NSError.stp_genericErrorOccurredMessage()
        )
    }
}

@MainActor
private final class FailingCheckoutSessionBillingAddressUpdater: CheckoutSessionUpdater {
    let updateStarted = XCTestExpectation(description: "Billing tax region update started")

    func updateBillingTaxRegionIfNecessaryForPaymentSheet(
        address: CheckoutElementsController.Address,
        canUpdateWhileSheetPresented: Bool
    ) async throws -> CheckoutElementsController.Session {
        updateStarted.fulfill()
        throw CheckoutError.apiError(
            message: NSError.stp_genericErrorOccurredMessage()
        )
    }

    // These tests only sync billing tax, so saved payment method changes are unexpected.
    func detachSavedPaymentMethod(_ paymentMethodID: String) async throws {
        XCTFail("Unexpected saved payment method removal")
    }

    func updateSavedPaymentMethod(
        _ paymentMethodID: String,
        billingDetails: CheckoutElementsController.PaymentMethodBillingDetails?,
        expiryDetails: CheckoutElementsController.PaymentMethodExpiryDetails?
    ) async throws -> CheckoutElementsController.Session {
        XCTFail("Unexpected saved payment method update")
        throw CheckoutError.apiError(
            message: NSError.stp_genericErrorOccurredMessage()
        )
    }
}
