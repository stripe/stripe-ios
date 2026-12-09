//
//  PaymentSheetVerticalViewControllerTest.swift
//  StripePaymentSheetTests
//
//  Created by Yuki Tokuhiro on 6/4/24.
//

@_spi(InternalOnlyAPI) import StripeCore
@_spi(InternalOnlyAPI) import StripeCoreTestUtils
@_spi(InternalOnlyAPI) import StripePayments
@_spi(InternalOnlyAPI) @testable import StripePaymentSheet
@_spi(InternalOnlyAPI) import StripeUICore
import XCTest

@MainActor
final class PaymentSheetVerticalViewControllerTest: XCTestCase {

    override func setUpWithError() throws {
        let expectation = expectation(description: "Load address specs")
        AddressSpecProvider.shared.loadAddressSpecs {
            expectation.fulfill()
        }
        waitForExpectations(timeout: 1)
    }

    func testInitialScreen() throws {
        let analyticsClientV2 = MockAnalyticsClientV2()
        let arbId = "arb_pmm_123"
        let experimentsData = ExperimentsData(
            arbId: arbId,
            experimentAssignments: [
                PaymentMethodMessagingPromotionsExperiment.experimentName: .treatment,
            ],
            allResponseFields: [:]
        )
        let analyticsHelper = PaymentSheetAnalyticsHelper(
            integrationShape: .complete,
            configuration: PaymentSheet.Configuration(),
            analyticsClient: STPTestingAnalyticsClient(),
            analyticsClientV2: analyticsClientV2
        )

        func makeViewController(loadResult: PaymentSheetLoader.LoadResult) -> PaymentSheetVerticalViewController {
            return PaymentSheetVerticalViewController(
                configuration: ._testValue_MostPermissive(),
                loadResult: loadResult,
                isFlowController: false,
                analyticsHelper: analyticsHelper,
                previousPaymentOption: nil
            )
        }
        // TODO: Test other things like `selectedPaymentOption`
        // If there are saved PMs, always show the list, even if there's only one other PM
        let elementsSession = STPElementsSession._testValue(experimentsData: experimentsData)
        let intent = Intent._testPaymentIntent(paymentMethodTypes: [.card])
        let promotionsHelper = try XCTUnwrap(PaymentMethodMessagingPromotionsHelper(
            elementsSession: elementsSession,
            intent: intent,
            configuration: PaymentSheet.Configuration(),
            paymentMethodTypes: [.stripe(.card)],
            experimentAnalyticsHelper: analyticsHelper.experimentAnalyticsHelper,
            analyticsHelper: analyticsHelper
        ))
        promotionsHelper.fetchData()
        let savedPMsLoadResult = PaymentSheetLoader.LoadResult(
            intent: intent,
            elementsSession: elementsSession,
            savedPaymentMethods: [._testCard()],
            paymentMethodTypes: [.stripe(.card)],
            paymentMethodMessagingPromotionsHelper: promotionsHelper,
            paymentMethodOrientation: .vertical,
            customerProvider: CustomerProvider(customer: nil)
        )
        XCTAssertTrue(makeViewController(loadResult: savedPMsLoadResult).children.first is VerticalPaymentMethodListViewController)

        // Verify PMM experiment exposure was logged exactly once with correct params
        let exposurePayloads = analyticsClientV2.loggedAnalyticPayloads(withEventName: ExperimentAnalyticsHelper.eventName)
        XCTAssertEqual(exposurePayloads.count, 1)
        if let payload = exposurePayloads.first {
            XCTAssertEqual(payload["arb_id"] as? String, arbId)
            XCTAssertEqual(payload["experiment_retrieved"] as? String, PaymentMethodMessagingPromotionsExperiment.experimentName)
            XCTAssertEqual(payload["assignment_group"] as? String, ExperimentGroup.treatment.rawValue)
        }

        // If there are no saved payment methods and we have only one payment method and it collects user input, display the form directly
        let formDirectlyResult = PaymentSheetLoader.LoadResult(
            intent: ._testPaymentIntent(paymentMethodTypes: [.card]),
            elementsSession: ._testCardValue(),
            savedPaymentMethods: [],
            paymentMethodTypes: [.stripe(.card)],
            paymentMethodMessagingPromotionsHelper: ._testValue(),
            paymentMethodOrientation: .vertical,
            customerProvider: CustomerProvider(customer: nil)
        )
        XCTAssertTrue(makeViewController(loadResult: formDirectlyResult).children.first is PaymentMethodFormViewController)

        // If there are no saved payment methods and we have only one payment method and it doesn't collect user input, display the list
        let onlyOnePM = PaymentSheetLoader.LoadResult(
            intent: ._testPaymentIntent(paymentMethodTypes: [.card]),
            elementsSession: ._testCardValue(),
            savedPaymentMethods: [._testCard()],
            paymentMethodTypes: [.stripe(.card)],
            paymentMethodMessagingPromotionsHelper: ._testValue(),
            paymentMethodOrientation: .vertical,
            customerProvider: CustomerProvider(customer: nil)
        )
        XCTAssertTrue(makeViewController(loadResult: onlyOnePM).children.first is VerticalPaymentMethodListViewController)

        // If there are no saved payment methods and we have multiple PMs, display the list
        let multiplePMs = PaymentSheetLoader.LoadResult(
            intent: ._testPaymentIntent(paymentMethodTypes: [.card]),
            elementsSession: ._testCardValue(),
            savedPaymentMethods: [._testCard()],
            paymentMethodTypes: [.stripe(.card)],
            paymentMethodMessagingPromotionsHelper: ._testValue(),
            paymentMethodOrientation: .vertical,
            customerProvider: CustomerProvider(customer: nil)
        )
        XCTAssertTrue(makeViewController(loadResult: multiplePMs).children.first is VerticalPaymentMethodListViewController)

        // If there are no saved payment methods and we have one PM and Link, display the list
        let onePMAndLink = PaymentSheetLoader.LoadResult(
            intent: ._testPaymentIntent(paymentMethodTypes: [.card]),
            elementsSession: ._testCardValue(),
            savedPaymentMethods: [._testCard()],
            paymentMethodTypes: [.stripe(.card)],
            paymentMethodMessagingPromotionsHelper: ._testValue(),
            paymentMethodOrientation: .vertical,
            customerProvider: CustomerProvider(customer: nil)
        )
        XCTAssertTrue(makeViewController(loadResult: onePMAndLink).children.first is VerticalPaymentMethodListViewController)

        // If there are no saved payment methods and we have one PM and Apple Pay, display the list
        let onePMAndApplePay = PaymentSheetLoader.LoadResult(
            intent: ._testPaymentIntent(paymentMethodTypes: [.card]),
            elementsSession: ._testCardValue(),
            savedPaymentMethods: [._testCard()],
            paymentMethodTypes: [.stripe(.card)],
            paymentMethodMessagingPromotionsHelper: ._testValue(),
            paymentMethodOrientation: .vertical,
            customerProvider: CustomerProvider(customer: nil)
        )
        XCTAssertTrue(makeViewController(loadResult: onePMAndApplePay).children.first is VerticalPaymentMethodListViewController)
    }

    func testFlowControllerDefaults() {
        let savedPM = STPPaymentMethod._testCard()
        func makeVC(
            configuration: PaymentSheet.Configuration,
            hasSavedPM: Bool = true,
            previousPaymentOption: PaymentSheet.PaymentOption? = nil
        ) -> PaymentSheetVerticalViewController {
            let intent = Intent._testPaymentIntent(paymentMethodTypes: [.card])
            let loadResult = PaymentSheetLoader.LoadResult(
                intent: intent,
                elementsSession: ._testValue(paymentMethodTypes: ["card"], isLinkPassthroughModeEnabled: true),
                savedPaymentMethods: hasSavedPM ? [savedPM] : [],
                paymentMethodTypes: [.stripe(.card)],
                paymentMethodMessagingPromotionsHelper: ._testValue(),
                paymentMethodOrientation: .vertical,
                customerProvider: CustomerProvider(customer: configuration.customer)
            )
            return PaymentSheetVerticalViewController(
                configuration: configuration,
                loadResult: loadResult,
                isFlowController: true,
                analyticsHelper: ._testValue(),
                previousPaymentOption: previousPaymentOption
            )
        }

        // If there's a customer default...
        CustomerPaymentOption.setLocalDefaultPaymentMethod(.link, forCustomer: "cus_test")
        var configuration = PaymentSheet.Configuration()
        configuration.customer = .init(id: "cus_test", ephemeralKeySecret: "")
        configuration.applePay = .init(merchantId: "merch_test", merchantCountryCode: "US")
        // ...it should default to that...
        var vc = makeVC(configuration: configuration)
        XCTAssertEqual(vc.paymentMethodListViewController?.currentSelection, .link)

        // If the customer default won't appear in the list...
        CustomerPaymentOption.setLocalDefaultPaymentMethod(.stripeId("non_existent"), forCustomer: "cus_test")
        // ...it should default to Apple Pay
        vc = makeVC(configuration: configuration)
        XCTAssertEqual(vc.paymentMethodListViewController?.currentSelection, .applePay)

        // If there's no customer default...
        CustomerPaymentOption.setLocalDefaultPaymentMethod(nil, forCustomer: "cus_test")
        // ...it should default to Apple Pay
        vc = makeVC(configuration: configuration)
        XCTAssertEqual(vc.paymentMethodListViewController?.currentSelection, .applePay)

        // And if Apple Pay is disabled...
        configuration.applePay = nil
        // ...it should default to the saved PM
        vc = makeVC(configuration: configuration)
        XCTAssertEqual(vc.paymentMethodListViewController?.currentSelection, .saved(paymentMethod: ._testCard()))

        // And if there is no saved PM but Link is the customer default...
        CustomerPaymentOption.setLocalDefaultPaymentMethod(.link, forCustomer: "cus_test")
        vc = makeVC(configuration: configuration, hasSavedPM: false)
        // ...it should default to the Link wallet button
        if case .link(.wallet) = vc.selectedPaymentOption {
            // Expected
        } else {
            XCTFail("Expected Link wallet to be selected")
        }

        // Given there is a previous selection
        let previousPaymentOption = PaymentSheet.PaymentOption.saved(paymentMethod: savedPM, confirmParams: nil)

        // When vertical FlowController is initialized with Link as the customer default
        vc = makeVC(
            configuration: configuration,
            previousPaymentOption: previousPaymentOption
        )
        // Then it should not be overridden by the Link customer default
        XCTAssertEqual(vc.paymentMethodListViewController?.currentSelection, .saved(paymentMethod: savedPM))
        if case let .saved(paymentMethod: paymentMethod, confirmParams: nil) = vc.selectedPaymentOption {
            XCTAssertEqual(paymentMethod, savedPM)
        } else {
            XCTFail("Expected the previous saved PM to remain selected")
        }

        // And if there is no saved PM or customer default...
        CustomerPaymentOption.setLocalDefaultPaymentMethod(nil, forCustomer: "cus_test")
        vc = makeVC(configuration: configuration, hasSavedPM: false)
        // ...it should default to nothing
        XCTAssertNil(vc.selectedPaymentOption)
    }

    func testPaymentSheetDefaults() {
        let savedPM = STPPaymentMethod._testCard()
        func makeVC(configuration: PaymentSheet.Configuration, hasSavedPM: Bool = true) -> PaymentSheetVerticalViewController {
            let intent = Intent._testPaymentIntent(paymentMethodTypes: [.card])
            let loadResult = PaymentSheetLoader.LoadResult(
                intent: intent,
                elementsSession: ._testValue(paymentMethodTypes: ["card"], isLinkPassthroughModeEnabled: true),
                savedPaymentMethods: hasSavedPM ? [savedPM] : [],
                paymentMethodTypes: [.stripe(.card)],
                paymentMethodMessagingPromotionsHelper: ._testValue(),
                paymentMethodOrientation: .vertical,
                customerProvider: CustomerProvider(customer: configuration.customer)
            )
            return PaymentSheetVerticalViewController(
                configuration: configuration,
                loadResult: loadResult,
                isFlowController: false,
                analyticsHelper: ._testValue(),
                previousPaymentOption: nil
            )
        }

        var configuration = PaymentSheet.Configuration()
        configuration.customer = .init(id: "cus_test", ephemeralKeySecret: "")
        configuration.applePay = .init(merchantId: "merch_test", merchantCountryCode: "US")

        // If the customer default is a saved PM...
        CustomerPaymentOption.setLocalDefaultPaymentMethod(.stripeId(savedPM.stripeId), forCustomer: "cus_test")
        // ...it should default to that...
        var vc = makeVC(configuration: configuration)
        XCTAssertEqual(vc.paymentMethodListViewController?.currentSelection, .saved(paymentMethod: savedPM))

        // If the customer default doesn't appear in the list (Apple Pay / Link)
        CustomerPaymentOption.setLocalDefaultPaymentMethod(.applePay, forCustomer: "cus_test")
        vc = makeVC(configuration: configuration)
        // ...it should default to the saved PM
        XCTAssertEqual(vc.paymentMethodListViewController?.currentSelection, .saved(paymentMethod: savedPM))
        CustomerPaymentOption.setLocalDefaultPaymentMethod(.link, forCustomer: "cus_test")
        vc = makeVC(configuration: configuration)
        XCTAssertEqual(vc.paymentMethodListViewController?.currentSelection, .saved(paymentMethod: savedPM))

        // If there is no saved PM...
        vc = makeVC(configuration: configuration, hasSavedPM: false)
        // ...it should default to nothing
        XCTAssertEqual(vc.paymentMethodListViewController?.currentSelection, nil)
    }

    func testNativeSheetTitlesTheVisibleScreen() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "The native sheet is phone-only.")
        try XCTSkipIf(
            PaymentSheet.NativeSheetFeatureFlags.isNativeSheetRequiredForDevice,
            "This device always uses the native sheet, so the legacy sheet can't be exercised."
        )

        func makeViewController(savedPaymentMethods: [STPPaymentMethod], usesNativeSheet: Bool) -> PaymentSheetVerticalViewController {
            PaymentSheetVerticalViewController(
                configuration: ._testValue_MostPermissive(isApplePayEnabled: false),
                nativeSheetPresentation: .init(isEnabled: usesNativeSheet),
                loadResult: .init(
                    intent: ._testPaymentIntent(paymentMethodTypes: [.card]),
                    elementsSession: ._testCardValue(),
                    savedPaymentMethods: savedPaymentMethods,
                    paymentMethodTypes: [.stripe(.card)],
                    paymentMethodMessagingPromotionsHelper: ._testValue(),
                    paymentMethodOrientation: .vertical,
                    customerProvider: CustomerProvider(customer: nil)
                ),
                isFlowController: false,
                analyticsHelper: ._testValue(),
                previousPaymentOption: nil
            )
        }

        // Given the native sheet showing the payment method list
        let list = makeViewController(savedPaymentMethods: [._testCard()], usesNativeSheet: true)
        XCTAssertTrue(list.children.first is VerticalPaymentMethodListViewController)

        // Then the sheet's navigation bar names the list
        XCTAssertEqual(list.navigationBar.screenTitle, String.Localized.sheet_title_payment_method)

        // Given the native sheet showing a card form instead
        let form = makeViewController(savedPaymentMethods: [], usesNativeSheet: true)
        XCTAssertTrue(form.children.first is PaymentMethodFormViewController)

        // Then the bar carries the form's title, and the form has no header view left to repeat it
        XCTAssertEqual(form.navigationBar.screenTitle, String.Localized.sheet_title_card_details)
        XCTAssertNil((form.children.first as? PaymentMethodFormViewController)?.headerView)

        // ...and the legacy sheet names itself the same way, but keeps its heading in the content: its bar
        // never draws a title
        let legacyForm = makeViewController(savedPaymentMethods: [], usesNativeSheet: false)
        XCTAssertEqual(legacyForm.navigationBar.screenTitle, String.Localized.sheet_title_card_details)
        XCTAssertFalse(legacyForm.navigationBar.usesSystemNavigationBar)
        XCTAssertTrue((legacyForm.children.first as? PaymentMethodFormViewController)?.headerView is FormHeaderView)
    }
}
