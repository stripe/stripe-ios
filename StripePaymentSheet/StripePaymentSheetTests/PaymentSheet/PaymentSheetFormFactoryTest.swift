//
//  PaymentSheetFormFactoryTest.swift
//  StripeiOS Tests
//
//  Created by Yuki Tokuhiro on 6/19/21.
//  Copyright © 2021 Stripe, Inc. All rights reserved.
//

import XCTest

@testable@_spi(InternalOnlyAPI) import StripeCore
@testable@_spi(InternalOnlyAPI) import StripePayments
@testable@_spi(InternalOnlyAPI) @_spi(PaymentMethodOptionsSetupFutureUsagePreview) @_spi(CheckoutSessionPreview) import StripePaymentSheet
@testable@_spi(InternalOnlyAPI) import StripePaymentsTestUtils
@testable@_spi(InternalOnlyAPI) import StripePaymentsUI
@testable@_spi(InternalOnlyAPI) import StripeUICore

private final class ParamsCountingPaymentMethodElement: PaymentMethodElement {
    var collectsUserInput: Bool = false
    var updateParamsCallCount = 0

    func updateParams(params: IntentConfirmParams) -> IntentConfirmParams? {
        updateParamsCallCount += 1
        return params
    }

    weak var delegate: ElementDelegate?
    lazy var view: UIView = { UIView() }()
}

private struct BankFormExpectation {
    let paymentMethod: STPPaymentMethodType
    let apiPath: String
    let itemCount: Int
    let firstValue: String
    let lastValue: String
}

@MainActor
class PaymentSheetFormFactoryTest: XCTestCase {
    private func extractBNPLHeaderView(from subtitle: SubtitleElement) -> BNPLFormHeaderView? {
        if let headerView = subtitle.view as? BNPLFormHeaderView {
            return headerView
        }
        return subtitle.view.subviews.compactMap { $0 as? BNPLFormHeaderView }.first
    }

    func testMakeKlarnaHeader_DefaultsToLegacyHeader() {
        let factory = PaymentSheetFormFactory(
            intent: ._testPaymentIntent(paymentMethodTypes: [.klarna], currency: "eur"),
            elementsSession: ._testValue(paymentMethodTypes: ["klarna"]),
            configuration: .paymentElement(PaymentSheet.Configuration._testValue_MostPermissive(), customerProvider: CustomerProvider(customer: nil)),
            paymentMethod: .stripe(.klarna),
            paymentMethodOrientation: .vertical,
            accountService: LinkAccountService(
                apiClient: STPAPIClient(publishableKey: "pk_test_factory"),
                elementsSession: ._testValue(),
                analyticsHelper: .init()
            ),
            analyticsHelper: nil
        )

        let header = factory.makeKlarnaHeader()
        let headerView = extractBNPLHeaderView(from: header)

        XCTAssertNil(headerView)
    }
    private func makeCheckoutSessionContext(
        offerSave: Bool? = nil,
        hasCustomer: Bool = true,
        configuration: PaymentSheet.Configuration = .init()
    ) -> (intent: Intent, configuration: PaymentSheetFormFactoryConfig) {
        var overrides: [String: Any] = [
            "status": "open",
        ]
        if hasCustomer {
            overrides["customer"] = ["id": "cus_test_checkout_save"]
        }
        if let offerSave {
            overrides["saved_payment_method_options"] = ["payment_method_save": offerSave ? "enabled" : "disabled"]
        }
        let session = CheckoutTestHelpers.makeSession(overrides).makePublicSession()
        return (
            .checkout(session),
            .paymentElement(configuration, customerProvider: CustomerProvider(checkoutSession: session))
        )
    }

    func testUpdatesParams() {
        var configuration = PaymentSheet.Configuration()
        configuration.defaultBillingDetails.name = "Name"
        configuration.defaultBillingDetails.email = "email@stripe.com"
        let factory = PaymentSheetFormFactory(
            intent: ._testValue(),
            elementsSession: ._testCardValue(),
            configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
            paymentMethod: .stripe(.SEPADebit)
        )
        let name = factory.makeName()
        let email = factory.makeEmail()
        let checkbox = factory.makeSaveCheckbox { _ in }

        let form = FormElement(elements: [name, email, checkbox])
        let params = form.updateParams(params: IntentConfirmParams(type: .stripe(.SEPADebit)))

        XCTAssertEqual(params?.paymentMethodParams.billingDetails?.name, "Name")
        XCTAssertEqual(params?.paymentMethodParams.billingDetails?.email, "email@stripe.com")
        XCTAssertEqual(params?.paymentMethodParams.type, .SEPADebit)
        XCTAssertEqual(params?.paymentMethodType, .stripe(.SEPADebit))
    }

    func testPaymentMethodElementWrapperDoesNotImplicitlyUpdateParamsFromWrappedElement() {
        // Given
        let element = ParamsCountingPaymentMethodElement()
        let wrapper = PaymentMethodElementWrapper(element) { _, params in params }

        // When
        _ = wrapper.updateParams(params: IntentConfirmParams(type: .stripe(.card)))

        // Then
        XCTAssertEqual(element.updateParamsCallCount, 0)
    }

    func testPaymentMethodElementWrapperExplicitlyUpdatesParamsFromWrappedElementOnce() {
        // Given
        let element = ParamsCountingPaymentMethodElement()
        let wrapper = PaymentMethodElementWrapper(updatingParamsFrom: element) { _, params in params }

        // When
        _ = wrapper.updateParams(params: IntentConfirmParams(type: .stripe(.card)))

        // Then
        XCTAssertEqual(element.updateParamsCallCount, 1)
    }

    func testPaymentMethodElementWrapperUpdatingParamsFromTextFieldStillValidates() {
        // Given
        let textField = TextFieldElement(
            configuration: TextFieldElement.PANConfiguration(),
            theme: .default
        )
        var paramsUpdaterCallCount = 0
        let wrapper = PaymentMethodElementWrapper(updatingParamsFrom: textField) { _, params in
            paramsUpdaterCallCount += 1
            return params
        }

        // When
        let params = wrapper.updateParams(params: IntentConfirmParams(type: .stripe(.card)))

        // Then
        XCTAssertNil(params)
        XCTAssertEqual(paramsUpdaterCallCount, 0)
    }

    func testDefaultsApplierWrapperUpdatesParamsFromWrappedElementOnce() {
        // Given
        let factory = PaymentSheetFormFactory(
            intent: ._testValue(),
            elementsSession: ._testCardValue(),
            configuration: .paymentElement(PaymentSheet.Configuration(), customerProvider: CustomerProvider(customer: nil)),
            paymentMethod: .stripe(.card)
        )
        let element = ParamsCountingPaymentMethodElement()
        let wrapper = factory.makeDefaultsApplierWrapper(for: element)

        // When
        _ = wrapper.updateParams(params: IntentConfirmParams(type: .stripe(.card)))

        // Then
        XCTAssertEqual(element.updateParamsCallCount, 1)
    }

    func testNameOverrideApiPathBySpec() {
        var configuration = PaymentSheet.Configuration()
        configuration.defaultBillingDetails.name = "someName"
        let factory = PaymentSheetFormFactory(
            intent: ._testValue(),
            elementsSession: ._testCardValue(),
            configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
            paymentMethod: .stripe(.FPX)
        )
        let name = factory.makeName(apiPath: "custom_location[name]")
        let params = IntentConfirmParams(type: .stripe(.FPX))

        let updatedParams = name.updateParams(params: params)

        XCTAssertNil(updatedParams?.paymentMethodParams.billingDetails?.name)
        XCTAssertEqual(
            updatedParams?.paymentMethodParams.additionalAPIParameters["custom_location[name]"]
                as! String,
            "someName"
        )
        XCTAssertEqual(updatedParams?.paymentMethodParams.type, .FPX)

        // Using the params as previous customer input...
        let name_with_previous_customer_input = PaymentSheetFormFactory(
            intent: ._testValue(), elementsSession: ._testCardValue(),
            configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
            paymentMethod: .stripe(.FPX),
            previousCustomerInput: updatedParams
        ).makeName(apiPath: "custom_location[name]")
        // ...should result in a valid element filled out with the previous customer input
        XCTAssertEqual(name_with_previous_customer_input.element.text, "someName")
        XCTAssertEqual(name_with_previous_customer_input.validationState, .valid)
    }

    func testNameValueWrittenToDefaultLocation() {
        var configuration = PaymentSheet.Configuration()
        configuration.defaultBillingDetails.name = "someName"
        let factory = PaymentSheetFormFactory(
            intent: ._testValue(), elementsSession: ._testCardValue(),
            configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
            paymentMethod: .stripe(.card)
        )
        let name = factory.makeName()
        let params = IntentConfirmParams(type: .stripe(.card))

        let updatedParams = name.updateParams(params: params)

        XCTAssertEqual(updatedParams?.paymentMethodParams.billingDetails?.name, "someName")
        XCTAssertNil(
            updatedParams?.paymentMethodParams.additionalAPIParameters["custom_location[name]"]
        )
        XCTAssertEqual(updatedParams?.paymentMethodParams.type, .card)

        // Using the params as previous customer input...
        let name_with_previous_customer_input = PaymentSheetFormFactory(
            intent: ._testValue(), elementsSession: ._testCardValue(),
            configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
            paymentMethod: .stripe(.card),
            previousCustomerInput: updatedParams
        ).makeName()
        // ...should result in a valid element filled out with the previous customer input
        XCTAssertEqual(name_with_previous_customer_input.element.text, "someName")
        XCTAssertEqual(name_with_previous_customer_input.validationState, .valid)
    }

    func testEmailOverrideApiPathBySpec() {
        var configuration = PaymentSheet.Configuration()
        configuration.defaultBillingDetails.email = "email@stripe.com"
        let factory = PaymentSheetFormFactory(
            intent: ._testValue(), elementsSession: ._testCardValue(),
            configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
            paymentMethod: .stripe(.grabPay)
        )
        let email = factory.makeEmail(apiPath: "custom_location[email]")
        let params = IntentConfirmParams(type: .stripe(.grabPay))

        let updatedParams = email.updateParams(params: params)

        XCTAssertEqual(
            updatedParams?.paymentMethodParams.additionalAPIParameters["custom_location[email]"]
                as! String,
            "email@stripe.com"
        )
        XCTAssertNil(updatedParams?.paymentMethodParams.billingDetails?.email)
        XCTAssertEqual(updatedParams?.paymentMethodParams.type, .grabPay)

        // Using the params as previous customer input...
        let email_with_previous_customer_input = PaymentSheetFormFactory(
            intent: ._testValue(), elementsSession: ._testCardValue(),
            configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
            paymentMethod: .stripe(.grabPay),
            previousCustomerInput: updatedParams
        ).makeName(apiPath: "custom_location[email]")
        // ...should result in a valid element filled out with the previous customer input
        XCTAssertEqual(email_with_previous_customer_input.element.text, "email@stripe.com")
        XCTAssertEqual(email_with_previous_customer_input.validationState, .valid)
    }

    func testEmailValueWrittenToDefaultLocation() {
        var configuration = PaymentSheet.Configuration()
        configuration.defaultBillingDetails.email = "email@stripe.com"
        let factory = PaymentSheetFormFactory(
            intent: ._testValue(), elementsSession: ._testCardValue(),
            configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
            paymentMethod: .stripe(.grabPay)
        )
        let email = factory.makeEmail()
        let params = IntentConfirmParams(type: .stripe(.grabPay))

        let updatedParams = email.updateParams(params: params)

        XCTAssertEqual(updatedParams?.paymentMethodParams.billingDetails?.email, "email@stripe.com")
        XCTAssertNil(
            updatedParams?.paymentMethodParams.additionalAPIParameters["custom_location[email]"]
        )
        XCTAssertEqual(updatedParams?.paymentMethodParams.type, .grabPay)

        // Using the params as previous customer input...
        let email_with_previous_customer_input = PaymentSheetFormFactory(
            intent: ._testValue(), elementsSession: ._testCardValue(),
            configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
            paymentMethod: .stripe(.grabPay),
            previousCustomerInput: updatedParams
        ).makeEmail()
        // ...should result in a valid element filled out with the previous customer input
        XCTAssertEqual(email_with_previous_customer_input.element.text, "email@stripe.com")
        XCTAssertEqual(email_with_previous_customer_input.validationState, .valid)
    }

    func testPhoneValueWrittenToDefaultLocation() {
        var configuration = PaymentSheet.Configuration()
        configuration.defaultBillingDetails.phone = "+15555555555"
        let factory = PaymentSheetFormFactory(
            intent: ._testValue(), elementsSession: ._testCardValue(),
            configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
            paymentMethod: .stripe(.grabPay)
        )
        let phoneElement = factory.makePhone()
        let params = IntentConfirmParams(type: .stripe(.grabPay))

        let updatedParams = phoneElement.updateParams(params: params)

        XCTAssertEqual(
            updatedParams?.paymentMethodParams.billingDetails?.phone,
            "+15555555555"
        )

        // Using the params as previous customer input...
        let phone_with_previous_customer_input = PaymentSheetFormFactory(
            intent: ._testValue(), elementsSession: ._testCardValue(),
            configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
            paymentMethod: .stripe(.grabPay),
            previousCustomerInput: updatedParams
        ).makePhone()
        // ...should result in a valid element filled out with the previous customer input
        XCTAssertEqual(phone_with_previous_customer_input.element.selectedCountryCode, "US")
        XCTAssertEqual(phone_with_previous_customer_input.validationState, .valid)
    }

    func testMakeFormElement_BSBNumber() {
        let configuration = PaymentSheet.Configuration()
        let factory = PaymentSheetFormFactory(
            intent: ._testValue(), elementsSession: ._testCardValue(),
            configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
            paymentMethod: .stripe(.AUBECSDebit)
        )
        let bsb = factory.makeBSB(apiPath: nil)
        bsb.element.setText("000-000")

        let params = IntentConfirmParams(type: .stripe(.AUBECSDebit))
        let updatedParams = bsb.updateParams(params: params)

        XCTAssertEqual(updatedParams?.paymentMethodParams.auBECSDebit?.bsbNumber, "000000")
        XCTAssertNil(
            updatedParams?.paymentMethodParams.additionalAPIParameters["au_becs_debit[bsb_number]"]
        )
        XCTAssertEqual(updatedParams?.paymentMethodParams.rawTypeString, "au_becs_debit")
        XCTAssertEqual(updatedParams?.paymentMethodParams.type, .AUBECSDebit)
        // Using the params as previous customer input...
        let bsb_with_previous_input = PaymentSheetFormFactory(
            intent: ._testValue(), elementsSession: ._testCardValue(),
            configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
            paymentMethod: .stripe(.AUBECSDebit),
            previousCustomerInput: updatedParams
        ).makeBSB()
        // ...should result in a valid, filled out element
        XCTAssert(bsb_with_previous_input.validationState == .valid)
        let updatedParams_with_previous_input = bsb_with_previous_input.updateParams(params: .init(type: .stripe(.AUBECSDebit)))
        XCTAssertEqual(updatedParams_with_previous_input?.paymentMethodParams.auBECSDebit?.bsbNumber, "000000")
    }

    func testMakeFormElement_BSBNumber_withAPIPath() {
        let configuration = PaymentSheet.Configuration()
        let factory = PaymentSheetFormFactory(
            intent: ._testValue(), elementsSession: ._testCardValue(),
            configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
            paymentMethod: .stripe(.AUBECSDebit)
        )
        let bsb = factory.makeBSB(apiPath: "custom_path[bsb_number]")
        bsb.element.setText("000-000")

        let params = IntentConfirmParams(type: .stripe(.AUBECSDebit))
        let updatedParams = bsb.updateParams(params: params)

        XCTAssertNil(updatedParams?.paymentMethodParams.auBECSDebit?.bsbNumber)
        XCTAssertEqual(
            updatedParams?.paymentMethodParams.additionalAPIParameters["custom_path[bsb_number]"]
                as! String,
            "000000"
        )
        XCTAssertEqual(updatedParams?.paymentMethodParams.rawTypeString, "au_becs_debit")
        XCTAssertEqual(updatedParams?.paymentMethodParams.type, .AUBECSDebit)
        // Using the params as previous customer input...
        let bsb_with_previous_input = PaymentSheetFormFactory(
            intent: ._testValue(), elementsSession: ._testCardValue(),
            configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
            paymentMethod: .stripe(.AUBECSDebit),
            previousCustomerInput: updatedParams
        ).makeBSB(apiPath: "custom_path[bsb_number]")
        // ...should result in a valid, filled out element
        XCTAssert(bsb_with_previous_input.validationState == .valid)
        let updatedParams_with_previous_input = bsb_with_previous_input.updateParams(params: .init(type: .stripe(.AUBECSDebit)))
        XCTAssertEqual(
            updatedParams_with_previous_input?.paymentMethodParams.additionalAPIParameters["custom_path[bsb_number]"]
                as! String,
            "000000"
        )
    }

    func testMakeFormElement_AUBECSAccountNumber() {
        let configuration = PaymentSheet.Configuration()
        let factory = PaymentSheetFormFactory(
            intent: ._testValue(), elementsSession: ._testCardValue(),
            configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
            paymentMethod: .stripe(.AUBECSDebit)
        )
        let accountNum = factory.makeAUBECSAccountNumber(apiPath: nil)
        accountNum.element.setText("000123456")

        let params = IntentConfirmParams(type: .stripe(.AUBECSDebit))
        let updatedParams = accountNum.updateParams(params: params)

        XCTAssertEqual(updatedParams?.paymentMethodParams.auBECSDebit?.accountNumber, "000123456")
        XCTAssertNil(
            updatedParams?.paymentMethodParams.additionalAPIParameters[
                "au_becs_debit[account_number]"
            ]
        )
        XCTAssertEqual(updatedParams?.paymentMethodParams.rawTypeString, "au_becs_debit")
        XCTAssertEqual(updatedParams?.paymentMethodParams.type, .AUBECSDebit)
    }

    func testMakeFormElement_AUBECSAccountNumber_withAPIPath() {
        let configuration = PaymentSheet.Configuration()
        let factory = PaymentSheetFormFactory(
            intent: ._testValue(), elementsSession: ._testCardValue(),
            configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
            paymentMethod: .stripe(.AUBECSDebit)
        )
        let accountNum = factory.makeAUBECSAccountNumber(apiPath: "custom_path[account_number]")
        accountNum.element.setText("000123456")

        let params = IntentConfirmParams(type: .stripe(.AUBECSDebit))
        let updatedParams = accountNum.updateParams(params: params)

        XCTAssertNil(updatedParams?.paymentMethodParams.auBECSDebit?.accountNumber)
        XCTAssertEqual(
            updatedParams?.paymentMethodParams.additionalAPIParameters[
                "custom_path[account_number]"
            ] as! String,
            "000123456"
        )
        XCTAssertEqual(updatedParams?.paymentMethodParams.rawTypeString, "au_becs_debit")
        XCTAssertEqual(updatedParams?.paymentMethodParams.type, .AUBECSDebit)
    }

    func testMakeFormElement_Country() {
        let configuration = PaymentSheet.Configuration()
        let factory = PaymentSheetFormFactory(
            intent: ._testValue(), elementsSession: ._testCardValue(),
            configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
            paymentMethod: .stripe(.FPX)
        )
        let country = factory.makeCountryOrAddressSection(countries: ["AT", "BE"])
        country.element.country.select(index: 1) // select a different index than the default of 0

        let params = IntentConfirmParams(type: .stripe(.FPX))
        let updatedParams = country.updateParams(params: params)

        XCTAssertEqual(updatedParams?.paymentMethodParams.billingDetails?.address?.country, "BE")
        XCTAssert(updatedParams?.paymentMethodParams.additionalAPIParameters.isEmpty ?? false)
        XCTAssertEqual(updatedParams?.paymentMethodParams.rawTypeString, "fpx")
        XCTAssertEqual(updatedParams?.paymentMethodParams.type, .FPX)

        // Using the params as previous customer input...
        let country_with_previous_input = PaymentSheetFormFactory(
            intent: ._testValue(), elementsSession: ._testCardValue(),
            configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
            paymentMethod: .stripe(.FPX),
            previousCustomerInput: updatedParams
        ).makeCountryOrAddressSection(countries: ["AT", "BE"])
        // ...should result in a valid, filled out element
        XCTAssert(country_with_previous_input.validationState == .valid)
        let updatedParams_with_previous_input = country_with_previous_input.updateParams(params: .init(type: .stripe(.FPX)))
        XCTAssertEqual(updatedParams_with_previous_input?.paymentMethodParams.billingDetails?.address?.country, "BE")
    }

    func testMakeFormElement_Iban() {
        let configuration = PaymentSheet.Configuration()
        let factory = PaymentSheetFormFactory(
            intent: ._testValue(), elementsSession: ._testCardValue(),
            configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
            paymentMethod: .stripe(.SEPADebit)
        )
        let iban = factory.makeIban(apiPath: nil)
        iban.element.setText("GB33BUKB20201555555555")

        let params = IntentConfirmParams(type: .stripe(.SEPADebit))
        let updatedParams = iban.updateParams(params: params)

        XCTAssertEqual(updatedParams?.paymentMethodParams.sepaDebit?.iban, "GB33BUKB20201555555555")
        XCTAssert(updatedParams?.paymentMethodParams.additionalAPIParameters.isEmpty ?? false)
        XCTAssertEqual(updatedParams?.paymentMethodParams.type, .SEPADebit)
    }

    func testMakeFormElement_Iban_withAPIPath() {
        let configuration = PaymentSheet.Configuration()
        let factory = PaymentSheetFormFactory(
            intent: ._testValue(), elementsSession: ._testCardValue(),
            configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
            paymentMethod: .stripe(.SEPADebit)
        )
        let iban = factory.makeIban(apiPath: "SEPADebit[iban]")
        iban.element.setText("GB33BUKB20201555555555")

        let params = IntentConfirmParams(type: .stripe(.SEPADebit))
        let updatedParams = iban.updateParams(params: params)

        XCTAssertNil(updatedParams?.paymentMethodParams.sepaDebit?.iban)
        XCTAssertEqual(
            updatedParams?.paymentMethodParams.additionalAPIParameters["SEPADebit[iban]"]
                as! String,
            "GB33BUKB20201555555555"
        )
        XCTAssertEqual(updatedParams?.paymentMethodParams.type, .SEPADebit)
    }

    func testMakeFormElement_BillingAddress() {
        let addressSpecProvider = AddressSpecProvider()
        addressSpecProvider.addressSpecs = [
            "US": AddressSpec(
                format: "%N%n%O%n%A%n%C, %S %Z",
                require: "ACSZ",
                cityNameType: nil,
                stateNameType: .state,
                zip: "\\d{5}",
                zipNameType: .zip
            ),
        ]
        var configuration = PaymentSheet.Configuration()
        configuration.defaultBillingDetails = PaymentSheet.BillingDetails(
            address: PaymentSheet.Address(
                city: "South San Francisco",
                country: "US",
                line1: "354 Oyster Point Blvd",
                postalCode: "94080",
                state: "CA"
            )
        )
        let factory = PaymentSheetFormFactory(
            intent: ._testValue(), elementsSession: ._testCardValue(),
            configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
            paymentMethod: .stripe(.AUBECSDebit),
            addressSpecProvider: addressSpecProvider
        )
        let accountNum = factory.makeBillingAddressSection(countries: nil)
        accountNum.element.line1?.setText("123 main")
        accountNum.element.line2?.setText("#501")
        accountNum.element.city?.setText("AnywhereTown")
        accountNum.element.state?.setRawData("California")
        accountNum.element.postalCode?.setText("55555")

        let params = IntentConfirmParams(type: .stripe(.AUBECSDebit))
        let updatedParams = accountNum.updateParams(params: params)

        XCTAssertEqual(
            updatedParams?.paymentMethodParams.billingDetails?.address?.line1,
            "123 main"
        )
        XCTAssertEqual(updatedParams?.paymentMethodParams.billingDetails?.address?.line2, "#501")
        XCTAssertEqual(updatedParams?.paymentMethodParams.billingDetails?.address?.country, "US")
        XCTAssertEqual(
            updatedParams?.paymentMethodParams.billingDetails?.address?.city,
            "AnywhereTown"
        )
        XCTAssertEqual(
            updatedParams?.paymentMethodParams.billingDetails?.address?.state,
            "California"
        )
        XCTAssertEqual(
            updatedParams?.paymentMethodParams.billingDetails?.address?.postalCode,
            "55555"
        )
        XCTAssertEqual(updatedParams?.paymentMethodParams.rawTypeString, "au_becs_debit")
        XCTAssertEqual(updatedParams?.paymentMethodParams.type, .AUBECSDebit)
    }

    func testNonCardsAndUSBankAccountsDontHaveSaveForFutureUseCheckbox() {
        let configuration = PaymentSheet.Configuration()
        let intent = Intent._testValue()
        let specProvider = AddressSpecProvider()
        specProvider.addressSpecs = [
            "US": AddressSpec(
                format: "ACSZP",
                require: "AZ",
                cityNameType: .post_town,
                stateNameType: .state,
                zip: "",
                zipNameType: .pin
            ),
        ]
        // No payment method should have a checkbox except for cards and US Bank Accounts
        for type in PaymentSheet.supportedPaymentMethods.filter({
            $0 != .card && $0 != .USBankAccount
        }) {
            let factory = PaymentSheetFormFactory(
                intent: intent,
                elementsSession: ._testCardValue(),
                configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
                paymentMethod: .stripe(type),
                addressSpecProvider: specProvider
            )

            var form = factory.make()
            if let wrapper = form as? PaymentMethodElementWrapper<FormElement> {
                form = wrapper.element
            } else if
                let wrapper = form as? ContainerElement,
                let _form = wrapper.elements.first as? FormElement
            {
                form = _form
            }

            guard let form = form as? FormElement else {
                XCTFail()
                return
            }
            if form.getAllUnwrappedSubElements()
                .compactMap({ $0 as? CheckboxElement })
                .contains(where: { $0.label.hasPrefix("Save") }) { // Hacky way to differentiate the save checkbox from other checkboxes
                XCTFail("\(type) contains a checkbox")
            }
        }
    }

    func testNonCardsAndUSBankAccountsDontHaveSetAsDefaultPaymentMethodCheckbox() {
        let configuration = PaymentSheet.Configuration()
        let intent = Intent._testValue()
        let specProvider = AddressSpecProvider()
        specProvider.addressSpecs = [
            "US": AddressSpec(
                format: "ACSZP",
                require: "AZ",
                cityNameType: .post_town,
                stateNameType: .state,
                zip: "",
                zipNameType: .pin
            ),
        ]
        // No payment method should have a checkbox except for cards and US Bank Accounts
        for type in PaymentSheet.supportedPaymentMethods.filter({
            $0 != .card && $0 != .USBankAccount
        }) {
            let factory = PaymentSheetFormFactory(
                intent: intent,
                elementsSession: ._testCardValue(),
                configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
                paymentMethod: .stripe(type),
                addressSpecProvider: specProvider
            )

            var form = factory.make()
            if let wrapper = form as? PaymentMethodElementWrapper<FormElement> {
                form = wrapper.element
            } else if
                let wrapper = form as? ContainerElement,
                let _form = wrapper.elements.first as? FormElement
            {
                form = _form
            }

            guard let form = form as? FormElement else {
                XCTFail()
                return
            }
            if form.getAllUnwrappedSubElements()
                .compactMap({ $0 as? CheckboxElement })
                .contains(where: { $0.label.hasPrefix("Set as default") }) { // Hacky way to differentiate the save checkbox from other checkboxes
                XCTFail("\(type) contains a checkbox")
            }
        }
    }

    func testEPSDoesntHideCardCheckbox() {
        var configuration = PaymentSheet.Configuration()
        configuration.customer = .init(id: "id", ephemeralKeySecret: "sec")
        let factory = PaymentSheetFormFactory(
            intent: ._testPaymentIntent(paymentMethodTypes: [.card, .EPS]),
            elementsSession: ._testValue(paymentMethodTypes: ["card", "eps"]),
            configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
            paymentMethod: .stripe(.card)
        )

        XCTAssert(factory.shouldDisplaySaveCheckbox)
    }

    func testHidesCheckbox_PI_offSession() {
        var configuration = PaymentSheet.Configuration()
        configuration.customer = .init(id: "id", ephemeralKeySecret: "sec")
        let factory = PaymentSheetFormFactory(
            intent: ._testPaymentIntent(paymentMethodTypes: [.card], setupFutureUsage: .offSession),
            elementsSession: ._testValue(paymentMethodTypes: ["card"]),
            configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
            paymentMethod: .stripe(.card)
        )

        XCTAssert(factory.isSettingUp)
        XCTAssertFalse(factory.shouldDisplaySaveCheckbox)
    }

    func testHidesCheckbox_PI_PMO_SFU_offSession() {
        var configuration = PaymentSheet.Configuration()
        configuration.customer = .init(id: "id", ephemeralKeySecret: "sec")
        let factory = PaymentSheetFormFactory(
            intent: ._testPaymentIntent(paymentMethodTypes: [.card], paymentMethodOptionsSetupFutureUsage: [.card: "off_session"]),
            elementsSession: ._testValue(paymentMethodTypes: ["card"]),
            configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
            paymentMethod: .stripe(.card)
        )

        XCTAssert(factory.isSettingUp)
        XCTAssertFalse(factory.shouldDisplaySaveCheckbox)
    }

    func testHidesCheckbox_Deferred_PI_PMO_SFU_offSession() {
        var configuration = PaymentSheet.Configuration()
        configuration.customer = .init(id: "id", ephemeralKeySecret: "sec")
        let factory = PaymentSheetFormFactory(
            intent: ._testDeferredIntent(paymentMethodTypes: [.card], paymentMethodOptionsSetupFutureUsage: [.card: .offSession]),
            elementsSession: ._testValue(paymentMethodTypes: ["card"]),
            configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
            paymentMethod: .stripe(.card)
        )

        XCTAssert(factory.isSettingUp)
        XCTAssertFalse(factory.shouldDisplaySaveCheckbox)
    }

    func testHidesCheckbox_PI_onSession() {
        var configuration = PaymentSheet.Configuration()
        configuration.customer = .init(id: "id", ephemeralKeySecret: "sec")
        let factory = PaymentSheetFormFactory(
            intent: ._testPaymentIntent(paymentMethodTypes: [.card], setupFutureUsage: .onSession),
            elementsSession: ._testValue(paymentMethodTypes: ["card"]),
            configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
            paymentMethod: .stripe(.card)
        )

        XCTAssert(factory.isSettingUp)
        XCTAssertFalse(factory.shouldDisplaySaveCheckbox)
    }

    func testHidesCheckbox_PI_PMO_SFU_onSession() {
        var configuration = PaymentSheet.Configuration()
        configuration.customer = .init(id: "id", ephemeralKeySecret: "sec")
        let factory = PaymentSheetFormFactory(
            intent: ._testPaymentIntent(paymentMethodTypes: [.card], paymentMethodOptionsSetupFutureUsage: [.card: "on_session"]),
            elementsSession: ._testValue(paymentMethodTypes: ["card"]),
            configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
            paymentMethod: .stripe(.card)
        )

        XCTAssert(factory.isSettingUp)
        XCTAssertFalse(factory.shouldDisplaySaveCheckbox)
    }

    func testHidesCheckbox_Deferred_PI_PMO_SFU_onSession() {
        var configuration = PaymentSheet.Configuration()
        configuration.customer = .init(id: "id", ephemeralKeySecret: "sec")
        let factory = PaymentSheetFormFactory(
            intent: ._testDeferredIntent(paymentMethodTypes: [.card], paymentMethodOptionsSetupFutureUsage: [.card: .onSession]),
            elementsSession: ._testValue(paymentMethodTypes: ["card"]),
            configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
            paymentMethod: .stripe(.card)
        )

        XCTAssert(factory.isSettingUp)
        XCTAssertFalse(factory.shouldDisplaySaveCheckbox)
    }

    func testShowsCheckbox_PI_notSettingUp_card() {
        var configuration = PaymentSheet.Configuration()
        configuration.customer = .init(id: "id", ephemeralKeySecret: "sec")
        let factory = PaymentSheetFormFactory(
            intent: ._testPaymentIntent(paymentMethodTypes: [.card]),
            elementsSession: ._testValue(paymentMethodTypes: ["card"]),
            configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
            paymentMethod: .stripe(.card)
        )
        XCTAssertFalse(factory.isSettingUp)
        XCTAssert(factory.shouldDisplaySaveCheckbox)
    }

    func testShowsCheckbox_PI_topLevel_offSession_PMO_SFU_notSettingUp_card() {
        var configuration = PaymentSheet.Configuration()
        configuration.customer = .init(id: "id", ephemeralKeySecret: "sec")
        let factory = PaymentSheetFormFactory(
            intent: ._testPaymentIntent(paymentMethodTypes: [.card], setupFutureUsage: .offSession, paymentMethodOptionsSetupFutureUsage: [.card: "none"]),
            elementsSession: ._testValue(paymentMethodTypes: ["card"]),
            configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
            paymentMethod: .stripe(.card)
        )
        XCTAssertFalse(factory.isSettingUp)
        XCTAssert(factory.shouldDisplaySaveCheckbox)
    }

    func testShowsCheckbox_Deferred_PI_topLevel_offSession_PMO_SFU_notSettingUp_card() {
        var configuration = PaymentSheet.Configuration()
        configuration.customer = .init(id: "id", ephemeralKeySecret: "sec")
        let factory = PaymentSheetFormFactory(
            intent: ._testDeferredIntent(paymentMethodTypes: [.card], setupFutureUsage: .offSession, paymentMethodOptionsSetupFutureUsage: [.card: .none]),
            elementsSession: ._testValue(paymentMethodTypes: ["card"]),
            configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
            paymentMethod: .stripe(.card)
        )
        XCTAssertFalse(factory.isSettingUp)
        XCTAssert(factory.shouldDisplaySaveCheckbox)
    }

    func testHidesCheckbox_PI_notSettingUp_card() {
        let configuration = PaymentSheet.Configuration()
        let factory = PaymentSheetFormFactory(
            intent: ._testPaymentIntent(paymentMethodTypes: [.card]),
            elementsSession: ._testValue(paymentMethodTypes: ["card"]),
            configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
            paymentMethod: .stripe(.card)
        )

        XCTAssertFalse(factory.isSettingUp)
        XCTAssertFalse(factory.shouldDisplaySaveCheckbox)
    }

    func testHidesCheckbox_PI_topLevel_offSession_PMO_SFU_notSettingUp_card() {
        var configuration = PaymentSheet.Configuration()
        let factory = PaymentSheetFormFactory(
            intent: ._testPaymentIntent(paymentMethodTypes: [.card], setupFutureUsage: .offSession, paymentMethodOptionsSetupFutureUsage: [.card: "none"]),
            elementsSession: ._testValue(paymentMethodTypes: ["card"]),
            configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
            paymentMethod: .stripe(.card)
        )

        XCTAssertFalse(factory.isSettingUp)
        XCTAssertFalse(factory.shouldDisplaySaveCheckbox)
    }

    func testHidesCheckbox_Deferred_PI_topLevel_offSession_PMO_SFU_notSettingUp_card() {
        var configuration = PaymentSheet.Configuration()
        let factory = PaymentSheetFormFactory(
            intent: ._testDeferredIntent(paymentMethodTypes: [.card], setupFutureUsage: .offSession, paymentMethodOptionsSetupFutureUsage: [.card: .none]),
            elementsSession: ._testValue(paymentMethodTypes: ["card"]),
            configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
            paymentMethod: .stripe(.card)
        )

        XCTAssertFalse(factory.isSettingUp)
        XCTAssertFalse(factory.shouldDisplaySaveCheckbox)
    }

    func testShowsCheckbox_PI_notSettingUp_usBankAccount() {
        var configuration = PaymentSheet.Configuration()
        configuration.customer = .init(id: "id", ephemeralKeySecret: "sec")
        let factory = PaymentSheetFormFactory(
            intent: ._testPaymentIntent(paymentMethodTypes: [.card, .USBankAccount]),
            elementsSession: ._testValue(paymentMethodTypes: ["card", "us_bank_account"]),
            configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
            paymentMethod: .stripe(.USBankAccount)
        )

        XCTAssertFalse(factory.isSettingUp)
        XCTAssert(factory.shouldDisplaySaveCheckbox)
    }

    func testShowsCheckbox_PI_topLevel_offSession_PMO_SFU_notSettingUp_usBankAccount() {
        var configuration = PaymentSheet.Configuration()
        configuration.customer = .init(id: "id", ephemeralKeySecret: "sec")
        let factory = PaymentSheetFormFactory(
            intent: ._testPaymentIntent(paymentMethodTypes: [.card, .USBankAccount], setupFutureUsage: .offSession, paymentMethodOptionsSetupFutureUsage: [.USBankAccount: "none"]),
            elementsSession: ._testValue(paymentMethodTypes: ["card", "us_bank_account"]),
            configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
            paymentMethod: .stripe(.USBankAccount)
        )

        XCTAssertFalse(factory.isSettingUp)
        XCTAssert(factory.shouldDisplaySaveCheckbox)
    }

    func testHidesCheckbox_PI_notSettingUp_usBankAccount() {
        let configuration = PaymentSheet.Configuration()
        let factory = PaymentSheetFormFactory(
            intent: ._testPaymentIntent(paymentMethodTypes: [.card, .USBankAccount]),
            elementsSession: ._testValue(paymentMethodTypes: ["card", "us_bank_account"]),
            configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
            paymentMethod: .stripe(.USBankAccount)
        )

        XCTAssertFalse(factory.isSettingUp)
        XCTAssertFalse(factory.shouldDisplaySaveCheckbox)
    }

    func testHidesCheckbox_PI_topLevel_offSession_PMO_SFU_notSettingUp_usBankAccount() {
        var configuration = PaymentSheet.Configuration()
        let factory = PaymentSheetFormFactory(
            intent: ._testPaymentIntent(paymentMethodTypes: [.card, .USBankAccount], setupFutureUsage: .offSession, paymentMethodOptionsSetupFutureUsage: [.USBankAccount: "none"]),
            elementsSession: ._testValue(paymentMethodTypes: ["card", "us_bank_account"]),
            configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
            paymentMethod: .stripe(.USBankAccount)
        )

        XCTAssertFalse(factory.isSettingUp)
        XCTAssertFalse(factory.shouldDisplaySaveCheckbox)
    }

    func testHidesCheckbox_SI() {
        var configuration = PaymentSheet.Configuration()
        configuration.customer = .init(id: "id", ephemeralKeySecret: "sec")
        let factory = PaymentSheetFormFactory(
            intent: ._testSetupIntent(paymentMethodTypes: [.card]),
            elementsSession: ._testValue(paymentMethodTypes: ["card"]),
            configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
            paymentMethod: .stripe(.card)
        )

        XCTAssert(factory.isSettingUp)
        XCTAssertFalse(factory.shouldDisplaySaveCheckbox)
    }

    func testShowsCheckbox_PI_save_enabled() {
        var configuration = PaymentSheet.Configuration()
        configuration.customer = .init(id: "id", ephemeralKeySecret: "sec")
        let factory = PaymentSheetFormFactory(
            intent: ._testPaymentIntent(paymentMethodTypes: [.card]),
            elementsSession: ._testValue(paymentMethodTypes: ["card"], customerSessionData: [
                "mobile_payment_element": [
                    "enabled": true,
                    "features": ["payment_method_save": "enabled",
                                 "payment_method_remove": "enabled",
                                ],
                ],
                "customer_sheet": [
                    "enabled": false,
                ],
            ]),
            configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
            paymentMethod: .stripe(.card)
        )

        XCTAssertFalse(factory.isSettingUp)
        XCTAssertTrue(factory.shouldDisplaySaveCheckbox)
    }

    func testShowsCheckbox_PISFU_save_enabled() {
        var configuration = PaymentSheet.Configuration()
        configuration.customer = .init(id: "id", ephemeralKeySecret: "sec")
        let factory = PaymentSheetFormFactory(
            intent: ._testPaymentIntent(paymentMethodTypes: [.card],
                                        setupFutureUsage: .offSession),
            elementsSession: ._testValue(paymentMethodTypes: ["card"],
                                         customerSessionData: [
                                            "mobile_payment_element": [
                                                "enabled": true,
                                                "features": ["payment_method_save": "enabled",
                                                             "payment_method_remove": "enabled",
                                                            ],
                                            ],
                                            "customer_sheet": [
                                                "enabled": false,
                                            ],
                                         ]),
            configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
            paymentMethod: .stripe(.card)
        )

        XCTAssert(factory.isSettingUp)
        XCTAssertTrue(factory.shouldDisplaySaveCheckbox)
    }

    func testShowsCheckbox_PI_PMO_SFU_save_enabled() {
        var configuration = PaymentSheet.Configuration()
        configuration.customer = .init(id: "id", ephemeralKeySecret: "sec")
        let factory = PaymentSheetFormFactory(
            intent: ._testPaymentIntent(paymentMethodTypes: [.card],
                                        paymentMethodOptionsSetupFutureUsage: [.card: "off_session"]),
            elementsSession: ._testValue(paymentMethodTypes: ["card"],
                                         customerSessionData: [
                                            "mobile_payment_element": [
                                                "enabled": true,
                                                "features": ["payment_method_save": "enabled",
                                                             "payment_method_remove": "enabled",
                                                            ],
                                            ],
                                            "customer_sheet": [
                                                "enabled": false,
                                            ],
                                         ]),
            configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
            paymentMethod: .stripe(.card)
        )

        XCTAssert(factory.isSettingUp)
        XCTAssertTrue(factory.shouldDisplaySaveCheckbox)
    }

    func testShowsCheckbox_PISFU_save_disabled() {
        var configuration = PaymentSheet.Configuration()
        configuration.customer = .init(id: "id", ephemeralKeySecret: "sec")
        let factory = PaymentSheetFormFactory(
            intent: ._testPaymentIntent(paymentMethodTypes: [.card],
                                        setupFutureUsage: .offSession),
            elementsSession: ._testValue(paymentMethodTypes: ["card"],
                                         customerSessionData: [
                                            "mobile_payment_element": [
                                                "enabled": true,
                                                "features": ["payment_method_save": "disabled",
                                                             "payment_method_remove": "enabled",
                                                            ],
                                            ],
                                            "customer_sheet": [
                                                "enabled": false,
                                            ],
                                        ]),
            configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
            paymentMethod: .stripe(.card)
        )

        XCTAssert(factory.isSettingUp)
        XCTAssertFalse(factory.shouldDisplaySaveCheckbox)
    }

    func testShowsCheckbox_PI_PMO_SFU_save_disabled() {
        var configuration = PaymentSheet.Configuration()
        configuration.customer = .init(id: "id", ephemeralKeySecret: "sec")
        let factory = PaymentSheetFormFactory(
            intent: ._testPaymentIntent(paymentMethodTypes: [.card],
                                        paymentMethodOptionsSetupFutureUsage: [.card: "off_session"]),
            elementsSession: ._testValue(paymentMethodTypes: ["card"],
                                         customerSessionData: [
                                            "mobile_payment_element": [
                                                "enabled": true,
                                                "features": ["payment_method_save": "disabled",
                                                             "payment_method_remove": "enabled",
                                                            ],
                                            ],
                                            "customer_sheet": [
                                                "enabled": false,
                                            ],
                                        ]),
            configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
            paymentMethod: .stripe(.card)
        )

        XCTAssert(factory.isSettingUp)
        XCTAssertFalse(factory.shouldDisplaySaveCheckbox)
    }

    func testShowsCheckbox_SI_save_disabled() {
        var configuration = PaymentSheet.Configuration()
        configuration.customer = .init(id: "id", ephemeralKeySecret: "sec")
        let factory = PaymentSheetFormFactory(
            intent: ._testSetupIntent(paymentMethodTypes: [.card]),
            elementsSession: ._testValue(paymentMethodTypes: ["card"],
                                         customerSessionData: [
                                            "mobile_payment_element": [
                                                "enabled": true,
                                                "features": ["payment_method_save": "disabled",
                                                             "payment_method_remove": "enabled",
                                                            ],
                                            ],
                                            "customer_sheet": [
                                                "enabled": false,
                                            ],
                                         ]),
            configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
            paymentMethod: .stripe(.card)
        )

        XCTAssertTrue(factory.isSettingUp)
        XCTAssertFalse(factory.shouldDisplaySaveCheckbox)
    }

    func testShowsCheckbox_SI_save_enabled() {
        var configuration = PaymentSheet.Configuration()
        configuration.customer = .init(id: "id", ephemeralKeySecret: "sec")
        let factory = PaymentSheetFormFactory(
            intent: ._testSetupIntent(paymentMethodTypes: [.card]),
            elementsSession: ._testValue(paymentMethodTypes: ["card"],
                                         customerSessionData: [
                                            "mobile_payment_element": [
                                                "enabled": true,
                                                "features": ["payment_method_save": "enabled",
                                                             "payment_method_remove": "enabled",
                                                            ],
                                            ],
                                            "customer_sheet": [
                                                "enabled": false,
                                            ],
                                         ]),
            configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
            paymentMethod: .stripe(.card)
        )

        XCTAssertTrue(factory.isSettingUp)
        XCTAssertTrue(factory.shouldDisplaySaveCheckbox)
    }

    func testShowsCheckbox_CheckoutSessionOfferSaveEnabled() {
        let context = makeCheckoutSessionContext(offerSave: true)
        let factory = PaymentSheetFormFactory(
            intent: context.intent,
            elementsSession: ._testValue(paymentMethodTypes: ["card"]),
            configuration: context.configuration,
            paymentMethod: .stripe(.card)
        )

        XCTAssertFalse(factory.isSettingUp)
        XCTAssertTrue(factory.shouldDisplaySaveCheckbox)

        let params = factory.makeSaveCheckbox().updateParams(params: IntentConfirmParams(type: .stripe(.card)))
        XCTAssertEqual(params?.saveForFutureUseCheckboxState, .deselected)
    }

    func testCheckoutSessionOfferSaveDoesNotOverrideOptOutDefaultSelection() {
        var configuration = PaymentSheet.Configuration()
        configuration.savePaymentMethodOptInBehavior = .requiresOptOut
        let context = makeCheckoutSessionContext(
            offerSave: true,
            configuration: configuration
        )
        let factory = PaymentSheetFormFactory(
            intent: context.intent,
            elementsSession: ._testValue(paymentMethodTypes: ["card"]),
            configuration: context.configuration,
            paymentMethod: .stripe(.card)
        )

        XCTAssertTrue(factory.shouldDisplaySaveCheckbox)

        let params = factory.makeSaveCheckbox().updateParams(params: IntentConfirmParams(type: .stripe(.card)))
        XCTAssertEqual(params?.saveForFutureUseCheckboxState, .selected)
    }

    func testHidesCheckbox_CheckoutSessionOfferSaveDisabled() {
        let context = makeCheckoutSessionContext(offerSave: false)
        let factory = PaymentSheetFormFactory(
            intent: context.intent,
            elementsSession: ._testValue(paymentMethodTypes: ["card"]),
            configuration: context.configuration,
            paymentMethod: .stripe(.card)
        )

        XCTAssertFalse(factory.shouldDisplaySaveCheckbox)
    }

    func testHidesCheckbox_CheckoutSessionOfferSaveEnabledWithoutCustomer() {
        let context = makeCheckoutSessionContext(
            offerSave: true,
            hasCustomer: false
        )
        let factory = PaymentSheetFormFactory(
            intent: context.intent,
            elementsSession: ._testValue(paymentMethodTypes: ["card"]),
            configuration: context.configuration,
            paymentMethod: .stripe(.card)
        )

        XCTAssertFalse(factory.shouldDisplaySaveCheckbox)
    }

    func testCheckoutSessionOfferSaveDefaultDoesNotOverridePreviousCustomerInput() {
        let previousCustomerInput = IntentConfirmParams(type: .stripe(.card))
        previousCustomerInput.saveForFutureUseCheckboxState = .selected
        let context = makeCheckoutSessionContext(offerSave: true)

        let factory = PaymentSheetFormFactory(
            intent: context.intent,
            elementsSession: ._testValue(paymentMethodTypes: ["card"]),
            configuration: context.configuration,
            paymentMethod: .stripe(.card),
            previousCustomerInput: previousCustomerInput
        )

        let params = factory.makeSaveCheckbox().updateParams(params: IntentConfirmParams(type: .stripe(.card)))
        XCTAssertEqual(params?.saveForFutureUseCheckboxState, .selected)
    }

    func testBillingAddressSection() {
        let defaultAddress = PaymentSheet.Address(
            city: "San Francisco",
            country: "US",
            line1: "510 Townsend St.",
            line2: "Line 2",
            postalCode: "94102",
            state: "CA"
        )
        var configuration = PaymentSheet.Configuration()
        configuration.customer = .init(id: "id", ephemeralKeySecret: "sec")
        configuration.defaultBillingDetails.address = defaultAddress
        // An address section with defaults...
        let specProvider = AddressSpecProvider()
        specProvider.addressSpecs = [
            "US": AddressSpec(
                format: "NOACSZ",
                require: "ACSZ",
                cityNameType: .city,
                stateNameType: .state,
                zip: "",
                zipNameType: .zip
            ),
        ]
        let factory = PaymentSheetFormFactory(
            intent: ._testPaymentIntent(paymentMethodTypes: [.card]),
            elementsSession: ._testCardValue(),
            configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
            paymentMethod: .stripe(.card),
            addressSpecProvider: specProvider
        )
        let addressSection = factory.makeBillingAddressSection(countries: nil)

        // ...should update params
        let intentConfirmParams = addressSection.updateParams(
            params: IntentConfirmParams(type: .stripe(.card))
        )
        guard let billingDetails = intentConfirmParams?.paymentMethodParams.billingDetails?.address
        else {
            XCTFail()
            return
        }

        XCTAssertEqual(billingDetails.line1, defaultAddress.line1)
        XCTAssertEqual(billingDetails.line2, defaultAddress.line2)
        XCTAssertEqual(billingDetails.city, defaultAddress.city)
        XCTAssertEqual(billingDetails.postalCode, defaultAddress.postalCode)
        XCTAssertEqual(billingDetails.state, defaultAddress.state)
        XCTAssertEqual(billingDetails.country, defaultAddress.country)
    }

    func testPreferDefaultBillingDetailsOverShippingDetails() {
        var configuration = PaymentSheet.Configuration()
        configuration.customer = .init(id: "id", ephemeralKeySecret: "sec")
        configuration.defaultBillingDetails.address = .init(line1: "Billing line 1")
        configuration.shippingDetails = {
            return .init(address: .init(country: "US", line1: "Shipping line 1"), name: "Name")
        }
        // An address section with both default billing and default shipping...
        let specProvider = AddressSpecProvider()
        specProvider.addressSpecs = [
            "US": AddressSpec(
                format: "NOACSZ",
                require: "ACSZ",
                cityNameType: .city,
                stateNameType: .state,
                zip: "",
                zipNameType: .zip
            ),
        ]
        let factory = PaymentSheetFormFactory(
            intent: ._testPaymentIntent(paymentMethodTypes: [.card]),
            elementsSession: ._testCardValue(),
            configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
            paymentMethod: .stripe(.card),
            addressSpecProvider: specProvider
        )
        let addressSection = factory.makeBillingAddressSection(countries: nil)
        // ...sets the defaults to use billing and not shipping
        XCTAssertEqual(addressSection.element.line1?.text, "Billing line 1")
        // ...and doesn't show the shipping checkbox
        XCTAssertTrue(addressSection.element.sameAsCheckbox.view.isHidden)
    }

    func testApplyDefaults() {
        let defaultAddress = PaymentSheet.Address(
            city: "San Francisco",
            country: "CA",
            line1: "510 Townsend St.",
            line2: "Line 2",
            postalCode: "94102",
            state: "CA"
        )
        var configuration = PaymentSheet.Configuration()
        configuration.defaultBillingDetails.name = "Jane Doe"
        configuration.defaultBillingDetails.email = "foo@bar.com"
        configuration.defaultBillingDetails.phone = "+15555555555"
        configuration.defaultBillingDetails.address = defaultAddress
        configuration.billingDetailsCollectionConfiguration.attachDefaultsToPaymentMethod = true

        let params = IntentConfirmParams(type: .stripe(.card))
        params.setDefaultBillingDetailsIfNecessary(for: configuration)

        XCTAssertEqual(params.paymentMethodParams.nonnil_billingDetails.name, "Jane Doe")
        XCTAssertEqual(params.paymentMethodParams.nonnil_billingDetails.email, "foo@bar.com")
        XCTAssertEqual(params.paymentMethodParams.nonnil_billingDetails.phone, "+15555555555")
        XCTAssertEqual(params.paymentMethodParams.nonnil_billingDetails.address?.line1, "510 Townsend St.")
        XCTAssertEqual(params.paymentMethodParams.nonnil_billingDetails.address?.line2, "Line 2")
        XCTAssertEqual(params.paymentMethodParams.nonnil_billingDetails.address?.city, "San Francisco")
        XCTAssertEqual(params.paymentMethodParams.nonnil_billingDetails.address?.state, "CA")
        XCTAssertEqual(params.paymentMethodParams.nonnil_billingDetails.address?.country, "CA")
        XCTAssertEqual(params.paymentMethodParams.nonnil_billingDetails.address?.postalCode, "94102")

        configuration.billingDetailsCollectionConfiguration.attachDefaultsToPaymentMethod = false
        let params2 = IntentConfirmParams(type: .stripe(.card))
        params2.setDefaultBillingDetailsIfNecessary(for: configuration)
        XCTAssertNil(params2.paymentMethodParams.nonnil_billingDetails.name)
        XCTAssertNil(params2.paymentMethodParams.nonnil_billingDetails.email)
        XCTAssertNil(params2.paymentMethodParams.nonnil_billingDetails.phone)
        XCTAssertNil(params2.paymentMethodParams.nonnil_billingDetails.address?.line1)
        XCTAssertNil(params2.paymentMethodParams.nonnil_billingDetails.address?.line2)
        XCTAssertNil(params2.paymentMethodParams.nonnil_billingDetails.address?.city)
        XCTAssertNil(params2.paymentMethodParams.nonnil_billingDetails.address?.state)
        XCTAssertNil(params2.paymentMethodParams.nonnil_billingDetails.address?.country)
        XCTAssertNil(params2.paymentMethodParams.nonnil_billingDetails.address?.postalCode)
    }

    func testSimplePaymentMethodForms() {
        // Given a merchant-configured name field
        var configuration = PaymentSheet.Configuration()
        configuration.billingDetailsCollectionConfiguration.name = .always
        let paymentMethodTypes: [STPPaymentMethodType] = [
            .payPal, .revolutPay, .amazonPay, .alma, .sunbit, .billie, .satispay,
            .crypto, .mobilePay, .zip, .cashApp, .grabPay, .alipay, .paynow, .twint,
            .payPay, .payByBank,
        ]

        for paymentMethodType in paymentMethodTypes {
            // When building a simple payment method form
            let form = PaymentSheetFormFactory(
                intent: ._testPaymentIntent(paymentMethodTypes: [paymentMethodType]),
                elementsSession: ._testValue(paymentMethodTypes: [paymentMethodType.identifier]),
                configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
                paymentMethod: .stripe(paymentMethodType)
            ).make()

            // Then the configured field is present
            XCTAssertEqual(
                form.getAllUnwrappedSubElements().compactMap { $0 as? TextFieldElement }.count,
                1,
                "Expected an explicit form for \(paymentMethodType)"
            )
        }
    }

    func testEmailRequiredPaymentMethodForms() {
        // Given automatic billing detail collection
        for paymentMethodType in [STPPaymentMethodType.promptPay, .multibanco, .kakaoPay] {
            // When building a payment method that requires email
            let form = PaymentSheetFormFactory(
                intent: ._testPaymentIntent(paymentMethodTypes: [paymentMethodType]),
                elementsSession: ._testValue(paymentMethodTypes: [paymentMethodType.identifier]),
                configuration: .paymentElement(PaymentSheet.Configuration(), customerProvider: CustomerProvider(customer: nil)),
                paymentMethod: .stripe(paymentMethodType)
            ).make()

            // Then its email field writes to the expected API path
            let emailElement = form.getAllUnwrappedSubElements()
                .compactMap { $0 as? TextFieldElement }
                .first
            emailElement?.setText("foo@bar.com")
            XCTAssertEqual(
                form.getAllUnwrappedSubElements().compactMap { $0 as? TextFieldElement }.count,
                1,
                "Expected an explicit email form for \(paymentMethodType)"
            )
            let params = form.updateParams(params: .init(type: .stripe(paymentMethodType)))
            XCTAssertEqual(
                params?.paymentMethodParams.additionalAPIParameters["billing_details[email]"] as? String,
                "foo@bar.com"
            )
            XCTAssertNil(params?.paymentMethodParams.billingDetails?.email)
        }
    }

    func testPixForms() throws {
        // Given a cross-border Pix form
        let internationalForm = PaymentSheetFormFactory(
            intent: ._testPaymentIntent(paymentMethodTypes: [.pix]),
            elementsSession: ._testValue(orderedPaymentMethodTypes: [.pix], countryCode: "BR", merchantCountryCode: "US"),
            configuration: .paymentElement(PaymentSheet.Configuration(), customerProvider: CustomerProvider(customer: nil)),
            paymentMethod: .stripe(.pix)
        ).make()

        // When the required buyer details are entered
        try XCTUnwrap(internationalForm.getTextFieldElement("Full name") as TextFieldElement?).setText("Jane Doe")
        try XCTUnwrap(internationalForm.getTextFieldElement("Email") as TextFieldElement?).setText("jane@example.com")
        try XCTUnwrap(internationalForm.getTextFieldElement("CPF/CPNJ") as TextFieldElement?).setText("52998224725")
        sendEventToSubviews(.viewDidAppear, from: internationalForm.view)
        let params = try XCTUnwrap(
            internationalForm.updateParams(params: .init(type: .stripe(.pix)))
        )

        // Then Pix sends standard billing details and the billing tax ID
        XCTAssertEqual(params.paymentMethodParams.billingDetails?.name, "Jane Doe")
        XCTAssertEqual(params.paymentMethodParams.billingDetails?.email, "jane@example.com")
        XCTAssertEqual(
            params.paymentMethodParams.additionalAPIParameters["billing_details[tax_id]"] as? String,
            "52998224725"
        )
        XCTAssertTrue(params.didDisplayMandate)

        // Given a domestic Pix form
        let domesticForm = PaymentSheetFormFactory(
            intent: ._testPaymentIntent(paymentMethodTypes: [.pix]),
            elementsSession: ._testValue(orderedPaymentMethodTypes: [.pix], countryCode: "BR", merchantCountryCode: "BR"),
            configuration: .paymentElement(PaymentSheet.Configuration(), customerProvider: CustomerProvider(customer: nil)),
            paymentMethod: .stripe(.pix)
        ).make()

        // Then it does not require the cross-border buyer fields or disclosure
        XCTAssertNil(domesticForm.getTextFieldElement("Full name"))
        XCTAssertNil(domesticForm.getTextFieldElement("Email"))
        XCTAssertNil(domesticForm.getTextFieldElement("CPF/CPNJ"))
        XCTAssertFalse(domesticForm.updateParams(params: .init(type: .stripe(.pix)))?.didDisplayMandate ?? true)
    }

    func testPixMerchantCountryPrecedence() {
        func form(buyer: String, merchant: String?) -> PaymentMethodElement {
            return PaymentSheetFormFactory(
                intent: ._testPaymentIntent(paymentMethodTypes: [.pix]),
                elementsSession: ._testValue(orderedPaymentMethodTypes: [.pix], countryCode: buyer, merchantCountryCode: merchant),
                configuration: .paymentElement(PaymentSheet.Configuration(), customerProvider: CustomerProvider(customer: nil)),
                paymentMethod: .stripe(.pix)
            ).make()
        }

        XCTAssertNil(form(buyer: "US", merchant: "BR").getTextFieldElement("CPF/CPNJ"))
        XCTAssertNil(form(buyer: "BR", merchant: nil).getTextFieldElement("CPF/CPNJ"))
        XCTAssertNotNil(form(buyer: "US", merchant: nil).getTextFieldElement("CPF/CPNJ"))
    }

    func testPixSavedForLaterWithBrazilianMerchant() {
        func makeForm(intent: Intent, buyer: String) -> PaymentMethodElement {
            PaymentSheetFormFactory(
                intent: intent,
                elementsSession: ._testValue(orderedPaymentMethodTypes: [.pix], countryCode: buyer, merchantCountryCode: "BR"),
                configuration: .paymentElement(PaymentSheet.Configuration(), customerProvider: CustomerProvider(customer: nil)),
                paymentMethod: .stripe(.pix)
            ).make()
        }

        let savingIntents: [Intent] = [
            ._testPaymentIntent(paymentMethodTypes: [.pix], setupFutureUsage: .offSession),
            ._testSetupIntent(paymentMethodTypes: [.pix]),
        ]
        for intent in savingIntents {
            // A buyer abroad enters their tax ID, without the international purchase disclosure
            let abroad = makeForm(intent: intent, buyer: "US")
            XCTAssertNotNil(abroad.getTextFieldElement("CPF/CPNJ"))
            XCTAssertNil(abroad.getMandateElement())
            // A buyer in Brazil sees the domestic form
            XCTAssertNil(makeForm(intent: intent, buyer: "BR").getTextFieldElement("CPF/CPNJ"))
        }
    }

    func testNaverPayFundingSelector() {
        // Given
        let form = PaymentSheetFormFactory(
            intent: ._testPaymentIntent(paymentMethodTypes: [.naverPay]),
            elementsSession: ._testValue(paymentMethodTypes: [STPPaymentMethodType.naverPay.identifier]),
            configuration: .paymentElement(PaymentSheet.Configuration(), customerProvider: CustomerProvider(customer: nil)),
            paymentMethod: .stripe(.naverPay)
        ).make()

        // When
        let funding: DropdownFieldElement = form.getDropdownFieldElement(String.Localized.naver_pay_funding_label)

        // Then
        XCTAssertEqual(funding.items.map(\.labelDisplayName.string), ["Naver Pay Card", "Naver Pay Money/Point"])
        XCTAssertEqual(funding.items.map(\.rawData), ["card", "points"])
        XCTAssertEqual(
            form.updateParams(params: .init(type: .stripe(.naverPay)))?
                .paymentMethodParams.naverPay?.funding,
            .card
        )

        // When selecting Naver Pay Money/Point
        funding.selectedIndex = 1

        // Then
        let updatedParams = form.updateParams(params: .init(type: .stripe(.naverPay)))
        XCTAssertEqual(updatedParams?.paymentMethodParams.naverPay?.funding, .points)

        // When rebuilding the form with the previous customer input
        let restoredForm = PaymentSheetFormFactory(
            intent: ._testPaymentIntent(paymentMethodTypes: [.naverPay]),
            elementsSession: ._testValue(paymentMethodTypes: [STPPaymentMethodType.naverPay.identifier]),
            configuration: .paymentElement(PaymentSheet.Configuration(), customerProvider: CustomerProvider(customer: nil)),
            paymentMethod: .stripe(.naverPay),
            previousCustomerInput: updatedParams
        ).make()

        // Then
        let restoredFunding: DropdownFieldElement = restoredForm.getDropdownFieldElement(String.Localized.naver_pay_funding_label)
        XCTAssertEqual(restoredFunding.selectedItem.rawData, "points")
    }

    func testMBWayRequiresPhone() {
        // Given automatic billing detail collection
        // When building an MB WAY form
        let form = PaymentSheetFormFactory(
            intent: ._testPaymentIntent(paymentMethodTypes: [.mbWay]),
            elementsSession: ._testValue(paymentMethodTypes: [STPPaymentMethodType.mbWay.identifier]),
            configuration: .paymentElement(PaymentSheet.Configuration(), customerProvider: CustomerProvider(customer: nil)),
            paymentMethod: .stripe(.mbWay)
        ).make()

        // Then phone is required
        XCTAssertNotNil(form.getPhoneNumberElement())
        XCTAssertNil(form.updateParams(params: .init(type: .stripe(.mbWay))))
    }

    func testBankDebitForms() {
        // Given billing detail collection disabled
        var configuration = PaymentSheet.Configuration()
        configuration.billingDetailsCollectionConfiguration.name = .never
        configuration.billingDetailsCollectionConfiguration.email = .never
        configuration.billingDetailsCollectionConfiguration.phone = .never
        configuration.billingDetailsCollectionConfiguration.address = .never
        let bankForms: [BankFormExpectation] = [
            .init(
                paymentMethod: .EPS,
                apiPath: "eps[bank]",
                itemCount: 27,
                firstValue: "arzte_und_apotheker_bank",
                lastValue: "vr_bank_braunau"
            ),
            .init(
                paymentMethod: .przelewy24,
                apiPath: "p24[bank]",
                itemCount: 24,
                firstValue: "alior_bank",
                lastValue: "volkswagen_bank"
            ),
            .init(
                paymentMethod: .FPX,
                apiPath: "fpx[bank]",
                itemCount: 21,
                firstValue: "affin_bank",
                lastValue: "uob"
            ),
        ]

        for bankForm in bankForms {
            // When building a bank-selector form
            let form = PaymentSheetFormFactory(
                intent: ._testPaymentIntent(paymentMethodTypes: [bankForm.paymentMethod]),
                elementsSession: ._testValue(paymentMethodTypes: [bankForm.paymentMethod.identifier]),
                configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
                paymentMethod: .stripe(bankForm.paymentMethod)
            ).make()

            // Then the complete selector is built and writes to the expected API path
            let dropdown = form.getAllUnwrappedSubElements()
                .compactMap { $0 as? DropdownFieldElement }
                .first
            XCTAssertEqual(dropdown?.items.count, bankForm.itemCount)
            XCTAssertEqual(dropdown?.items.first?.rawData, bankForm.firstValue)
            XCTAssertEqual(dropdown?.items.last?.rawData, bankForm.lastValue)
            let params = form.updateParams(params: .init(type: .stripe(bankForm.paymentMethod)))
            XCTAssertEqual(
                params?.paymentMethodParams.additionalAPIParameters[bankForm.apiPath] as? String,
                bankForm.firstValue
            )
        }

        // And AU BECS keeps its two account fields
        let auBecsForm = PaymentSheetFormFactory(
            intent: ._testPaymentIntent(paymentMethodTypes: [.AUBECSDebit]),
            elementsSession: ._testValue(paymentMethodTypes: [STPPaymentMethodType.AUBECSDebit.identifier]),
            configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
            paymentMethod: .stripe(.AUBECSDebit)
        ).make()
        XCTAssertEqual(
            auBecsForm.getAllUnwrappedSubElements().compactMap { $0 as? TextFieldElement }.count,
            2
        )
    }

    func testBizumRequiresPhone() {
        // Given automatic billing detail collection
        // When building a Bizum form
        let form = PaymentSheetFormFactory(
            intent: ._testPaymentIntent(paymentMethodTypes: [.bizum]),
            elementsSession: ._testValue(paymentMethodTypes: [STPPaymentMethodType.bizum.identifier]),
            configuration: .paymentElement(PaymentSheet.Configuration(), customerProvider: CustomerProvider(customer: nil)),
            paymentMethod: .stripe(.bizum)
        ).make()

        // Then phone is required
        XCTAssertNotNil(form.getPhoneNumberElement())
        XCTAssertNil(form.updateParams(params: .init(type: .stripe(.bizum))))
    }

    func testLinkPMModeCardFormContainsMandateText() {
        let expectation = expectation(description: "Load address specs")
        AddressSpecProvider.shared.loadAddressSpecs {
            expectation.fulfill()
        }
        waitForExpectations(timeout: 1)

        var configuration = PaymentSheet.Configuration._testValue_MostPermissive()
        configuration.customer = .init(id: "id", ephemeralKeySecret: "ek")
        configuration.linkPaymentMethodsOnly = true
        let analyticsClient = STPAnalyticsClient()

        func makeForm(intent: Intent) -> PaymentMethodElement {
            return PaymentSheetFormFactory(
                intent: intent,
                elementsSession: ._testValue(intent: intent, isLinkPassthroughModeEnabled: false),
                configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
                paymentMethod: .stripe(.card),
                paymentMethodOrientation: .vertical,
                linkAccount: PaymentSheetLinkAccount(
                    email: "example@example.com",
                    session: nil,
                    publishableKey: nil,
                    displayablePaymentDetails: nil,
                    useMobileEndpoints: false,
                    canSyncAttestationState: false
                ),
                accountService: LinkAccountService._testValue(),
                analyticsHelper: ._testValue(analyticsClient: analyticsClient)
            ).make()
        }
        // Below tests show that only link's PMO SFU is being checked and not card
        let linkForm_pi_pmo_sfu_card_none = makeForm(intent: ._testPaymentIntent(paymentMethodTypes: [.link, .card], paymentMethodOptionsSetupFutureUsage: [.link: "off_session", .card: "none"]))
        XCTAssertTrue(linkForm_pi_pmo_sfu_card_none.getMandateElement() != nil)

        let linkForm_pi_top_level_sfu_pmo_sfu_none_card_unset = makeForm(intent: ._testPaymentIntent(paymentMethodTypes: [.link, .card], setupFutureUsage: .offSession, paymentMethodOptionsSetupFutureUsage: [.link: "none"]))
        XCTAssertTrue(linkForm_pi_top_level_sfu_pmo_sfu_none_card_unset.getMandateElement() == nil)

        let linkForm_deferred_pi_pmo_sfu_card_none = makeForm(intent: ._testDeferredIntent(paymentMethodTypes: [.link, .card], paymentMethodOptionsSetupFutureUsage: [.link: .offSession, .card: .none]))
        XCTAssertTrue(linkForm_deferred_pi_pmo_sfu_card_none.getMandateElement() != nil)

        let linkForm_deferred_pi_top_level_sfu_pmo_sfu_none_card_sfu = makeForm(intent: ._testDeferredIntent(paymentMethodTypes: [.link, .card], setupFutureUsage: .offSession, paymentMethodOptionsSetupFutureUsage: [.link: .none, .card: .offSession]))
        XCTAssertTrue(linkForm_deferred_pi_top_level_sfu_pmo_sfu_none_card_sfu.getMandateElement() == nil)
    }

    func testLinkPMModeCardFormDoesNotContainMandateText() {
        let expectation = expectation(description: "Load address specs")
        AddressSpecProvider.shared.loadAddressSpecs {
            expectation.fulfill()
        }
        waitForExpectations(timeout: 1)

        var configuration = PaymentSheet.Configuration._testValue_MostPermissive()
        configuration.customer = .init(id: "id", ephemeralKeySecret: "ek")
        configuration.linkPaymentMethodsOnly = true
        configuration.termsDisplay = [.card: .never]
        let analyticsClient = STPAnalyticsClient()

        func makeForm(intent: Intent) -> PaymentMethodElement {
            return PaymentSheetFormFactory(
                intent: intent,
                elementsSession: ._testValue(intent: intent, isLinkPassthroughModeEnabled: false),
                configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
                paymentMethod: .stripe(.card),
                paymentMethodOrientation: .vertical,
                linkAccount: PaymentSheetLinkAccount(
                    email: "example@example.com",
                    session: nil,
                    publishableKey: nil,
                    displayablePaymentDetails: nil,
                    useMobileEndpoints: false,
                    canSyncAttestationState: false
                ),
                accountService: LinkAccountService._testValue(),
                analyticsHelper: ._testValue(analyticsClient: analyticsClient)
            ).make()
        }
        // Below tests show that only link's PMO SFU is being checked and not card
        let linkForm_pi_pmo_sfu_card_none = makeForm(intent: ._testPaymentIntent(paymentMethodTypes: [.link, .card], paymentMethodOptionsSetupFutureUsage: [.link: "off_session", .card: "none"]))
        XCTAssertTrue(linkForm_pi_pmo_sfu_card_none.getMandateElement() == nil)

        let linkForm_pi_top_level_sfu_pmo_sfu_none_card_unset = makeForm(intent: ._testPaymentIntent(paymentMethodTypes: [.link, .card], setupFutureUsage: .offSession, paymentMethodOptionsSetupFutureUsage: [.link: "none"]))
        XCTAssertTrue(linkForm_pi_top_level_sfu_pmo_sfu_none_card_unset.getMandateElement() == nil)

        let linkForm_deferred_pi_pmo_sfu_card_none = makeForm(intent: ._testDeferredIntent(paymentMethodTypes: [.link, .card], paymentMethodOptionsSetupFutureUsage: [.link: .offSession, .card: .none]))
        XCTAssertTrue(linkForm_deferred_pi_pmo_sfu_card_none.getMandateElement() == nil)

        let linkForm_deferred_pi_top_level_sfu_pmo_sfu_none_card_sfu = makeForm(intent: ._testDeferredIntent(paymentMethodTypes: [.link, .card], setupFutureUsage: .offSession, paymentMethodOptionsSetupFutureUsage: [.link: .none, .card: .offSession]))
        XCTAssertTrue(linkForm_deferred_pi_top_level_sfu_pmo_sfu_none_card_sfu.getMandateElement() == nil)
    }

    func testLinkPassthroughModeCardFormContainsMandateText() {
        let expectation = expectation(description: "Load address specs")
        AddressSpecProvider.shared.loadAddressSpecs {
            expectation.fulfill()
        }
        waitForExpectations(timeout: 1)

        var configuration = PaymentSheet.Configuration._testValue_MostPermissive()
        configuration.customer = .init(id: "id", ephemeralKeySecret: "ek")
        let analyticsClient = STPAnalyticsClient()

        func makeForm(intent: Intent) -> PaymentMethodElement {
            return PaymentSheetFormFactory(
                intent: intent,
                elementsSession: ._testValue(intent: intent, isLinkPassthroughModeEnabled: true),
                configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
                paymentMethod: .stripe(.card),
                paymentMethodOrientation: .vertical,
                linkAccount: PaymentSheetLinkAccount(
                    email: "example@example.com",
                    session: nil,
                    publishableKey: nil,
                    displayablePaymentDetails: nil,
                    useMobileEndpoints: false,
                    canSyncAttestationState: false
                ),
                accountService: LinkAccountService._testValue(),
                analyticsHelper: ._testValue(analyticsClient: analyticsClient)
            ).make()
        }
        // Below tests show that only cards's PMO SFU is being checked and not link
        let cardForm_pi_pmo_sfu_link_none = makeForm(intent: ._testPaymentIntent(paymentMethodTypes: [.link, .card], paymentMethodOptionsSetupFutureUsage: [.card: "off_session", .link: "none"]))
        XCTAssertTrue(cardForm_pi_pmo_sfu_link_none.getMandateElement() != nil)

        let cardForm_pi_top_level_sfu_pmo_sfu_none_link_unset = makeForm(intent: ._testPaymentIntent(paymentMethodTypes: [.link, .card], setupFutureUsage: .offSession, paymentMethodOptionsSetupFutureUsage: [.card: "none"]))
        XCTAssertTrue(cardForm_pi_top_level_sfu_pmo_sfu_none_link_unset.getMandateElement() == nil)

        let cardForm_deferred_pi_pmo_sfu_link_none = makeForm(intent: ._testDeferredIntent(paymentMethodTypes: [.link, .card], paymentMethodOptionsSetupFutureUsage: [.card: .offSession, .link: .none]))
        XCTAssertTrue(cardForm_deferred_pi_pmo_sfu_link_none.getMandateElement() != nil)

        let cardForm_deferred_pi_top_level_sfu_pmo_sfu_none_link_sfu = makeForm(intent: ._testDeferredIntent(paymentMethodTypes: [.link, .card], setupFutureUsage: .offSession, paymentMethodOptionsSetupFutureUsage: [.card: .none, .link: .offSession]))
        XCTAssertTrue(cardForm_deferred_pi_top_level_sfu_pmo_sfu_none_link_sfu.getMandateElement() == nil)
    }
    func testLinkPassthroughModeCardFormDoesNotContainMandateText() {
        let expectation = expectation(description: "Load address specs")
        AddressSpecProvider.shared.loadAddressSpecs {
            expectation.fulfill()
        }
        waitForExpectations(timeout: 1)

        var configuration = PaymentSheet.Configuration._testValue_MostPermissive()
        configuration.customer = .init(id: "id", ephemeralKeySecret: "ek")
        configuration.termsDisplay = [.card: .never]
        let analyticsClient = STPAnalyticsClient()

        func makeForm(intent: Intent) -> PaymentMethodElement {
            return PaymentSheetFormFactory(
                intent: intent,
                elementsSession: ._testValue(intent: intent, isLinkPassthroughModeEnabled: true),
                configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
                paymentMethod: .stripe(.card),
                paymentMethodOrientation: .vertical,
                linkAccount: PaymentSheetLinkAccount(
                    email: "example@example.com",
                    session: nil,
                    publishableKey: nil,
                    displayablePaymentDetails: nil,
                    useMobileEndpoints: false,
                    canSyncAttestationState: false
                ),
                accountService: LinkAccountService._testValue(),
                analyticsHelper: ._testValue(analyticsClient: analyticsClient)
            ).make()
        }
        // Below tests show that only cards's PMO SFU is being checked and not link
        let cardForm_pi_pmo_sfu_link_none = makeForm(intent: ._testPaymentIntent(paymentMethodTypes: [.link, .card], paymentMethodOptionsSetupFutureUsage: [.card: "off_session", .link: "none"]))
        XCTAssertTrue(cardForm_pi_pmo_sfu_link_none.getMandateElement() == nil)

        let cardForm_pi_top_level_sfu_pmo_sfu_none_link_unset = makeForm(intent: ._testPaymentIntent(paymentMethodTypes: [.link, .card], setupFutureUsage: .offSession, paymentMethodOptionsSetupFutureUsage: [.card: "none"]))
        XCTAssertTrue(cardForm_pi_top_level_sfu_pmo_sfu_none_link_unset.getMandateElement() == nil)

        let cardForm_deferred_pi_pmo_sfu_link_none = makeForm(intent: ._testDeferredIntent(paymentMethodTypes: [.link, .card], paymentMethodOptionsSetupFutureUsage: [.card: .offSession, .link: .none]))
        XCTAssertTrue(cardForm_deferred_pi_pmo_sfu_link_none.getMandateElement() == nil)

        let cardForm_deferred_pi_top_level_sfu_pmo_sfu_none_link_sfu = makeForm(intent: ._testDeferredIntent(paymentMethodTypes: [.link, .card], setupFutureUsage: .offSession, paymentMethodOptionsSetupFutureUsage: [.card: .none, .link: .offSession]))
        XCTAssertTrue(cardForm_deferred_pi_top_level_sfu_pmo_sfu_none_link_sfu.getMandateElement() == nil)
    }

    func testCardFormContainsMandateText() {
        let expectation = expectation(description: "Load address specs")
        AddressSpecProvider.shared.loadAddressSpecs {
            expectation.fulfill()
        }
        waitForExpectations(timeout: 1)

        var configuration = PaymentSheet.Configuration._testValue_MostPermissive()
        configuration.customer = .init(id: "id", ephemeralKeySecret: "ek")
        let analyticsClient = STPAnalyticsClient()

        func makeForm(intent: Intent) -> PaymentMethodElement {
            return PaymentSheetFormFactory(
                intent: intent,
                elementsSession: ._testValue(intent: intent),
                configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
                paymentMethod: .stripe(.card),
                paymentMethodOrientation: .vertical,
                accountService: LinkAccountService._testValue(),
                analyticsHelper: ._testValue(analyticsClient: analyticsClient)
            ).make()
        }
        let cardForm_pi = makeForm(intent: ._testPaymentIntent(paymentMethodTypes: [.card]))
        XCTAssertTrue(cardForm_pi.getMandateElement() == nil)

        let cardForm_pi_sfu = makeForm(intent: ._testPaymentIntent(paymentMethodTypes: [.card], setupFutureUsage: .offSession))
        XCTAssertTrue(cardForm_pi_sfu.getMandateElement() != nil)

        let cardForm_pi_pmo_sfu = makeForm(intent: ._testPaymentIntent(paymentMethodTypes: [.card], paymentMethodOptionsSetupFutureUsage: [.card: "off_session"]))
        XCTAssertTrue(cardForm_pi_pmo_sfu.getMandateElement() != nil)

        let cardForm_pi_top_level_sfu_pmo_sfu_none = makeForm(intent: ._testPaymentIntent(paymentMethodTypes: [.card], setupFutureUsage: .offSession, paymentMethodOptionsSetupFutureUsage: [.card: "none"]))
        XCTAssertTrue(cardForm_pi_top_level_sfu_pmo_sfu_none.getMandateElement() == nil)

        let cardForm_deferred_pi_pmo_sfu = makeForm(intent: ._testDeferredIntent(paymentMethodTypes: [.card], paymentMethodOptionsSetupFutureUsage: [.card: .offSession]))
        XCTAssertTrue(cardForm_deferred_pi_pmo_sfu.getMandateElement() != nil)

        let cardForm_deferred_pi_top_level_sfu_pmo_sfu_none = makeForm(intent: ._testDeferredIntent(paymentMethodTypes: [.card], setupFutureUsage: .offSession, paymentMethodOptionsSetupFutureUsage: [.card: .none]))
        XCTAssertTrue(cardForm_deferred_pi_top_level_sfu_pmo_sfu_none.getMandateElement() == nil)

        let cardForm_si = makeForm(intent: ._testSetupIntent(paymentMethodTypes: [.card]))
        XCTAssertTrue(cardForm_si.getMandateElement() != nil)
    }

    func testCardFormDoesNotContainMandateText() {
        let expectation = expectation(description: "Load address specs")
        AddressSpecProvider.shared.loadAddressSpecs {
            expectation.fulfill()
        }
        waitForExpectations(timeout: 1)

        var configuration = PaymentSheet.Configuration._testValue_MostPermissive()
        configuration.customer = .init(id: "id", ephemeralKeySecret: "ek")
        configuration.termsDisplay = [.card: .never]
        let analyticsClient = STPAnalyticsClient()

        func makeForm(intent: Intent) -> PaymentMethodElement {
            return PaymentSheetFormFactory(
                intent: intent,
                elementsSession: ._testValue(intent: intent),
                configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
                paymentMethod: .stripe(.card),
                paymentMethodOrientation: .vertical,
                accountService: LinkAccountService._testValue(),
                analyticsHelper: ._testValue(analyticsClient: analyticsClient)
            ).make()
        }
        let cardForm_pi = makeForm(intent: ._testPaymentIntent(paymentMethodTypes: [.card]))
        XCTAssertTrue(cardForm_pi.getMandateElement() == nil)

        let cardForm_pi_sfu = makeForm(intent: ._testPaymentIntent(paymentMethodTypes: [.card], setupFutureUsage: .offSession))
        XCTAssertTrue(cardForm_pi_sfu.getMandateElement() == nil)

        let cardForm_pi_pmo_sfu = makeForm(intent: ._testPaymentIntent(paymentMethodTypes: [.card], paymentMethodOptionsSetupFutureUsage: [.card: "off_session"]))
        XCTAssertTrue(cardForm_pi_pmo_sfu.getMandateElement() == nil)

        let cardForm_pi_top_level_sfu_pmo_sfu_none = makeForm(intent: ._testPaymentIntent(paymentMethodTypes: [.card], setupFutureUsage: .offSession, paymentMethodOptionsSetupFutureUsage: [.card: "none"]))
        XCTAssertTrue(cardForm_pi_top_level_sfu_pmo_sfu_none.getMandateElement() == nil)

        let cardForm_deferred_pi_pmo_sfu = makeForm(intent: ._testDeferredIntent(paymentMethodTypes: [.card], paymentMethodOptionsSetupFutureUsage: [.card: .offSession]))
        XCTAssertTrue(cardForm_deferred_pi_pmo_sfu.getMandateElement() == nil)

        let cardForm_deferred_pi_top_level_sfu_pmo_sfu_none = makeForm(intent: ._testDeferredIntent(paymentMethodTypes: [.card], setupFutureUsage: .offSession, paymentMethodOptionsSetupFutureUsage: [.card: .none]))
        XCTAssertTrue(cardForm_deferred_pi_top_level_sfu_pmo_sfu_none.getMandateElement() == nil)

        let cardForm_si = makeForm(intent: ._testSetupIntent(paymentMethodTypes: [.card]))
        XCTAssertTrue(cardForm_si.getMandateElement() == nil)
    }

    func testiDEALFormContainsMandateText() {
        var configuration = PaymentSheet.Configuration._testValue_MostPermissive()
        configuration.customer = .init(id: "id", ephemeralKeySecret: "ek")
        let analyticsClient = STPAnalyticsClient()

        func makeForm(intent: Intent) -> PaymentMethodElement {
            return PaymentSheetFormFactory(
                intent: intent,
                elementsSession: ._testValue(intent: intent),
                configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
                paymentMethod: .stripe(.iDEAL),
                paymentMethodOrientation: .vertical,
                accountService: LinkAccountService._testValue(),
                analyticsHelper: ._testValue(analyticsClient: analyticsClient)
            ).make()
        }
        let iDEALForm_pi = makeForm(intent: ._testPaymentIntent(paymentMethodTypes: [.iDEAL]))
        XCTAssertTrue(iDEALForm_pi.getMandateElement() == nil)

        let iDEALForm_pi_sfu = makeForm(intent: ._testPaymentIntent(paymentMethodTypes: [.iDEAL], setupFutureUsage: .offSession))
        XCTAssertTrue(iDEALForm_pi_sfu.getMandateElement() != nil)

        let iDEALForm_pi_pmo_sfu = makeForm(intent: ._testPaymentIntent(paymentMethodTypes: [.iDEAL], paymentMethodOptionsSetupFutureUsage: [.iDEAL: "off_session"]))
        XCTAssertTrue(iDEALForm_pi_pmo_sfu.getMandateElement() != nil)
        // iDEAL displays SEPA mandate if setting up
        XCTAssertEqual(iDEALForm_pi_pmo_sfu.getMandateElement()?.mandateTextView.textView.text, String(format: String.Localized.sepa_mandate_text, configuration.merchantDisplayName))

        let iDEALForm_pi_top_level_sfu_pmo_sfu_none = makeForm(intent: ._testPaymentIntent(paymentMethodTypes: [.iDEAL], setupFutureUsage: .offSession, paymentMethodOptionsSetupFutureUsage: [.iDEAL: "none"]))
        XCTAssertTrue(iDEALForm_pi_top_level_sfu_pmo_sfu_none.getMandateElement() == nil)

        let iDEALForm_deferred_pi_pmo_sfu = makeForm(intent: ._testDeferredIntent(paymentMethodTypes: [.iDEAL], paymentMethodOptionsSetupFutureUsage: [.iDEAL: .offSession]))
        XCTAssertTrue(iDEALForm_deferred_pi_pmo_sfu.getMandateElement() != nil)
        // iDEAL displays SEPA mandate if setting up
        XCTAssertEqual(iDEALForm_deferred_pi_pmo_sfu.getMandateElement()?.mandateTextView.textView.text, String(format: String.Localized.sepa_mandate_text, configuration.merchantDisplayName))

        let iDEALForm_deferred_pi_top_level_sfu_pmo_sfu_none = makeForm(intent: ._testDeferredIntent(paymentMethodTypes: [.iDEAL], setupFutureUsage: .offSession, paymentMethodOptionsSetupFutureUsage: [.iDEAL: .none]))
        XCTAssertTrue(iDEALForm_deferred_pi_top_level_sfu_pmo_sfu_none.getMandateElement() == nil)

        let iDEALForm_si = makeForm(intent: ._testSetupIntent(paymentMethodTypes: [.iDEAL]))
        XCTAssertTrue(iDEALForm_si.getMandateElement() != nil)
    }

    // MARK: Instant Debits

    func testMakeInstantDebits_configuration_automatic() {
        var configuration = PaymentSheet.Configuration()
        configuration.billingDetailsCollectionConfiguration.name = .automatic
        configuration.billingDetailsCollectionConfiguration.email = .automatic
        configuration.billingDetailsCollectionConfiguration.phone = .automatic
        configuration.billingDetailsCollectionConfiguration.address = .automatic
        configuration.billingDetailsCollectionConfiguration.allowedCountries = ["US"]

        let factory = PaymentSheetFormFactory(
            intent: ._testPaymentIntent(paymentMethodTypes: [.card]),
            elementsSession: ._testValue(paymentMethodTypes: ["card"]),
            configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
            paymentMethod: .stripe(.card)
        )
        guard let instantDebitsSection = factory.makeInstantDebits() as? InstantDebitsPaymentMethodElement else {
            return XCTFail("Expected InstantDebitsPaymentMethodElement from factory")
        }

        // All form elements should be nil except for email.
        XCTAssertNil(instantDebitsSection.nameElement)
        XCTAssertNotNil(instantDebitsSection.emailElement)
        XCTAssertNil(instantDebitsSection.phoneElement)
        XCTAssertNil(instantDebitsSection.addressElement)
    }

    func testMakeInstantDebits_configuration_alwaysOrFull() {
        var configuration = PaymentSheet.Configuration()
        configuration.billingDetailsCollectionConfiguration.name = .always
        configuration.billingDetailsCollectionConfiguration.email = .always
        configuration.billingDetailsCollectionConfiguration.phone = .always
        configuration.billingDetailsCollectionConfiguration.address = .full
        configuration.billingDetailsCollectionConfiguration.allowedCountries = ["US"]

        let factory = PaymentSheetFormFactory(
            intent: ._testPaymentIntent(paymentMethodTypes: [.card]),
            elementsSession: ._testValue(paymentMethodTypes: ["card"]),
            configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
            paymentMethod: .stripe(.card)
        )
        guard let instantDebitsSection = factory.makeInstantDebits() as? InstantDebitsPaymentMethodElement else {
            return XCTFail("Expected InstantDebitsPaymentMethodElement from factory")
        }

        // All form elements should not be nil.
        XCTAssertNotNil(instantDebitsSection.nameElement)
        XCTAssertNotNil(instantDebitsSection.emailElement)
        XCTAssertNotNil(instantDebitsSection.phoneElement)
        XCTAssertNotNil(instantDebitsSection.addressElement)
    }

    func testMakeInstantDebits_configuration_never() {
        var configuration = PaymentSheet.Configuration()
        configuration.billingDetailsCollectionConfiguration.name = .never
        configuration.billingDetailsCollectionConfiguration.email = .never
        configuration.billingDetailsCollectionConfiguration.phone = .never
        configuration.billingDetailsCollectionConfiguration.address = .never
        configuration.billingDetailsCollectionConfiguration.allowedCountries = ["US"]

        let factory = PaymentSheetFormFactory(
            intent: ._testPaymentIntent(paymentMethodTypes: [.card]),
            elementsSession: ._testValue(paymentMethodTypes: ["card"]),
            configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
            paymentMethod: .stripe(.card)
        )
        guard let instantDebitsSection = factory.makeInstantDebits() as? InstantDebitsPaymentMethodElement else {
            return XCTFail("Expected InstantDebitsPaymentMethodElement from factory")
        }

        // All form elements should be nil except for email.
        // This is because a default email was not provided.
        XCTAssertNil(instantDebitsSection.nameElement)
        XCTAssertNotNil(instantDebitsSection.emailElement)
        XCTAssertNil(instantDebitsSection.phoneElement)
        XCTAssertNil(instantDebitsSection.addressElement)
    }

    func testMakeInstantDebits_configuration_never_withDefaultEmail() {
        var configuration = PaymentSheet.Configuration()
        configuration.billingDetailsCollectionConfiguration.name = .never
        configuration.billingDetailsCollectionConfiguration.email = .never
        configuration.billingDetailsCollectionConfiguration.phone = .never
        configuration.billingDetailsCollectionConfiguration.address = .never
        configuration.billingDetailsCollectionConfiguration.allowedCountries = ["US"]

        configuration.defaultBillingDetails.email = "foo@bar.com"

        let factory = PaymentSheetFormFactory(
            intent: ._testPaymentIntent(paymentMethodTypes: [.card]),
            elementsSession: ._testValue(paymentMethodTypes: ["card"]),
            configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
            paymentMethod: .stripe(.card)
        )
        guard let instantDebitsSection = factory.makeInstantDebits() as? InstantDebitsPaymentMethodElement else {
            return XCTFail("Expected InstantDebitsPaymentMethodElement from factory")
        }

        // All form elements should be nil.
        XCTAssertNil(instantDebitsSection.nameElement)
        XCTAssertNil(instantDebitsSection.emailElement)
        XCTAssertNil(instantDebitsSection.phoneElement)
        XCTAssertNil(instantDebitsSection.addressElement)
    }

    func testMakeInstantDebits_defaultValues_attachDefaultsOff() {
        let defaultAddress = PaymentSheet.Address(
            city: "San Francisco",
            country: "CA",
            line1: "510 Townsend St.",
            line2: "Line 2",
            postalCode: "94102",
            state: "CA"
        )

        var configuration = PaymentSheet.Configuration()
        configuration.defaultBillingDetails.name = "Foo Bar"
        configuration.defaultBillingDetails.email = "foo@bar.com"
        configuration.defaultBillingDetails.phone = "+12345678900"
        configuration.defaultBillingDetails.address = defaultAddress
        configuration.billingDetailsCollectionConfiguration.attachDefaultsToPaymentMethod = false
        configuration.billingDetailsCollectionConfiguration.allowedCountries = ["US"]

        let factory = PaymentSheetFormFactory(
            intent: ._testPaymentIntent(paymentMethodTypes: [.card]),
            elementsSession: ._testValue(paymentMethodTypes: ["card"]),
            configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
            paymentMethod: .stripe(.card)
        )
        guard let instantDebitsSection = factory.makeInstantDebits() as? InstantDebitsPaymentMethodElement else {
            return XCTFail("Expected InstantDebitsPaymentMethodElement from factory")
        }

        XCTAssertNil(instantDebitsSection.defaultName)
        XCTAssertNil(instantDebitsSection.defaultEmail)
        XCTAssertNil(instantDebitsSection.defaultPhone)
        XCTAssertNil(instantDebitsSection.defaultAddress)
    }

    func testMakeInstantDebits_defaultValues_attachDefaultsOn() {
        let defaultAddress = PaymentSheet.Address(
            city: "San Francisco",
            country: "CA",
            line1: "510 Townsend St.",
            line2: "Line 2",
            postalCode: "94102",
            state: "CA"
        )

        var configuration = PaymentSheet.Configuration()
        configuration.defaultBillingDetails.name = "Foo Bar"
        configuration.defaultBillingDetails.email = "foo@bar.com"
        configuration.defaultBillingDetails.phone = "+12345678900"
        configuration.defaultBillingDetails.address = defaultAddress
        configuration.billingDetailsCollectionConfiguration.attachDefaultsToPaymentMethod = true
        configuration.billingDetailsCollectionConfiguration.allowedCountries = ["US"]

        let factory = PaymentSheetFormFactory(
            intent: ._testPaymentIntent(paymentMethodTypes: [.card]),
            elementsSession: ._testValue(paymentMethodTypes: ["card"]),
            configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
            paymentMethod: .stripe(.card)
        )
        guard let instantDebitsSection = factory.makeInstantDebits() as? InstantDebitsPaymentMethodElement else {
            return XCTFail("Expected InstantDebitsPaymentMethodElement from factory")
        }

        XCTAssertEqual(instantDebitsSection.name, "Foo Bar")
        XCTAssertEqual(instantDebitsSection.defaultName, "Foo Bar")
        XCTAssertEqual(instantDebitsSection.email, "foo@bar.com")
        XCTAssertEqual(instantDebitsSection.defaultEmail, "foo@bar.com")
        XCTAssertEqual(instantDebitsSection.phone, "+12345678900")
        XCTAssertEqual(instantDebitsSection.defaultPhone, "+12345678900")
        XCTAssertEqual(instantDebitsSection.address, defaultAddress)
        XCTAssertEqual(instantDebitsSection.defaultAddress, defaultAddress)
    }

    func testMakeInstantDebits_customValues() {
        let defaultAddress = PaymentSheet.Address(
            city: "San Francisco",
            country: "US",
            line1: "510 Townsend St.",
            line2: "Line 2",
            postalCode: "94102",
            state: "CA"
        )

        var configuration = PaymentSheet.Configuration()
        configuration.billingDetailsCollectionConfiguration.name = .always
        configuration.billingDetailsCollectionConfiguration.email = .always
        configuration.billingDetailsCollectionConfiguration.phone = .always
        configuration.billingDetailsCollectionConfiguration.address = .full
        configuration.billingDetailsCollectionConfiguration.attachDefaultsToPaymentMethod = true
        configuration.billingDetailsCollectionConfiguration.allowedCountries = ["US"]

        configuration.defaultBillingDetails.name = "Foo Bar"
        configuration.defaultBillingDetails.email = "foo@bar.com"
        configuration.defaultBillingDetails.phone = "+12345678900"
        configuration.defaultBillingDetails.address = defaultAddress

        let factory = PaymentSheetFormFactory(
            intent: ._testPaymentIntent(paymentMethodTypes: [.card]),
            elementsSession: ._testValue(paymentMethodTypes: ["card"]),
            configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
            paymentMethod: .stripe(.card)
        )
        guard let instantDebitsSection = factory.makeInstantDebits() as? InstantDebitsPaymentMethodElement else {
            return XCTFail("Expected InstantDebitsPaymentMethodElement from factory")
        }

        instantDebitsSection.nameElement?.setText("Bar Foo")
        instantDebitsSection.emailElement?.setText("bar@foo.com")
        instantDebitsSection.phoneElement?.textFieldElement.setText("+10987654321")

        instantDebitsSection.addressElement?.city?.setText(defaultAddress.city!)
        instantDebitsSection.addressElement?.country.select(index: 0) // "US"
        instantDebitsSection.addressElement?.line1?.setText(defaultAddress.line1!)
        instantDebitsSection.addressElement?.line2?.setText(defaultAddress.line2!)
        instantDebitsSection.addressElement?.postalCode?.setText(defaultAddress.postalCode!)
        instantDebitsSection.addressElement?.state?.setRawData(defaultAddress.state!)

        XCTAssertEqual(instantDebitsSection.name, "Bar Foo")
        XCTAssertEqual(instantDebitsSection.defaultName, "Foo Bar")
        XCTAssertEqual(instantDebitsSection.email, "bar@foo.com")
        XCTAssertEqual(instantDebitsSection.defaultEmail, "foo@bar.com")
        XCTAssertEqual(instantDebitsSection.phone, "+110987654321")
        XCTAssertEqual(instantDebitsSection.defaultPhone, "+12345678900")
        XCTAssertEqual(instantDebitsSection.address, defaultAddress)
        XCTAssertEqual(instantDebitsSection.defaultAddress, defaultAddress)
    }

    func testMakeInstantDebits_enableCta_automatic() {
        var configuration = PaymentSheet.Configuration()
        // Only email is required here.
        configuration.billingDetailsCollectionConfiguration.name = .automatic
        configuration.billingDetailsCollectionConfiguration.email = .automatic
        configuration.billingDetailsCollectionConfiguration.phone = .automatic
        configuration.billingDetailsCollectionConfiguration.address = .automatic
        configuration.billingDetailsCollectionConfiguration.allowedCountries = ["US"]

        let factory = PaymentSheetFormFactory(
            intent: ._testPaymentIntent(paymentMethodTypes: [.card]),
            elementsSession: ._testValue(paymentMethodTypes: ["card"]),
            configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
            paymentMethod: .stripe(.card)
        )
        guard let instantDebitsSection = factory.makeInstantDebits() as? InstantDebitsPaymentMethodElement else {
            return XCTFail("Expected InstantDebitsPaymentMethodElement from factory")
        }

        // No email
        XCTAssertFalse(instantDebitsSection.enableCTA)

        // Set an invalid email
        instantDebitsSection.emailElement?.setText("gibberish")
        XCTAssertFalse(instantDebitsSection.enableCTA)

        // Set a valid email
        instantDebitsSection.emailElement?.setText("foo@bar.com")
        XCTAssertTrue(instantDebitsSection.enableCTA)
    }

    func testMakeInstantDebits_enableCta_alwaysOrFull() {
        let defaultAddress = PaymentSheet.Address(
            city: "San Francisco",
            country: "US",
            line1: "510 Townsend St.",
            line2: "Line 2",
            postalCode: "94102",
            state: "CA"
        )

        var configuration = PaymentSheet.Configuration()
        configuration.billingDetailsCollectionConfiguration.name = .always
        configuration.billingDetailsCollectionConfiguration.email = .always
        configuration.billingDetailsCollectionConfiguration.phone = .always
        configuration.billingDetailsCollectionConfiguration.address = .full
        configuration.billingDetailsCollectionConfiguration.allowedCountries = ["US"]

        let factory = PaymentSheetFormFactory(
            intent: ._testPaymentIntent(paymentMethodTypes: [.card]),
            elementsSession: ._testValue(paymentMethodTypes: ["card"]),
            configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
            paymentMethod: .stripe(.card)
        )
        guard let instantDebitsSection = factory.makeInstantDebits() as? InstantDebitsPaymentMethodElement else {
            return XCTFail("Expected InstantDebitsPaymentMethodElement from factory")
        }

        // No fields set
        XCTAssertFalse(instantDebitsSection.enableCTA)

        // Set a name
        instantDebitsSection.nameElement?.setText("Foo Bar")
        XCTAssertFalse(instantDebitsSection.enableCTA)

        // Set a valid email
        instantDebitsSection.emailElement?.setText("foo@bar.com")
        XCTAssertFalse(instantDebitsSection.enableCTA)

        // Set a phone number
        instantDebitsSection.phoneElement?.textFieldElement.setText("+12345678900")
        XCTAssertFalse(instantDebitsSection.enableCTA)

        // Set a valid address
        instantDebitsSection.addressElement?.beginManualEntry(with: "")
        instantDebitsSection.addressElement?.city?.setText(defaultAddress.city!)
        instantDebitsSection.addressElement?.country.select(index: 0) // "US"
        instantDebitsSection.addressElement?.line1?.setText(defaultAddress.line1!)
        instantDebitsSection.addressElement?.postalCode?.setText(defaultAddress.postalCode!)
        instantDebitsSection.addressElement?.state?.setRawData(defaultAddress.state!)

        // CTA will now be enabled
        XCTAssertTrue(instantDebitsSection.enableCTA)
    }

    func testMakeInstantDebits_enableCta_never() {
        var noDefaultsConfiguration = PaymentSheet.Configuration()
        noDefaultsConfiguration.billingDetailsCollectionConfiguration.name = .never
        noDefaultsConfiguration.billingDetailsCollectionConfiguration.email = .never
        noDefaultsConfiguration.billingDetailsCollectionConfiguration.phone = .never
        noDefaultsConfiguration.billingDetailsCollectionConfiguration.address = .never
        noDefaultsConfiguration.billingDetailsCollectionConfiguration.attachDefaultsToPaymentMethod = true
        noDefaultsConfiguration.billingDetailsCollectionConfiguration.allowedCountries = ["US"]

        let noDefaultsFacotry = PaymentSheetFormFactory(
            intent: ._testPaymentIntent(paymentMethodTypes: [.card]),
            elementsSession: ._testValue(paymentMethodTypes: ["card"]),
            configuration: .paymentElement(noDefaultsConfiguration, customerProvider: CustomerProvider(customer: noDefaultsConfiguration.customer)),
            paymentMethod: .stripe(.card)
        )
        guard let noDefaultsInstantDebitsSection = noDefaultsFacotry.makeInstantDebits() as? InstantDebitsPaymentMethodElement else {
            return XCTFail("Expected InstantDebitsPaymentMethodElement from factory")
        }

        XCTAssertFalse(noDefaultsInstantDebitsSection.enableCTA)

        var defaultEmailConfiguration = PaymentSheet.Configuration()
        defaultEmailConfiguration.billingDetailsCollectionConfiguration.name = .never
        defaultEmailConfiguration.billingDetailsCollectionConfiguration.email = .never
        defaultEmailConfiguration.billingDetailsCollectionConfiguration.phone = .never
        defaultEmailConfiguration.billingDetailsCollectionConfiguration.address = .never
        defaultEmailConfiguration.billingDetailsCollectionConfiguration.attachDefaultsToPaymentMethod = true
        defaultEmailConfiguration.defaultBillingDetails.email = "foo@bar.com"
        defaultEmailConfiguration.billingDetailsCollectionConfiguration.allowedCountries = ["US"]

        let defaultEmailFacotry = PaymentSheetFormFactory(
            intent: ._testPaymentIntent(paymentMethodTypes: [.card]),
            elementsSession: ._testValue(paymentMethodTypes: ["card"]),
            configuration: .paymentElement(defaultEmailConfiguration, customerProvider: CustomerProvider(customer: defaultEmailConfiguration.customer)),
            paymentMethod: .stripe(.card)
        )
        guard let defaultEmailInstantDebitsSection = defaultEmailFacotry.makeInstantDebits() as? InstantDebitsPaymentMethodElement else {
            return XCTFail("Expected InstantDebitsPaymentMethodElement from factory")
        }

        XCTAssertTrue(defaultEmailInstantDebitsSection.enableCTA)
    }

    func testMakeInstantDebits_previousLinkedBank_showsBankWithoutBreakingConstraints() throws {
        // Fail on any constraint UIKit breaks, using the callback behind the example app's broken-constraint alerts
        let selector = NSSelectorFromString("engine:willBreakConstraint:dueToMutuallyExclusiveConstraints:")
        let method = try XCTUnwrap(class_getInstanceMethod(UIView.self, selector))
        let originalImplementation = method_getImplementation(method)
        typealias ConstraintCallback = @convention(c) (UIView, Selector, AnyObject, NSLayoutConstraint, NSArray) -> Void
        let originalCallback = unsafeBitCast(originalImplementation, to: ConstraintCallback.self)
        let callback: @convention(block) (UIView, AnyObject, NSLayoutConstraint, NSArray) -> Void = { view, engine, constraint, conflicts in
            XCTFail("Broken constraint: \(constraint)")
            originalCallback(view, selector, engine, constraint, conflicts)
        }
        let implementation = imp_implementationWithBlock(callback)
        method_setImplementation(method, implementation)
        defer {
            method_setImplementation(method, originalImplementation)
            imp_removeBlock(implementation)
        }

        // Given a bank the customer already linked in the Instant Debits form
        let previousCustomerInput = IntentConfirmParams(type: .instantDebits)
        previousCustomerInput.instantDebitsLinkedBank = ._testValue()

        // When the form is rebuilt from it, before it's on screen, e.g. after a session update
        let factory = PaymentSheetFormFactory(
            intent: ._testPaymentIntent(paymentMethodTypes: [.card]),
            elementsSession: ._testValue(paymentMethodTypes: ["card"]),
            configuration: .paymentElement(PaymentSheet.Configuration(), customerProvider: CustomerProvider(customer: nil)),
            paymentMethod: .instantDebits,
            previousCustomerInput: previousCustomerInput
        )
        let instantDebitsSection = try XCTUnwrap(factory.makeInstantDebits() as? InstantDebitsPaymentMethodElement)

        // Then no constraint breaks (checked by the callback above), and the form shows the linked bank
        XCTAssertEqual(instantDebitsSection.getLinkedBank()?.last4, "6789")
        var pendingViews = [instantDebitsSection.view]
        var last4Label: UILabel?
        while last4Label == nil, let view = pendingViews.popLast() {
            last4Label = (view as? UILabel).flatMap { $0.text == "••••6789" ? $0 : nil }
            pendingViews.append(contentsOf: view.subviews)
        }
        var ancestor = try XCTUnwrap(last4Label, "The form should contain the linked bank's last 4 digits") as UIView?
        while let view = ancestor, view !== instantDebitsSection.view {
            XCTAssertFalse(view.isHidden, "The linked bank should be visible, but \(type(of: view)) is hidden")
            ancestor = view.superview
        }
    }

    // MARK: - Previous Customer Input tests

    // Covers:
    // - Email
    // - Name
    // - Phone
    // - Billing address
    // - Card form
    // - Save checkbox
    func testAppliesPreviousCustomerInput_billing_details_and_card() {
        // Given default billing details...
        let defaultAddress = PaymentSheet.Address(
            city: "should not be used",
            country: "should not be used",
            line1: "should not be used",
            line2: "should not be used",
            postalCode: "should not be used",
            state: "should not be used"
        )
        var configuration = PaymentSheet.Configuration()
        // ...and a configuration that requires collection of all billing details...
        configuration.billingDetailsCollectionConfiguration.email = .always
        configuration.billingDetailsCollectionConfiguration.name = .always
        configuration.billingDetailsCollectionConfiguration.phone = .always
        configuration.billingDetailsCollectionConfiguration.address = .full
        configuration.customer = .init(id: "id", ephemeralKeySecret: "sec")
        configuration.defaultBillingDetails.name = "should not be used"
        configuration.defaultBillingDetails.email = "should not be usedm"
        configuration.defaultBillingDetails.phone = "should not be used"
        configuration.defaultBillingDetails.address = defaultAddress

        let expectation = expectation(description: "Load address specs")
        AddressSpecProvider.shared.loadAddressSpecs {
            expectation.fulfill()
        }
        waitForExpectations(timeout: 1)

        // ...and previous customer input billing details...
        let billingDetails = STPPaymentMethodBillingDetails()
        billingDetails.name = "Jane Doe"
        billingDetails.email = "foo@bar.com"
        billingDetails.phone = "5555555555"
        billingDetails.address = STPPaymentMethodAddress()
        billingDetails.address?.line1 = "510 Townsend St."
        billingDetails.address?.line2 = "Line 2"
        billingDetails.address?.city = "San Francisco"
        billingDetails.address?.state = "CA"
        billingDetails.address?.country = "US"
        billingDetails.address?.postalCode = "94102"

        // ...and full card details...
        let cardValues = STPFixtures.paymentMethodCardParams()
        cardValues.expMonth = 3 // Choose a single digit month to exercise the code for padding with leading zeros
        let previousCustomerInput = IntentConfirmParams.init(
            params: .paramsWith(
                card: cardValues,
                billingDetails: billingDetails,
                metadata: nil),
            type: .stripe(.card)
        )

        // ...the card form...
        let factory = PaymentSheetFormFactory(
            intent: ._testPaymentIntent(paymentMethodTypes: [.card]),
            elementsSession: ._testCardValue(),
            configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
            paymentMethod: .stripe(.card),
            previousCustomerInput: previousCustomerInput
        )
        let cardForm = factory.make()

        // ...should be valid...
        XCTAssert(cardForm.validationState == .valid)
        // ...and its params should match the defaults above
        let params = cardForm.updateParams(params: IntentConfirmParams(type: .stripe(.card)))!
        XCTAssertEqual(params.paymentMethodParams.nonnil_billingDetails.name, "Jane Doe")
        XCTAssertEqual(params.paymentMethodParams.nonnil_billingDetails.email, "foo@bar.com")
        XCTAssertEqual(params.paymentMethodParams.nonnil_billingDetails.phone, "+15555555555")
        XCTAssertEqual(params.paymentMethodParams.nonnil_billingDetails.address?.line1, "510 Townsend St.")
        XCTAssertEqual(params.paymentMethodParams.nonnil_billingDetails.address?.line2, "Line 2")
        XCTAssertEqual(params.paymentMethodParams.nonnil_billingDetails.address?.city, "San Francisco")
        XCTAssertEqual(params.paymentMethodParams.nonnil_billingDetails.address?.state, "CA")
        XCTAssertEqual(params.paymentMethodParams.nonnil_billingDetails.address?.country, "US")
        XCTAssertEqual(params.paymentMethodParams.nonnil_billingDetails.address?.postalCode, "94102")

        XCTAssertEqual(params.paymentMethodParams.card?.number, cardValues.number)
        XCTAssertEqual(params.paymentMethodParams.card?.expMonth, cardValues.expMonth)
        XCTAssertEqual(params.paymentMethodParams.card?.expYear, cardValues.expYear)
        XCTAssertEqual(params.paymentMethodParams.card?.cvc, cardValues.cvc)
        // ...and the checkbox state should be disabled (the default)
        XCTAssertEqual(params.saveForFutureUseCheckboxState, .deselected)
    }

    func testAppliesPreviousCustomerInput_checkbox() {
        let expectation = expectation(description: "Load address specs")
        AddressSpecProvider.shared.loadAddressSpecs {
            expectation.fulfill()
        }
        waitForExpectations(timeout: 1)

        func makeCardForm(isSettingUp: Bool, previousCustomerInput: IntentConfirmParams?) -> PaymentMethodElement {
            var configuration = PaymentSheet.Configuration._testValue_MostPermissive()
            configuration.customer = .init(id: "id", ephemeralKeySecret: "ek")
            return PaymentSheetFormFactory(
                intent: isSettingUp ? ._testSetupIntent() : ._testValue(),
                elementsSession: ._testCardValue(),
                configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
                paymentMethod: .stripe(.card),
                previousCustomerInput: previousCustomerInput
            ).make()
        }
        // A filled out card form in setup mode...
        let previousCustomerInput = IntentConfirmParams.init(
            params: .paramsWith(
                card: STPFixtures.paymentMethodCardParams(),
                billingDetails: STPFixtures.paymentMethodBillingDetails(),
                metadata: nil),
            type: .stripe(.card)
        )
        let cardForm_setup = makeCardForm(isSettingUp: true, previousCustomerInput: previousCustomerInput)
        sendEventToSubviews(.viewDidAppear, from: cardForm_setup.view) // Simulate view appearance. This makes SimpleMandateElement mark its mandate as having been displayed.
        // ...should have the checkbox hidden
        let cardForm_setup_params = cardForm_setup.updateParams(params: .init(type: .stripe(.card)))
        XCTAssertEqual(cardForm_setup_params?.saveForFutureUseCheckboxState, .hidden)

        // Making another card form for payment using the previous card form's input...
        let cardForm_payment = makeCardForm(isSettingUp: false, previousCustomerInput: cardForm_setup_params)
        // ...should have the checkbox deselected (the default)
        let cardForm_payment_params = cardForm_payment.updateParams(params: .init(type: .stripe(.card)))
        XCTAssertEqual(cardForm_payment_params?.saveForFutureUseCheckboxState, .deselected)

        // Deselecting the checkbox...
        let saveCheckbox = cardForm_payment.getAllUnwrappedSubElements().compactMap({ $0 as? CheckboxElement }).first(where: { $0.label.hasPrefix("Save") })
        saveCheckbox?.isSelected = false
        let cardForm_payment_params_checkbox_deselected = cardForm_payment.updateParams(params: .init(type: .stripe(.card)))
        XCTAssertEqual(cardForm_payment_params_checkbox_deselected?.saveForFutureUseCheckboxState, .deselected)
        // ...and making another card form...
        let cardForm_payment_2 = makeCardForm(isSettingUp: false, previousCustomerInput: cardForm_payment_params_checkbox_deselected)
        // ...should have the checkbox deselected, preserving the previous customer input
        let cardForm_payment_2_params = cardForm_payment_2.updateParams(params: .init(type: .stripe(.card)))
        XCTAssertEqual(cardForm_payment_2_params?.saveForFutureUseCheckboxState, .deselected)

    }

    private func makeCardFormWithLinkSignup(previousCustomerInput: IntentConfirmParams?, signupOptInFeatureEnabled: Bool = false) -> PaymentMethodElement {
        var configuration = PaymentSheet.Configuration()
        configuration.billingDetailsCollectionConfiguration.address = .never
        return PaymentSheetFormFactory(
            configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
            paymentMethod: .stripe(.card),
            paymentMethodOrientation: .horizontal,
            previousCustomerInput: previousCustomerInput,
            showLinkInlineCardSignup: true,
            linkAccount: signupOptInFeatureEnabled ? ._testValue(email: "user@example.com", isRegistered: false) : nil,
            accountService: LinkAccountService._testValue(),
            isPaymentIntent: true,
            collectsTaxFromBillingAddress: false,
            isSettingUp: false,
            countryCode: "US",
            savePaymentMethodConsentBehavior: .legacy,
            allowsLinkDefaultOptIn: true,
            signupOptInFeatureEnabled: signupOptInFeatureEnabled,
            signupOptInInitialValue: true,
            analyticsHelper: ._testValue(),
            paymentMethodIncentive: nil
        ).makeCard()
    }

    func testAppliesPreviousCustomerInput_linkSignupCheckbox_optOut() throws {
        // Given a completed card form where Link signup defaults to checked
        let form = makeCardFormWithLinkSignup(previousCustomerInput: IntentConfirmParams(params: ._testCardValue(), type: .stripe(.card)))
        let signup: LinkInlineSignupElement = try XCTUnwrap(form.getElement())
        XCTAssertTrue(signup.isChecked)
        // ...and the customer unchecks it
        signup.viewModel.saveCheckboxChecked = false
        let params = try XCTUnwrap(form.updateParams(params: IntentConfirmParams(type: .stripe(.card))))
        XCTAssertEqual(params.linkInlineSignupCheckboxState, .deselected)

        // When the form is rebuilt from that input, e.g. after a session update
        let restoredForm = makeCardFormWithLinkSignup(previousCustomerInput: params)
        let restoredSignup: LinkInlineSignupElement = try XCTUnwrap(restoredForm.getElement())

        // Then the opt-out is preserved and the card remains complete without an email
        XCTAssertFalse(restoredSignup.isChecked)
        XCTAssertEqual(restoredSignup.action, .continueWithoutLink)
        XCTAssertNotNil(restoredForm.updateParams(params: IntentConfirmParams(type: .stripe(.card))))
    }

    func testAppliesPreviousCustomerInput_linkSignupCheckbox_optIn() throws {
        // Given a completed card form where the customer left Link signup checked
        let form = makeCardFormWithLinkSignup(previousCustomerInput: IntentConfirmParams(params: ._testCardValue(), type: .stripe(.card)))
        let params = try XCTUnwrap(form.updateParams(params: IntentConfirmParams(type: .stripe(.card))))
        XCTAssertEqual(params.linkInlineSignupCheckboxState, .selected)

        // When the form is rebuilt from that input without a previous Link signup action, as Embedded does
        let restoredForm = makeCardFormWithLinkSignup(previousCustomerInput: params)
        let restoredSignup: LinkInlineSignupElement = try XCTUnwrap(restoredForm.getElement())

        // Then the opt-in is preserved
        XCTAssertTrue(restoredSignup.isChecked)
    }

    func testAppliesPreviousCustomerInput_linkSignupConsent_rechecked() throws {
        // Given a prechecked signup opt-in that the customer unchecks and re-checks
        let form = makeCardFormWithLinkSignup(previousCustomerInput: IntentConfirmParams(params: ._testCardValue(), type: .stripe(.card)), signupOptInFeatureEnabled: true)
        let signup: LinkInlineSignupElement = try XCTUnwrap(form.getElement())
        XCTAssertEqual(signup.viewModel.mode, .signupOptIn)
        XCTAssertTrue(signup.isChecked)
        signup.viewModel.saveCheckboxChecked = false
        signup.viewModel.saveCheckboxChecked = true
        XCTAssertEqual(signup.viewModel.consentAction, .sign_up_opt_in_mobile_checked)
        var params = try XCTUnwrap(form.updateParams(params: IntentConfirmParams(type: .stripe(.card))))

        // When the form is rebuilt repeatedly from its params
        for _ in 0..<2 {
            let restoredForm = makeCardFormWithLinkSignup(previousCustomerInput: params, signupOptInFeatureEnabled: true)
            let restoredSignup: LinkInlineSignupElement = try XCTUnwrap(restoredForm.getElement())

            // Then the checkbox and active consent are preserved
            XCTAssertTrue(restoredSignup.isChecked)
            XCTAssertEqual(restoredSignup.viewModel.consentAction, .sign_up_opt_in_mobile_checked)
            params = try XCTUnwrap(restoredForm.updateParams(params: IntentConfirmParams(type: .stripe(.card))))
        }
    }

    func testAppliesPreviousCustomerInput_linkSignupConsent_prechecked() throws {
        // Given a prechecked signup opt-in that the customer leaves untouched
        let form = makeCardFormWithLinkSignup(previousCustomerInput: IntentConfirmParams(params: ._testCardValue(), type: .stripe(.card)), signupOptInFeatureEnabled: true)
        let signup: LinkInlineSignupElement = try XCTUnwrap(form.getElement())
        XCTAssertEqual(signup.viewModel.mode, .signupOptIn)
        XCTAssertEqual(signup.viewModel.consentAction, .sign_up_opt_in_mobile_prechecked)
        let params = try XCTUnwrap(form.updateParams(params: IntentConfirmParams(type: .stripe(.card))))

        // When the form is rebuilt from its params
        let restoredForm = makeCardFormWithLinkSignup(previousCustomerInput: params, signupOptInFeatureEnabled: true)
        let restoredSignup: LinkInlineSignupElement = try XCTUnwrap(restoredForm.getElement())

        // Then restoration preserves passive consent without treating it as customer interaction
        XCTAssertTrue(restoredSignup.isChecked)
        XCTAssertEqual(restoredSignup.viewModel.consentAction, .sign_up_opt_in_mobile_prechecked)
    }

    func testAppliesPreviousCustomerInput_for_different_payment_method_type() {
        let expectation = expectation(description: "Load address specs")
        AddressSpecProvider.shared.loadAddressSpecs {
            expectation.fulfill()
        }
        waitForExpectations(timeout: 1)

        // ...Given previous customer input billing details...
        let billingDetails = STPPaymentMethodBillingDetails()
        billingDetails.name = "Jane Doe"
        billingDetails.email = "foo@bar.com"
        billingDetails.phone = "5555555555"
        billingDetails.address = STPPaymentMethodAddress()
        billingDetails.address?.line1 = "510 Townsend St."
        billingDetails.address?.line2 = "Line 2"
        billingDetails.address?.city = "San Francisco"
        billingDetails.address?.state = "CA"
        billingDetails.address?.country = "US"
        billingDetails.address?.postalCode = "94102"

        // ...for Afterpay...
        let previousAfterpayCustomerInput = IntentConfirmParams.init(
            params: .paramsWith(afterpayClearpay: .init(), billingDetails: billingDetails, metadata: nil),
            type: .stripe(.afterpayClearpay)
        )

        // ...the Afterpay form should be valid
        let afterpayFactory = PaymentSheetFormFactory(
            intent: ._testPaymentIntent(paymentMethodTypes: [.afterpayClearpay]),
            elementsSession: ._testValue(paymentMethodTypes: ["afterpay_clearpay"]),
            configuration: .paymentElement(PaymentSheet.Configuration._testValue_MostPermissive(), customerProvider: CustomerProvider(customer: nil)),
            paymentMethod: .stripe(.afterpayClearpay),
            previousCustomerInput: previousAfterpayCustomerInput
        )
        let afterpayForm = afterpayFactory.make()
        XCTAssert(afterpayForm.validationState == .valid)

        // ...but if the customer previous input was for a card...
        let previousCardCustomerInput = IntentConfirmParams.init(
            params: .paramsWith(
                card: STPFixtures.paymentMethodCardParams(),
                billingDetails: billingDetails,
                metadata: nil),
            type: .stripe(.card)
        )
        // ...the Afterpay form should be blank and invalid, even though the previous input had full billing details
        let afterpayFormWithPreviousCardInput = PaymentSheetFormFactory(
            intent: ._testPaymentIntent(paymentMethodTypes: [.afterpayClearpay]),
            elementsSession: ._testValue(paymentMethodTypes: ["afterpay_clearpay"]),
            configuration: .paymentElement(PaymentSheet.Configuration._testValue_MostPermissive(), customerProvider: CustomerProvider(customer: nil)),
            paymentMethod: .stripe(.afterpayClearpay),
            previousCustomerInput: previousCardCustomerInput
        ).make()
        XCTAssert(afterpayFormWithPreviousCardInput.validationState != .valid)
    }

    func testAppliesPreviousCustomerInput_klarna_country() {
        func makeKlarnaCountry(apiPath: String?, previousCustomerInput: IntentConfirmParams?) -> PaymentMethodElementWrapper<AddressSectionElement> {
            let factory = PaymentSheetFormFactory(
                intent: ._testPaymentIntent(paymentMethodTypes: [.klarna], currency: "eur"),
                elementsSession: ._testValue(paymentMethodTypes: ["klarna"]),
                configuration: .paymentElement(PaymentSheet.Configuration._testValue_MostPermissive(), customerProvider: CustomerProvider(customer: nil)),
                paymentMethod: .stripe(.klarna),
                previousCustomerInput: previousCustomerInput
            )
            return factory.makeBillingAddressSection(defaultFieldsToCollect: .country, countryAPIPath: apiPath)
        }
        let apiPathValues: [String?] = [nil, "billing_details[address][country]"] // Test the same thing with and without an api path
        apiPathValues.forEach { apiPath in
            // Given a klarna country...
            let klarnaCountry = makeKlarnaCountry(apiPath: apiPath, previousCustomerInput: nil)
            // ...with a selection *different* from the default of 0
            klarnaCountry.element.country.select(index: 1)
            // ...using its params as previous customer input to create a new klarna country...
            let previousCustomerInput = klarnaCountry.updateParams(params: IntentConfirmParams(type: .stripe(.klarna)))
            let klarnaCountry_with_previous_customer_input = makeKlarnaCountry(apiPath: apiPath, previousCustomerInput: previousCustomerInput)
            // ...should result in a valid element filled out with the previous customer input
            XCTAssertEqual(klarnaCountry_with_previous_customer_input.element.country.selectedIndex, 1)
            XCTAssertEqual(klarnaCountry_with_previous_customer_input.validationState, .valid)
        }
    }

    func testAppliesPreviousCustomerInput_for_mandate() {
        let expectation = expectation(description: "Load address specs")
        AddressSpecProvider.shared.loadAddressSpecs {
            expectation.fulfill()
        }
        waitForExpectations(timeout: 1)

        // Use PayPal as an example PM, since it is an empty form w/ a mandate iff PI+SFU or SI
        func makePaypalForm(isSettingUp: Bool, previousCustomerInput: IntentConfirmParams?) -> PaymentMethodElement {
            return PaymentSheetFormFactory(
                intent: ._testPaymentIntent(paymentMethodTypes: [.payPal], setupFutureUsage: isSettingUp ? .offSession : .none),
                elementsSession: ._testValue(paymentMethodTypes: ["paypal"]),
                configuration: .paymentElement(PaymentSheet.Configuration._testValue_MostPermissive(), customerProvider: CustomerProvider(customer: nil)),
                paymentMethod: .stripe(.payPal),
                previousCustomerInput: previousCustomerInput
            ).make()
        }

        // 1. nil -> valid Payment form
        // A paypal form for *payment* without previous customer input...
        let paypalForm_payment = makePaypalForm(isSettingUp: false, previousCustomerInput: nil)
        // ...should be valid - it requires no customer input.
        guard let paypalForm_payment_paymentOption = paypalForm_payment.updateParams(params: IntentConfirmParams(type: .stripe(.payPal))) else {
            XCTFail("payment option should be non-nil")
            return
        }
        XCTAssertFalse(paypalForm_payment_paymentOption.didDisplayMandate)

        // 2. valid Payment form -> invalid Setup form
        // Creating a paypal form for *setup* using the old form as previous customer input...
        var paypalForm_setup = makePaypalForm(isSettingUp: true, previousCustomerInput: paypalForm_payment_paymentOption)
        // ...should not be valid...
        XCTAssertNil(paypalForm_setup.updateParams(params: IntentConfirmParams(type: .stripe(.payPal))))
        // ...until the customer has seen the mandate...
        sendEventToSubviews(.viewDidAppear, from: paypalForm_setup.view)
        guard let paypalForm_setup_paymentOption = paypalForm_setup.updateParams(params: IntentConfirmParams(type: .stripe(.payPal))) else {
            XCTFail("payment option should be non-nil")
            return
        }
        XCTAssertTrue(paypalForm_setup_paymentOption.didDisplayMandate)

        // 3. valid Setup form -> valid Setup form
        // Using the form's previous customer input to create another *setup* paypal form...
        paypalForm_setup = makePaypalForm(isSettingUp: true, previousCustomerInput: paypalForm_setup_paymentOption)
        // ...should be valid...
        guard let paypalForm_setup_paymentOption = paypalForm_setup.updateParams(params: IntentConfirmParams(type: .stripe(.payPal))) else {
            XCTFail("payment option should be non-nil")
            return
        }
        XCTAssertTrue(paypalForm_setup_paymentOption.didDisplayMandate)
    }

    func testAlipayDisplaysMandateWhenSettingUp() {
        // Given
        let configuration = PaymentSheet.Configuration._testValue_MostPermissive()

        func makeAlipayForm(intent: Intent) -> PaymentMethodElement {
            PaymentSheetFormFactory(
                intent: intent,
                elementsSession: ._testValue(paymentMethodTypes: ["alipay"]),
                configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
                paymentMethod: .stripe(.alipay)
            ).make()
        }

        // When
        let paymentForm = makeAlipayForm(
            intent: ._testPaymentIntent(paymentMethodTypes: [.alipay])
        )
        let futureUsagePaymentForm = makeAlipayForm(
            intent: ._testPaymentIntent(
                paymentMethodTypes: [.alipay],
                setupFutureUsage: .offSession
            )
        )
        let setupForm = makeAlipayForm(
            intent: ._testSetupIntent(paymentMethodTypes: [.alipay])
        )

        // Then
        XCTAssertNil(paymentForm.getMandateElement())
        let expectedMandate = String(
            format: String.Localized.alipay_mandate_text,
            configuration.merchantDisplayName
        )
        XCTAssertEqual(futureUsagePaymentForm.getMandateElement()?.mandateTextView.textView.text, expectedMandate)
        XCTAssertEqual(setupForm.getMandateElement()?.mandateTextView.textView.text, expectedMandate)
    }

    func testNairaBankTransferShowsMerchantOfRecordTerms() {
        // Given a one-time Naira bank transfer payment
        let form = PaymentSheetFormFactory(
            intent: ._testPaymentIntent(paymentMethodTypes: [.ngBankTransfer]),
            elementsSession: ._testValue(paymentMethodTypes: ["ng_bank_transfer"]),
            configuration: .paymentElement(PaymentSheet.Configuration(), customerProvider: CustomerProvider(customer: nil)),
            paymentMethod: .stripe(.ngBankTransfer)
        ).make()

        // Then the form shows the web disclosure without a future-payment mandate
        let text = form.getMandateElement()?.mandateTextView.textView.attributedText
        let expected = "By confirming your payment, you agree that your transaction will be handled by Global Stack Services Limited as merchant of record and in accordance with their terms of use."
        XCTAssertEqual(text?.string, expected)
        XCTAssertEqual(
            text?.attribute(.link, at: (expected as NSString).range(of: "terms of use").location, effectiveRange: nil) as? URL,
            URL(string: "https://d37ugbyn3rpeym.cloudfront.net/docs/GSSL%20-%20Buyer%20T&Cs%20(Final).pdf")
        )
        XCTAssertFalse(form.collectsUserInput)
        XCTAssertNil(form.updateParams(params: IntentConfirmParams(type: .stripe(.ngBankTransfer))))

        // When the customer sees the disclosure, the payment can be confirmed
        sendEventToSubviews(.viewDidAppear, from: form.view)
        XCTAssertNotNil(form.updateParams(params: IntentConfirmParams(type: .stripe(.ngBankTransfer))))
    }

    func testNairaWalletShowsMerchantOfRecordTerms() {
        // Given a one-time Naira Wallet payment
        let form = PaymentSheetFormFactory(
            intent: ._testPaymentIntent(paymentMethodTypes: [.ngWallet]),
            elementsSession: ._testValue(paymentMethodTypes: ["ng_wallet"]),
            configuration: .paymentElement(PaymentSheet.Configuration(), customerProvider: CustomerProvider(customer: nil)),
            paymentMethod: .stripe(.ngWallet)
        ).make()

        // Then the form shows the exact Web disclosure without a future-payment mandate
        let text = form.getMandateElement()?.mandateTextView.textView.attributedText
        let expected = "By confirming your payment, you agree that your transaction will be handled by Global Stack Services Limited as merchant of record and in accordance with their terms."
        XCTAssertEqual(text?.string, expected)
        XCTAssertEqual(
            text?.attribute(.link, at: (expected as NSString).range(of: "terms").location, effectiveRange: nil) as? URL,
            URL(string: "https://d37ugbyn3rpeym.cloudfront.net/docs/GSSL%20-%20Buyer%20T&Cs%20(Final).pdf")
        )
        XCTAssertFalse(form.collectsUserInput)
        XCTAssertNil(form.updateParams(params: IntentConfirmParams(type: .stripe(.ngWallet))))

        // When the customer sees the disclosure, the payment can be confirmed
        sendEventToSubviews(.viewDidAppear, from: form.view)
        XCTAssertNotNil(form.updateParams(params: IntentConfirmParams(type: .stripe(.ngWallet))))
    }

    func testNairaUSSDShowsMerchantOfRecordTerms() {
        // Given a one-time Naira USSD payment
        let form = PaymentSheetFormFactory(
            intent: ._testPaymentIntent(paymentMethodTypes: [.ngUSSD]),
            elementsSession: ._testValue(paymentMethodTypes: ["ng_ussd"]),
            configuration: .paymentElement(PaymentSheet.Configuration(), customerProvider: CustomerProvider(customer: nil)),
            paymentMethod: .stripe(.ngUSSD)
        ).make()

        // Then the form shows the web disclosure without a future-payment mandate
        let text = form.getMandateElement()?.mandateTextView.textView.attributedText
        let expected = "By confirming your payment, you agree that your transaction will be handled by Global Stack Services Limited as merchant of record and in accordance with their terms of use."
        XCTAssertEqual(text?.string, expected)
        XCTAssertEqual(
            text?.attribute(.link, at: (expected as NSString).range(of: "terms of use").location, effectiveRange: nil) as? URL,
            URL(string: "https://d37ugbyn3rpeym.cloudfront.net/docs/GSSL%20-%20Buyer%20T&Cs%20(Final).pdf")
        )
        XCTAssertFalse(form.collectsUserInput)
        XCTAssertNil(form.updateParams(params: IntentConfirmParams(type: .stripe(.ngUSSD))))

        // When the customer sees the disclosure, the payment can be confirmed
        sendEventToSubviews(.viewDidAppear, from: form.view)
        XCTAssertNotNil(form.updateParams(params: IntentConfirmParams(type: .stripe(.ngUSSD))))
    }

    func testNairaCardShowsMerchantOfRecordTerms() {
        // Given a one-time Naira card payment
        let form = PaymentSheetFormFactory(
            intent: ._testPaymentIntent(paymentMethodTypes: [.ngCard]),
            elementsSession: ._testValue(paymentMethodTypes: ["ng_card"]),
            configuration: .paymentElement(PaymentSheet.Configuration(), customerProvider: CustomerProvider(customer: nil)),
            paymentMethod: .stripe(.ngCard)
        ).make()

        // Then the copy and linked terms match Web Payment Element
        let text = form.getMandateElement()?.mandateTextView.textView.attributedText
        let expected = "By confirming your payment, you agree that your transaction will be handled by Global Stack Services Limited as merchant of record and in accordance with their terms of use."
        XCTAssertEqual(text?.string, expected)
        XCTAssertEqual(
            text?.attribute(.link, at: (expected as NSString).range(of: "terms of use").location, effectiveRange: nil) as? URL,
            URL(string: "https://d37ugbyn3rpeym.cloudfront.net/docs/GSSL%20-%20Buyer%20T&Cs%20(Final).pdf")
        )
        XCTAssertFalse(form.collectsUserInput)
        XCTAssertNil(form.updateParams(params: IntentConfirmParams(type: .stripe(.ngCard))))

        // When the customer sees the disclosure, the payment can be confirmed
        form.getMandateElement()?.mandateTextView.handleEvent(.viewDidAppear)
        XCTAssertNotNil(form.updateParams(params: IntentConfirmParams(type: .stripe(.ngCard))))
    }

    func testNairaCardDefaultsBillingCountryToNigeria() throws {
        // Given Naira card with full billing address collection
        let loadExpectation = expectation(description: "Load address specs")
        AddressSpecProvider.shared.loadAddressSpecs {
            loadExpectation.fulfill()
        }
        waitForExpectations(timeout: 1)
        var configuration = PaymentSheet.Configuration()
        configuration.billingDetailsCollectionConfiguration.address = .full
        let form = PaymentSheetFormFactory(
            intent: ._testPaymentIntent(paymentMethodTypes: [.ngCard]),
            elementsSession: ._testValue(paymentMethodTypes: ["ng_card"]),
            configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
            paymentMethod: .stripe(.ngCard)
        ).make()

        // When the billing address is built
        let address = try XCTUnwrap(
            form.getAllUnwrappedSubElements().compactMap { $0 as? AddressSectionElement }.first
        )

        // Then all countries remain available and Nigeria is the web default
        XCTAssertEqual(Set(address.countryCodes), Set(AddressSpecProvider.shared.countries))
        XCTAssertEqual(address.selectedCountryCode, "NG")
    }

    func testNairaCardPreservesMerchantBillingCountryAndRestrictions() throws {
        // Given a merchant-provided billing country and a restricted country list
        let loadExpectation = expectation(description: "Load address specs")
        AddressSpecProvider.shared.loadAddressSpecs { loadExpectation.fulfill() }
        waitForExpectations(timeout: 1)
        var configuration = PaymentSheet.Configuration()
        configuration.billingDetailsCollectionConfiguration.address = .full
        configuration.billingDetailsCollectionConfiguration.allowedCountries = ["US", "CA"]
        configuration.defaultBillingDetails.address.country = "CA"
        let form = PaymentSheetFormFactory(
            intent: ._testPaymentIntent(paymentMethodTypes: [.ngCard]),
            elementsSession: ._testValue(paymentMethodTypes: ["ng_card"]),
            configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
            paymentMethod: .stripe(.ngCard)
        ).make()

        // Then the Nigeria default does not override the merchant's billing details
        let address = try XCTUnwrap(form.getAllUnwrappedSubElements().compactMap { $0 as? AddressSectionElement }.first)
        XCTAssertEqual(Set(address.countryCodes), Set(["US", "CA"]))
        XCTAssertEqual(address.selectedCountryCode, "CA")
    }

    func testGCashShowsMandateOnlyForFuturePayments() {
        // Given a payment, two ways to request future usage, and a setup intent
        let intents: [Intent] = [
            ._testPaymentIntent(paymentMethodTypes: [.gcash]),
            ._testPaymentIntent(paymentMethodTypes: [.gcash], setupFutureUsage: .offSession),
            ._testPaymentIntent(paymentMethodTypes: [.gcash], paymentMethodOptionsSetupFutureUsage: [.gcash: "off_session"]),
            ._testSetupIntent(paymentMethodTypes: [.gcash]),
        ]
        var configuration = PaymentSheet.Configuration()
        configuration.merchantDisplayName = "Example Merchant"
        for (index, intent) in intents.enumerated() {
            // When the form uses automatic billing collection
            let form = PaymentSheetFormFactory(
                intent: intent,
                elementsSession: ._testValue(paymentMethodTypes: ["gcash"]),
                configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
                paymentMethod: .stripe(.gcash)
            ).make()

            // Then only future payments require the exact web mandate
            XCTAssertFalse(form.collectsUserInput)
            if index == 0 {
                XCTAssertNil(form.getMandateElement())
                XCTAssertNotNil(form.updateParams(params: IntentConfirmParams(type: .stripe(.gcash))))
            } else {
                XCTAssertEqual(
                    form.getMandateElement()?.mandateTextView.textView.text,
                    "By confirming your payment with GCash, you allow Example Merchant to charge your GCash account for future payments in accordance with their terms."
                )
                XCTAssertNil(form.updateParams(params: IntentConfirmParams(type: .stripe(.gcash))))
                sendEventToSubviews(.viewDidAppear, from: form.view)
                XCTAssertNotNil(form.updateParams(params: IntentConfirmParams(type: .stripe(.gcash))))
            }
        }
    }
    func testMonduMatchesPaymentElementCopyWithoutMandate() {
        // Given a one-time Mondu payment with automatic billing collection
        let form = PaymentSheetFormFactory(
            intent: ._testPaymentIntent(paymentMethodTypes: [.mondu]),
            elementsSession: ._testValue(paymentMethodTypes: ["mondu"]),
            configuration: .paymentElement(PaymentSheet.Configuration(), customerProvider: CustomerProvider(customer: nil)),
            paymentMethod: .stripe(.mondu)
        ).make()

        // Then the form uses the same selection copy as the web Payment Element
        let labels = form.getAllUnwrappedSubElements()
            .compactMap { $0 as? SubtitleElement }
            .flatMap { [$0.view] + $0.view.subviews }
            .compactMap { ($0 as? UILabel)?.text }
        XCTAssertEqual(labels, ["Invoice payment for business buyers."])
        XCTAssertFalse(form.collectsUserInput)
        XCTAssertNil(form.getMandateElement())
        XCTAssertNotNil(form.updateParams(params: IntentConfirmParams(type: .stripe(.mondu))))
    }

    func testMonduDefaultsBillingCountryToLocale() throws {
        // Given Mondu with full billing address collection
        let loadExpectation = expectation(description: "Load address specs")
        AddressSpecProvider.shared.loadAddressSpecs {
            loadExpectation.fulfill()
        }
        waitForExpectations(timeout: 1)
        var configuration = PaymentSheet.Configuration()
        configuration.billingDetailsCollectionConfiguration.address = .full
        let form = PaymentSheetFormFactory(
            intent: ._testPaymentIntent(paymentMethodTypes: [.mondu]),
            elementsSession: ._testValue(paymentMethodTypes: ["mondu"]),
            configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
            paymentMethod: .stripe(.mondu)
        ).make()

        // When reading the billing address countries
        let address = try XCTUnwrap(
            form.getAllUnwrappedSubElements().compactMap { $0 as? AddressSectionElement }.first
        )

        // Then all countries remain available and the country follows the user's locale
        XCTAssertEqual(Set(address.countryCodes), Set(AddressSpecProvider.shared.countries))
        let localeCountry = Locale.current.stp_regionCode ?? ""
        XCTAssertEqual(address.selectedCountryCode, address.countryCodes.contains(localeCountry) ? localeCountry : address.countryCodes[0])
    }

    func testTouchNGoShowsMandateOnlyForFuturePayments() {
        // Given a payment, two ways to request future usage, and a setup intent
        let intents: [Intent] = [
            ._testPaymentIntent(paymentMethodTypes: [.touchNGo]),
            ._testPaymentIntent(paymentMethodTypes: [.touchNGo], setupFutureUsage: .offSession),
            ._testPaymentIntent(paymentMethodTypes: [.touchNGo], paymentMethodOptionsSetupFutureUsage: [.touchNGo: "off_session"]),
            ._testSetupIntent(paymentMethodTypes: [.touchNGo]),
        ]
        var configuration = PaymentSheet.Configuration()
        configuration.merchantDisplayName = "Example Merchant"
        for (index, intent) in intents.enumerated() {
            // When the form uses automatic billing collection
            let form = PaymentSheetFormFactory(
                intent: intent,
                elementsSession: ._testValue(paymentMethodTypes: ["touch_n_go"]),
                configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
                paymentMethod: .stripe(.touchNGo)
            ).make()

            // Then only future payments require the exact Web Payment Element mandate
            XCTAssertFalse(form.collectsUserInput)
            if index == 0 {
                XCTAssertNil(form.getMandateElement())
                XCTAssertNotNil(form.updateParams(params: IntentConfirmParams(type: .stripe(.touchNGo))))
            } else {
                XCTAssertEqual(
                    form.getMandateElement()?.mandateTextView.textView.text,
                    "By confirming your payment with Touch 'n Go, you allow Example Merchant to charge your Touch 'n Go account for future payments in accordance with their terms."
                )
                XCTAssertNil(form.updateParams(params: IntentConfirmParams(type: .stripe(.touchNGo))))
                sendEventToSubviews(.viewDidAppear, from: form.view)
                XCTAssertNotNil(form.updateParams(params: IntentConfirmParams(type: .stripe(.touchNGo))))
            }
        }
    }
    func testTrueMoneyShowsMandateOnlyForFuturePayments() {
        // Given a payment, two ways to request future usage, and a setup intent
        let intents: [Intent] = [
            ._testPaymentIntent(paymentMethodTypes: [.trueMoney]),
            ._testPaymentIntent(paymentMethodTypes: [.trueMoney], setupFutureUsage: .offSession),
            ._testPaymentIntent(paymentMethodTypes: [.trueMoney], paymentMethodOptionsSetupFutureUsage: [.trueMoney: "off_session"]),
            ._testSetupIntent(paymentMethodTypes: [.trueMoney]),
        ]
        var configuration = PaymentSheet.Configuration()
        configuration.merchantDisplayName = "Example Merchant"
        for (index, intent) in intents.enumerated() {
            // When the form uses automatic billing collection
            let form = PaymentSheetFormFactory(
                intent: intent,
                elementsSession: ._testValue(paymentMethodTypes: ["truemoney"]),
                configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
                paymentMethod: .stripe(.trueMoney)
            ).make()

            // Then only future payments require the exact Web Payment Element mandate
            XCTAssertFalse(form.collectsUserInput)
            if index == 0 {
                XCTAssertNil(form.getMandateElement())
                XCTAssertNotNil(form.updateParams(params: IntentConfirmParams(type: .stripe(.trueMoney))))
            } else {
                XCTAssertEqual(
                    form.getMandateElement()?.mandateTextView.textView.text,
                    "By confirming your payment with TrueMoney, you allow Example Merchant to charge your TrueMoney account for future payments in accordance with their terms."
                )
                XCTAssertNil(form.updateParams(params: IntentConfirmParams(type: .stripe(.trueMoney))))
                sendEventToSubviews(.viewDidAppear, from: form.view)
                XCTAssertNotNil(form.updateParams(params: IntentConfirmParams(type: .stripe(.trueMoney))))
            }
        }
    }

    func testTrueMoneyRestrictsBillingCountryToThailand() throws {
        // Given TrueMoney with full billing address collection
        let loadExpectation = expectation(description: "Load address specs")
        AddressSpecProvider.shared.loadAddressSpecs {
            loadExpectation.fulfill()
        }
        waitForExpectations(timeout: 1)
        var configuration = PaymentSheet.Configuration()
        configuration.billingDetailsCollectionConfiguration.address = .full
        let form = PaymentSheetFormFactory(
            intent: ._testPaymentIntent(paymentMethodTypes: [.trueMoney]),
            elementsSession: ._testValue(paymentMethodTypes: ["truemoney"]),
            configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
            paymentMethod: .stripe(.trueMoney)
        ).make()

        // When reading the billing address countries
        let address = try XCTUnwrap(
            form.getAllUnwrappedSubElements().compactMap { $0 as? AddressSectionElement }.first
        )

        // Then the form matches Web's Thailand-only policy and default
        XCTAssertEqual(address.countryCodes, ["TH"])
        XCTAssertEqual(address.selectedCountryCode, "TH")
    }

    func testTouchNGoRestrictsBillingCountryToMalaysia() throws {
        // Given Touch 'n Go with full billing address collection
        let loadExpectation = expectation(description: "Load address specs")
        AddressSpecProvider.shared.loadAddressSpecs {
            loadExpectation.fulfill()
        }
        waitForExpectations(timeout: 1)
        var configuration = PaymentSheet.Configuration()
        configuration.billingDetailsCollectionConfiguration.address = .full
        let form = PaymentSheetFormFactory(
            intent: ._testPaymentIntent(paymentMethodTypes: [.touchNGo]),
            elementsSession: ._testValue(paymentMethodTypes: ["touch_n_go"]),
            configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
            paymentMethod: .stripe(.touchNGo)
        ).make()

        // When reading the billing address countries
        let address = try XCTUnwrap(
            form.getAllUnwrappedSubElements().compactMap { $0 as? AddressSectionElement }.first
        )

        // Then the form matches Web's Malaysia-only policy and default
        XCTAssertEqual(address.countryCodes, ["MY"])
        XCTAssertEqual(address.selectedCountryCode, "MY")
    }

    func testGCashRestrictsBillingCountryToPhilippines() throws {
        // Given GCash with full billing address collection
        var configuration = PaymentSheet.Configuration()
        configuration.billingDetailsCollectionConfiguration.address = .full
        let form = PaymentSheetFormFactory(
            intent: ._testPaymentIntent(paymentMethodTypes: [.gcash]),
            elementsSession: ._testValue(paymentMethodTypes: ["gcash"]),
            configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
            paymentMethod: .stripe(.gcash)
        ).make()

        // When reading the billing address countries
        let address = try XCTUnwrap(
            form.getAllUnwrappedSubElements().compactMap { $0 as? AddressSectionElement }.first
        )

        // Then the form matches web Payment Element's PH-only policy and default
        XCTAssertEqual(address.countryCodes, ["PH"])
        XCTAssertEqual(address.selectedCountryCode, "PH")
    }

    func testGoPayUsesHostedAuthorizationWithoutNativeMandate() {
        // Given a GoPay PaymentIntent
        let intent = Intent._testPaymentIntent(paymentMethodTypes: [.goPay])

        // When the form uses automatic billing collection
        let form = PaymentSheetFormFactory(
            intent: intent,
            elementsSession: ._testValue(paymentMethodTypes: ["gopay"]),
            configuration: .paymentElement(PaymentSheet.Configuration(), customerProvider: CustomerProvider(customer: nil)),
            paymentMethod: .stripe(.goPay)
        ).make()

        // Then account linking and consent remain in the hosted flow, as on web
        XCTAssertFalse(form.collectsUserInput)
        XCTAssertNil(form.getMandateElement())
        XCTAssertNotNil(form.updateParams(params: IntentConfirmParams(type: .stripe(.goPay))))
    }
    func testQRISUsesHostedAuthorizationWithoutNativeMandate() {
        // Given a one-time QRIS payment
        let intents: [Intent] = [
            ._testPaymentIntent(paymentMethodTypes: [.qris]),
        ]
        for intent in intents {
            // When the form uses automatic billing collection
            let form = PaymentSheetFormFactory(
                intent: intent,
                elementsSession: ._testValue(paymentMethodTypes: ["qris"]),
                configuration: .paymentElement(PaymentSheet.Configuration(), customerProvider: CustomerProvider(customer: nil)),
                paymentMethod: .stripe(.qris)
            ).make()

            // Then the hosted flow owns authorization and the native form needs no mandate
            XCTAssertFalse(form.collectsUserInput)
            XCTAssertNil(form.getMandateElement())
            XCTAssertNotNil(form.updateParams(params: IntentConfirmParams(type: .stripe(.qris))))
        }
    }

    func testQRISRestrictsBillingCountryToWebSupportedCountries() throws {
        // Given QRIS with full billing address collection
        var configuration = PaymentSheet.Configuration()
        configuration.billingDetailsCollectionConfiguration.address = .full
        let form = PaymentSheetFormFactory(
            intent: ._testPaymentIntent(paymentMethodTypes: [.qris]),
            elementsSession: ._testValue(paymentMethodTypes: ["qris"]),
            configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
            paymentMethod: .stripe(.qris)
        ).make()

        // When the billing address is built
        let address = try XCTUnwrap(
            form.getAllUnwrappedSubElements().compactMap { $0 as? AddressSectionElement }.first
        )

        // Then the country choices and default match web Payment Element
        XCTAssertEqual(address.countryCodes, ["ID", "US"])
        XCTAssertEqual(address.selectedCountryCode, "US")
    }

    func testQRISBillingCountriesRespectMerchantRestrictions() throws {
        // Given QRIS with merchant countries that only overlap in Indonesia
        var configuration = PaymentSheet.Configuration()
        configuration.billingDetailsCollectionConfiguration.address = .full
        configuration.billingDetailsCollectionConfiguration.allowedCountries = ["ID", "CA"]
        let form = PaymentSheetFormFactory(
            intent: ._testPaymentIntent(paymentMethodTypes: [.qris]),
            elementsSession: ._testValue(paymentMethodTypes: ["qris"]),
            configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
            paymentMethod: .stripe(.qris)
        ).make()

        // When the billing address is built
        let address = try XCTUnwrap(
            form.getAllUnwrappedSubElements().compactMap { $0 as? AddressSectionElement }.first
        )

        // Then only Indonesia is offered and selected
        XCTAssertEqual(address.countryCodes, ["ID"])
        XCTAssertEqual(address.selectedCountryCode, "ID")
    }

    func testQRISBillingCountriesWithNoOverlapUseMerchantCountries() throws {
        // Given QRIS with merchant billing countries that exclude both supported countries
        var configuration = PaymentSheet.Configuration()
        configuration.billingDetailsCollectionConfiguration.address = .full
        configuration.billingDetailsCollectionConfiguration.allowedCountries = ["CA"]
        STPAssertTestUtil.shouldSuppressNextSTPAlert = true
        let form = PaymentSheetFormFactory(
            intent: ._testPaymentIntent(paymentMethodTypes: [.qris]),
            elementsSession: ._testValue(paymentMethodTypes: ["qris"]),
            configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
            paymentMethod: .stripe(.qris)
        ).make()

        // When the billing address is built
        let address = try XCTUnwrap(
            form.getAllUnwrappedSubElements().compactMap { $0 as? AddressSectionElement }.first
        )

        // Then the picker falls back to the merchant's allowed countries
        XCTAssertEqual(STPAssertTestUtil.lastAssertMessage, "Merchant billing countries do not overlap with the payment method's supported countries.")
        XCTAssertEqual(address.countryCodes, ["CA"])
        XCTAssertEqual(address.selectedCountryCode, "CA")
    }

    func testShopeePayUsesHostedAuthorizationWithoutNativeMandate() {
        // Given a one-time ShopeePay payment
        let intents: [Intent] = [
            ._testPaymentIntent(paymentMethodTypes: [.shopeePay]),
        ]
        for intent in intents {
            // When the form uses automatic billing collection
            let form = PaymentSheetFormFactory(
                intent: intent,
                elementsSession: ._testValue(paymentMethodTypes: ["shopeepay"]),
                configuration: .paymentElement(PaymentSheet.Configuration(), customerProvider: CustomerProvider(customer: nil)),
                paymentMethod: .stripe(.shopeePay)
            ).make()

            // Then account linking and consent remain in the hosted flow, as on web
            XCTAssertFalse(form.collectsUserInput)
            XCTAssertNil(form.getMandateElement())
            XCTAssertNotNil(form.updateParams(params: IntentConfirmParams(type: .stripe(.shopeePay))))
        }
    }

    func testShopeePayRestrictsBillingCountryToWebSupportedCountries() throws {
        // Given ShopeePay with full billing address collection
        var configuration = PaymentSheet.Configuration()
        configuration.billingDetailsCollectionConfiguration.address = .full
        let form = PaymentSheetFormFactory(
            intent: ._testPaymentIntent(paymentMethodTypes: [.shopeePay]),
            elementsSession: ._testValue(paymentMethodTypes: ["shopeepay"]),
            configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
            paymentMethod: .stripe(.shopeePay)
        ).make()

        // When the billing address is built
        let address = try XCTUnwrap(
            form.getAllUnwrappedSubElements().compactMap { $0 as? AddressSectionElement }.first
        )

        // Then the country choices and default match web Payment Element
        XCTAssertEqual(address.countryCodes, ["ID", "US"])
        XCTAssertEqual(address.selectedCountryCode, "US")
    }
    func testMomoUsesHostedAuthorizationWithoutNativeMandate() {
        // Given a MoMo PaymentIntent
        let intent = Intent._testPaymentIntent(paymentMethodTypes: [.momo])

        // When the form uses automatic billing collection
        let form = PaymentSheetFormFactory(
            intent: intent,
            elementsSession: ._testValue(paymentMethodTypes: ["momo"]),
            configuration: .paymentElement(PaymentSheet.Configuration(), customerProvider: CustomerProvider(customer: nil)),
            paymentMethod: .stripe(.momo)
        ).make()

        // Then account linking and consent remain in the hosted flow, as on web
        XCTAssertFalse(form.collectsUserInput)
        XCTAssertNil(form.getMandateElement())
        XCTAssertNotNil(form.updateParams(params: IntentConfirmParams(type: .stripe(.momo))))
    }
    func testKakaoPayDisplaysMandateWhenSettingUp() {
        // Given
        let configuration = PaymentSheet.Configuration._testValue_MostPermissive()

        func makeKakaoPayForm(intent: Intent) -> PaymentMethodElement {
            PaymentSheetFormFactory(
                intent: intent,
                elementsSession: ._testValue(paymentMethodTypes: ["kakao_pay"]),
                configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
                paymentMethod: .stripe(.kakaoPay)
            ).make()
        }

        // When
        let paymentForm = makeKakaoPayForm(
            intent: ._testPaymentIntent(paymentMethodTypes: [.kakaoPay])
        )
        let futureUsagePaymentForm = makeKakaoPayForm(
            intent: ._testPaymentIntent(
                paymentMethodTypes: [.kakaoPay],
                setupFutureUsage: .offSession
            )
        )
        let setupForm = makeKakaoPayForm(
            intent: ._testSetupIntent(paymentMethodTypes: [.kakaoPay])
        )

        // Then
        XCTAssertNil(paymentForm.getMandateElement())
        let expectedMandate = String(
            format: String.Localized.korean_payment_method_mandate_text,
            configuration.merchantDisplayName
        )
        XCTAssertEqual(futureUsagePaymentForm.getMandateElement()?.mandateTextView.textView.text, expectedMandate)
        XCTAssertEqual(setupForm.getMandateElement()?.mandateTextView.textView.text, expectedMandate)
    }

    func testNaverPayDisplaysMandateWhenSettingUp() {
        // Given
        let configuration = PaymentSheet.Configuration._testValue_MostPermissive()

        func makeNaverPayForm(intent: Intent) -> PaymentMethodElement {
            PaymentSheetFormFactory(
                intent: intent,
                elementsSession: ._testValue(paymentMethodTypes: ["naver_pay"]),
                configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
                paymentMethod: .stripe(.naverPay)
            ).make()
        }

        // When
        let paymentForm = makeNaverPayForm(
            intent: ._testPaymentIntent(paymentMethodTypes: [.naverPay])
        )
        let futureUsagePaymentForm = makeNaverPayForm(
            intent: ._testPaymentIntent(
                paymentMethodTypes: [.naverPay],
                setupFutureUsage: .offSession
            )
        )
        let setupForm = makeNaverPayForm(
            intent: ._testSetupIntent(paymentMethodTypes: [.naverPay])
        )

        // Then
        XCTAssertNil(paymentForm.getMandateElement())
        let expectedMandate = String(
            format: String.Localized.korean_payment_method_mandate_text,
            configuration.merchantDisplayName
        )
        XCTAssertEqual(futureUsagePaymentForm.getMandateElement()?.mandateTextView.textView.text, expectedMandate)
        XCTAssertEqual(setupForm.getMandateElement()?.mandateTextView.textView.text, expectedMandate)
    }

    func testKoreanCardsDisplaysMandateWhenSettingUp() {
        // Given
        let configuration = PaymentSheet.Configuration._testValue_MostPermissive()

        func makeKoreanCardsForm(intent: Intent) -> PaymentMethodElement {
            PaymentSheetFormFactory(
                intent: intent,
                elementsSession: ._testValue(paymentMethodTypes: ["kr_card"]),
                configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
                paymentMethod: .stripe(.krCard)
            ).make()
        }

        // When
        let paymentForm = makeKoreanCardsForm(
            intent: ._testPaymentIntent(paymentMethodTypes: [.krCard])
        )
        let futureUsagePaymentForm = makeKoreanCardsForm(
            intent: ._testPaymentIntent(
                paymentMethodTypes: [.krCard],
                setupFutureUsage: .offSession
            )
        )
        let setupForm = makeKoreanCardsForm(
            intent: ._testSetupIntent(paymentMethodTypes: [.krCard])
        )

        // Then
        XCTAssertNil(paymentForm.getMandateElement())
        let expectedMandate = String(
            format: String.Localized.korean_payment_method_mandate_text,
            configuration.merchantDisplayName
        )
        XCTAssertEqual(futureUsagePaymentForm.getMandateElement()?.mandateTextView.textView.text, expectedMandate)
        XCTAssertEqual(setupForm.getMandateElement()?.mandateTextView.textView.text, expectedMandate)
    }
    func testCheckoutSessionSetupFutureUsage_appliesMandateBehavior() {
        func makeCheckoutSessionPayPalForm(
            setupFutureUsage: String? = nil,
            paymentMethodOptions: [String: Any]? = nil,
            previousCustomerInput: IntentConfirmParams? = nil
        ) -> PaymentMethodElement {
            var json = CheckoutTestHelpers.makeSessionJSON([
                "id": "cs_test_paypal",
                "ordered_payment_method_types_and_wallets": ["paypal"],
                "customer": ["id": "cus_123"],
            ])
            if let setupFutureUsage {
                json["setup_future_usage_for_payment_method_type"] = ["paypal": setupFutureUsage]
            }
            if let paymentMethodOptions {
                json["payment_method_options"] = paymentMethodOptions
            }
            let checkoutSession = try! CheckoutClientAPIResponse.decode(fromAPIResponse: json)
            return PaymentSheetFormFactory(
                intent: .checkout(checkoutSession.makePublicSession()),
                elementsSession: ._testValue(paymentMethodTypes: ["paypal"]),
                configuration: .paymentElement(PaymentSheet.Configuration._testValue_MostPermissive(), customerProvider: CustomerProvider(checkoutSession: checkoutSession.makePublicSession())),
                paymentMethod: .stripe(.payPal),
                previousCustomerInput: previousCustomerInput
            ).make()
        }

        let paymentForm = makeCheckoutSessionPayPalForm()
        guard let paymentOption = paymentForm.updateParams(params: IntentConfirmParams(type: .stripe(.payPal))) else {
            XCTFail("payment option should be non-nil")
            return
        }
        XCTAssertFalse(paymentOption.didDisplayMandate)

        var setupFutureUsageForm = makeCheckoutSessionPayPalForm(
            setupFutureUsage: "off_session",
            previousCustomerInput: paymentOption
        )
        XCTAssertNil(setupFutureUsageForm.updateParams(params: IntentConfirmParams(type: .stripe(.payPal))))
        sendEventToSubviews(.viewDidAppear, from: setupFutureUsageForm.view)
        guard let setupFutureUsageOption = setupFutureUsageForm.updateParams(params: IntentConfirmParams(type: .stripe(.payPal))) else {
            XCTFail("payment option should be non-nil")
            return
        }
        XCTAssertTrue(setupFutureUsageOption.didDisplayMandate)
    }

    // MARK: - Helpers

    func addressSpecProvider(countries: [String]) -> AddressSpecProvider {
        let addressSpecProvider = AddressSpecProvider()
        let specs = [
            "US": AddressSpec(
                format: "%N%n%O%n%A%n%C, %S %Z",
                require: "ACSZ",
                cityNameType: nil,
                stateNameType: .state,
                zip: "\\d{5}",
                zipNameType: .zip
            ),
            "FR": AddressSpec(
                format: "%O%n%N%n%A%n%Z %C",
                require: "ACZ",
                cityNameType: nil,
                stateNameType: nil,
                zip: "\\d{2} ?\\d{3}",
                zipNameType: nil
            ),
        ]
        let filteredSpecs = specs.filter { countries.contains($0.key) }
        addressSpecProvider.addressSpecs = filteredSpecs
        return addressSpecProvider
    }

    // MARK: - AllowedCountries Tests

    func testMakeBillingAddressSectionIfNecessary_withAllowedCountries_emptySet() {
        var configuration = PaymentSheet.Configuration()
        configuration.billingDetailsCollectionConfiguration.address = .full
        configuration.billingDetailsCollectionConfiguration.allowedCountries = []  // Empty set should allow all countries

        let factory = PaymentSheetFormFactory(
            intent: ._testPaymentIntent(paymentMethodTypes: [.card]),
            elementsSession: ._testCardValue(),
            configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
            paymentMethod: .stripe(.card)
        )

        let billingSection = factory.makeBillingAddressSectionIfNecessary(requiredByPaymentMethod: false)
        XCTAssertNotNil(billingSection)

        // Verify the address section was created with no country filtering (nil countries parameter)
        if let addressWrapper = billingSection as? PaymentMethodElementWrapper<AddressSectionElement> {
            // The underlying AddressSectionElement should not have country filtering when allowedCountries is empty
            XCTAssertNotNil(addressWrapper.element)
            XCTAssert(addressWrapper.element.countryCodes.count > 50) // afaik there are at least 50
        } else {
            XCTFail("Expected PaymentMethodElementWrapper<AddressSectionElement>")
        }
    }

    func testMakeBillingAddressSectionIfNecessary_withAllowedCountries_specificCountries() {
        var configuration = PaymentSheet.Configuration()
        configuration.billingDetailsCollectionConfiguration.address = .full
        configuration.billingDetailsCollectionConfiguration.allowedCountries = ["US", "CA", "GB"]

        let factory = PaymentSheetFormFactory(
            intent: ._testPaymentIntent(paymentMethodTypes: [.card]),
            elementsSession: ._testCardValue(),
            configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
            paymentMethod: .stripe(.card)
        )

        let billingSection = factory.makeBillingAddressSectionIfNecessary(requiredByPaymentMethod: false)
        XCTAssertNotNil(billingSection)

        // Verify the address section was created with country filtering
        if let addressWrapper = billingSection as? PaymentMethodElementWrapper<AddressSectionElement> {
            XCTAssertNotNil(addressWrapper.element)
            XCTAssertEqual(Set(addressWrapper.element.countryCodes), Set(["US", "CA", "GB"]))
        } else {
            XCTFail("Expected PaymentMethodElementWrapper<AddressSectionElement>")
        }
    }

    func testMakeBillingAddressSectionIfNecessary_withAllowedCountries_addressNever() {
        var configuration = PaymentSheet.Configuration()
        configuration.billingDetailsCollectionConfiguration.address = .never
        configuration.billingDetailsCollectionConfiguration.allowedCountries = ["US", "CA"]

        let factory = PaymentSheetFormFactory(
            intent: ._testPaymentIntent(paymentMethodTypes: [.card]),
            elementsSession: ._testCardValue(),
            configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
            paymentMethod: .stripe(.card)
        )

        let billingSection = factory.makeBillingAddressSectionIfNecessary(requiredByPaymentMethod: false)
        XCTAssertNil(billingSection)  // Should be nil when address collection is .never
    }

    func testMakeBillingAddressSectionIfNecessary_withAllowedCountries_automaticRequired() {
        var configuration = PaymentSheet.Configuration()
        configuration.billingDetailsCollectionConfiguration.address = .automatic
        configuration.billingDetailsCollectionConfiguration.allowedCountries = ["US", "CA"]

        let factory = PaymentSheetFormFactory(
            intent: ._testPaymentIntent(paymentMethodTypes: [.card]),
            elementsSession: ._testCardValue(),
            configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
            paymentMethod: .stripe(.card)
        )

        // When address is .automatic and payment method requires it
        let billingSectionRequired = factory.makeBillingAddressSectionIfNecessary(requiredByPaymentMethod: true)
        XCTAssertNotNil(billingSectionRequired)

        // When address is .automatic and payment method doesn't require it
        let billingSectionNotRequired = factory.makeBillingAddressSectionIfNecessary(requiredByPaymentMethod: false)
        XCTAssertNil(billingSectionNotRequired)
    }

    func testMakeCard_withAllowedCountries() {
        var configuration = PaymentSheet.Configuration()
        configuration.billingDetailsCollectionConfiguration.address = .full
        configuration.billingDetailsCollectionConfiguration.allowedCountries = ["US", "CA", "GB"]

        let factory = PaymentSheetFormFactory(
            intent: ._testPaymentIntent(paymentMethodTypes: [.card]),
            elementsSession: ._testCardValue(),
            configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
            paymentMethod: .stripe(.card)
        )

        let form = factory.makeCard()
        XCTAssertNotNil(form)

        // Verify form contains elements
        guard let formElement = form as? FormElement else {
            XCTFail("Expected FormElement")
            return
        }

        // Should contain billing address section with country filtering
        let hasBillingAddress = formElement.elements.contains { element in
            return element is PaymentMethodElementWrapper<AddressSectionElement>
        }
        XCTAssertTrue(hasBillingAddress, "Card form should contain billing address section when address collection is .full")
    }

    func testMakeCard_withAllowedCountries_automatic() {
        var configuration = PaymentSheet.Configuration()
        configuration.billingDetailsCollectionConfiguration.address = .automatic
        configuration.billingDetailsCollectionConfiguration.allowedCountries = ["US", "CA"]

        let factory = PaymentSheetFormFactory(
            intent: ._testPaymentIntent(paymentMethodTypes: [.card]),
            elementsSession: ._testCardValue(),
            configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
            paymentMethod: .stripe(.card)
        )

        let form = factory.makeCard()
        XCTAssertNotNil(form)

        // Should contain billing address section since cards typically require postal code collection
        guard let formElement = form as? FormElement else {
            XCTFail("Expected FormElement")
            return
        }

        let hasBillingAddress = formElement.elements.contains { element in
            return element is PaymentMethodElementWrapper<AddressSectionElement>
        }
        XCTAssertTrue(hasBillingAddress, "Card form should contain billing address section when address collection is .automatic")
    }

    func testMakeBLIK_withAllowedCountries() {
        var configuration = PaymentSheet.Configuration()
        configuration.billingDetailsCollectionConfiguration.address = .full
        configuration.billingDetailsCollectionConfiguration.allowedCountries = ["US", "CA", "PL"]

        let factory = PaymentSheetFormFactory(
            intent: ._testPaymentIntent(paymentMethodTypes: [.blik]),
            elementsSession: ._testCardValue(),
            configuration: .paymentElement(configuration, customerProvider: CustomerProvider(customer: configuration.customer)),
            paymentMethod: .stripe(.blik)
        )

        let form = factory.makeBLIK()
        XCTAssertNotNil(form)

        // Verify form contains billing address section when address collection is .full
        let hasBillingAddress = form.elements.contains { element in
            return element is PaymentMethodElementWrapper<AddressSectionElement>
        }
        XCTAssertTrue(hasBillingAddress, "BLIK form should contain billing address section when address collection is .full")
    }

    // MARK: - Saved Payment Method Country Filtering Tests

    func testSavedPaymentMethods_countryFiltering_emptyAllowedCountries() {
        // Create test payment methods with different billing countries
        let pmUS = STPPaymentMethod._testCard(id: "pm_test_us", country: "US")
        let pmCA = STPPaymentMethod._testCard(id: "pm_test_ca", country: "CA")
        let savedPaymentMethods = [pmUS, pmCA]

        // Configuration with empty allowedCountries (should show all)
        var configuration = PaymentSheet.Configuration()
        configuration.billingDetailsCollectionConfiguration.allowedCountries = []

        // Both payment methods should be included when allowedCountries is empty
        let filteredPMs = savedPaymentMethods.filter { paymentMethod in
            let allowedCountries = configuration.billingDetailsCollectionConfiguration.allowedCountries
            guard !allowedCountries.isEmpty else { return true }

            guard let billingCountry = paymentMethod.billingDetails?.address?.country else {
                return false
            }

            return allowedCountries.contains(billingCountry)
        }

        XCTAssertEqual(filteredPMs.count, 2, "Empty allowedCountries should show all payment methods")
        XCTAssertTrue(filteredPMs.contains { $0.stripeId == "pm_test_us" })
        XCTAssertTrue(filteredPMs.contains { $0.stripeId == "pm_test_ca" })
    }

    func testSavedPaymentMethods_countryFiltering_specificCountries() {
        // Create test payment methods with different billing countries
        let pmUS = STPPaymentMethod._testCard(id: "pm_test_us", country: "US")
        let pmCA = STPPaymentMethod._testCard(id: "pm_test_ca", country: "CA")
        let pmGB = STPPaymentMethod._testCard(id: "pm_test_gb", country: "GB")
        let savedPaymentMethods = [pmUS, pmCA, pmGB]

        // Configuration allowing only US and CA
        var configuration = PaymentSheet.Configuration()
        configuration.billingDetailsCollectionConfiguration.allowedCountries = ["US", "CA"]

        // Filter payment methods using PaymentSheetLoader logic
        let filteredPMs = savedPaymentMethods.filter {
            PaymentSheetLoader.shouldIncludePaymentMethod($0, allowedCountries: configuration.billingDetailsCollectionConfiguration.allowedCountries)
        }

        XCTAssertEqual(filteredPMs.count, 2, "Should only show payment methods from allowed countries")
        XCTAssertTrue(filteredPMs.contains { $0.stripeId == "pm_test_us" })
        XCTAssertTrue(filteredPMs.contains { $0.stripeId == "pm_test_ca" })
        XCTAssertFalse(filteredPMs.contains { $0.stripeId == "pm_test_gb" })
    }

    func testSavedPaymentMethods_countryFiltering_withNilBillingDetails() {
        // Create payment methods with various billing details scenarios
        let pmWithCountry = STPPaymentMethod._testCard(id: "pm_with_country", country: "US")
        let pmWithoutBillingDetails = STPPaymentMethod._testCard(id: "pm_no_billing", country: nil)
        let savedPaymentMethods = [pmWithCountry, pmWithoutBillingDetails]

        // Configuration allowing only US
        var configuration = PaymentSheet.Configuration()
        configuration.billingDetailsCollectionConfiguration.allowedCountries = ["US"]

        // Filter payment methods using the same logic as PaymentSheetLoader
        let filteredPMs = savedPaymentMethods.filter { paymentMethod in
            let allowedCountries = configuration.billingDetailsCollectionConfiguration.allowedCountries
            guard !allowedCountries.isEmpty else { return true }

            guard let billingCountry = paymentMethod.billingDetails?.address?.country else {
                // Hide payment methods without billing country data when filtering is active
                return false
            }

            return allowedCountries.contains(billingCountry)
        }

        // Should show only: pmWithCountry (US), hide PMs without country data
        XCTAssertEqual(filteredPMs.count, 1, "Should show only US payment method, hide those without country data")
        XCTAssertTrue(filteredPMs.contains { $0.stripeId == "pm_with_country" })
        XCTAssertFalse(filteredPMs.contains { $0.stripeId == "pm_no_billing" })
    }

    func testSavedPaymentMethods_countryFiltering_excludesDisallowedCountry() {
        // Create payment methods from different countries
        let pmUS = STPPaymentMethod._testCard(id: "pm_test_us", country: "US")
        let pmDE = STPPaymentMethod._testCard(id: "pm_test_de", country: "DE")
        let pmJP = STPPaymentMethod._testCard(id: "pm_test_jp", country: "JP")
        let savedPaymentMethods = [pmUS, pmDE, pmJP]

        // Configuration allowing only US and DE
        var configuration = PaymentSheet.Configuration()
        configuration.billingDetailsCollectionConfiguration.allowedCountries = ["US", "DE"]

        // Filter payment methods using PaymentSheetLoader logic
        let filteredPMs = savedPaymentMethods.filter {
            PaymentSheetLoader.shouldIncludePaymentMethod($0, allowedCountries: configuration.billingDetailsCollectionConfiguration.allowedCountries)
        }

        XCTAssertEqual(filteredPMs.count, 2, "Should exclude JP payment method")
        XCTAssertTrue(filteredPMs.contains { $0.stripeId == "pm_test_us" })
        XCTAssertTrue(filteredPMs.contains { $0.stripeId == "pm_test_de" })
        XCTAssertFalse(filteredPMs.contains { $0.stripeId == "pm_test_jp" })
    }

    func testSavedPaymentMethods_countryFiltering_singleCountryAllowed() {
        // Create payment methods from different countries
        let pmUS = STPPaymentMethod._testCard(id: "pm_test_us", country: "US")
        let pmCA = STPPaymentMethod._testCard(id: "pm_test_ca", country: "CA")
        let savedPaymentMethods = [pmUS, pmCA]

        // Configuration allowing only US
        var configuration = PaymentSheet.Configuration()
        configuration.billingDetailsCollectionConfiguration.allowedCountries = ["US"]

        // Filter payment methods using PaymentSheetLoader logic
        let filteredPMs = savedPaymentMethods.filter {
            PaymentSheetLoader.shouldIncludePaymentMethod($0, allowedCountries: configuration.billingDetailsCollectionConfiguration.allowedCountries)
        }

        XCTAssertEqual(filteredPMs.count, 1, "Should only show US payment method")
        XCTAssertTrue(filteredPMs.contains { $0.stripeId == "pm_test_us" })
        XCTAssertFalse(filteredPMs.contains { $0.stripeId == "pm_test_ca" })
    }

}
