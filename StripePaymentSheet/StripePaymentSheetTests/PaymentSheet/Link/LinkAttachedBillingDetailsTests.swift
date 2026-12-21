//
//  LinkAttachedBillingDetailsTests.swift
//  StripePaymentSheetTests
//

import XCTest

@testable @_spi(InternalOnlyAPI) import StripeCore
@testable @_spi(InternalOnlyAPI) import StripePayments
@testable @_spi(InternalOnlyAPI) import StripePaymentSheet

final class LinkAttachedBillingDetailsTests: XCTestCase {
    private let defaultAddress = PaymentSheet.Address(
        city: "South San Francisco",
        country: "US",
        line1: "354 Oyster Point Blvd",
        postalCode: "94080",
        state: "CA"
    )

    func testReturnsNilWhenAttachDefaultsIsDisabled() {
        // Given defaults that Link is missing, but attaching defaults is off
        let configuration = makeConfiguration(attachDefaults: false)

        // When resolving the billing details to attach
        let result = LinkAttachedBillingDetails(paymentDetails: makePaymentDetails(billingAddress: nil), configuration: configuration)

        // Then nothing is attached
        XCTAssertNil(result)
    }

    func testUsesDefaultsWhenLinkHasNoBillingDetails() {
        // Given Link payment details without billing details
        let configuration = makeConfiguration()

        // When resolving the billing details to attach
        let result = LinkAttachedBillingDetails(paymentDetails: makePaymentDetails(billingAddress: nil), configuration: configuration)

        // Then every default is attached
        XCTAssertEqual(result?.name, "Jane Doe")
        XCTAssertEqual(result?.phone, "+15555555555")
        XCTAssertEqual(result?.address, defaultAddress)
    }

    func testKeepsLinkNameOverDefault() {
        // Given Link payment details with a billing name
        let configuration = makeConfiguration()
        let paymentDetails = makePaymentDetails(billingAddress: BillingAddress(name: "Link Name", countryCode: "US"))

        // When resolving the billing details to attach
        let result = LinkAttachedBillingDetails(paymentDetails: paymentDetails, configuration: configuration)

        // Then the default name isn't attached
        XCTAssertNil(result?.name)
    }

    func testFillsZIPWhenLinkOnlyHasMatchingCountry() {
        // Given Link has only the billing country, matching the default
        let linkAddress = BillingAddress(countryCode: "us")

        // When filling it from the default address
        let result = LinkAttachedBillingDetails.address(filling: linkAddress, with: defaultAddress)

        // Then the default address is used, including its ZIP
        XCTAssertEqual(result, defaultAddress)
    }

    func testFillsStreetWhenLinkHasMatchingCountryAndZIP() {
        // Given Link has the same country and ZIP as the default
        let linkAddress = BillingAddress(postalCode: " 94080 ", countryCode: "US")

        // When filling it from the default address
        let result = LinkAttachedBillingDetails.address(filling: linkAddress, with: defaultAddress)

        // Then the default address is used
        XCTAssertEqual(result, defaultAddress)
    }

    func testUsesDefaultWhenLinkOnlyHasDifferentCountry() {
        // Given Link has only a billing country, different from the default
        let linkAddress = BillingAddress(countryCode: "CA")

        // When filling it from the default address
        let result = LinkAttachedBillingDetails.address(filling: linkAddress, with: defaultAddress)

        // Then the default address is used
        XCTAssertEqual(result, defaultAddress)
    }

    func testKeepsLinkCountryWhenDefaultHasNoCountry() {
        // Given Link has only a billing country, and the default address has a ZIP but no country
        let linkAddress = BillingAddress(countryCode: "CA")
        let defaultAddress = PaymentSheet.Address(postalCode: "94080")

        // When filling it from the default address
        let result = LinkAttachedBillingDetails.address(filling: linkAddress, with: defaultAddress)

        // Then Link's address is kept
        XCTAssertNil(result)
    }

    func testKeepsLinkAddressWhenCountryDiffersAndLinkHasZIP() {
        // Given Link has a ZIP and a different billing country than the default
        let linkAddress = BillingAddress(postalCode: "M5V 2T6", countryCode: "CA")

        // When filling it from the default address
        let result = LinkAttachedBillingDetails.address(filling: linkAddress, with: defaultAddress)

        // Then Link's address is kept
        XCTAssertNil(result)
    }

    func testKeepsLinkAddressWhenZIPDiffers() {
        // Given Link has a different ZIP than the default
        let linkAddress = BillingAddress(postalCode: "10001", countryCode: "US")

        // When filling it from the default address
        let result = LinkAttachedBillingDetails.address(filling: linkAddress, with: defaultAddress)

        // Then Link's address is kept
        XCTAssertNil(result)
    }

    func testKeepsLinkAddressWhenDefaultWouldDropAField() {
        // Given Link has an address line the default doesn't have
        let linkAddress = BillingAddress(line2: "Unit 4", postalCode: "94080", countryCode: "US")

        // When filling it from the default address
        let result = LinkAttachedBillingDetails.address(filling: linkAddress, with: defaultAddress)

        // Then Link's address is kept
        XCTAssertNil(result)
    }

    func testKeepsLinkAddressWhenDefaultAddsNothing() {
        // Given Link has the same address as the default
        let linkAddress = BillingAddress(
            line1: "354 Oyster Point Blvd",
            city: "South San Francisco",
            state: "CA",
            postalCode: "94080",
            countryCode: "US"
        )

        // When filling it from the default address
        let result = LinkAttachedBillingDetails.address(filling: linkAddress, with: defaultAddress)

        // Then nothing needs to be attached
        XCTAssertNil(result)
    }

    func testApplyKeepsLinkValuesThatArentReplaced() {
        // Given params made from Link payment details that have an email but no address
        let params = STPPaymentMethodParams(type: .link)
        params.billingDetails = STPPaymentMethodBillingDetails()
        params.billingDetails?.email = "link@example.com"
        let attached = LinkAttachedBillingDetails(
            paymentDetails: makePaymentDetails(billingAddress: nil),
            configuration: makeConfiguration()
        )

        // When applying the attached billing details
        attached?.apply(to: params)

        // Then the name and address are filled in, and Link's email is kept
        XCTAssertEqual(params.billingDetails?.name, "Jane Doe")
        XCTAssertEqual(params.billingDetails?.address?.postalCode, "94080")
        XCTAssertEqual(params.billingDetails?.address?.country, "US")
        XCTAssertEqual(params.billingDetails?.email, "link@example.com")
    }

    // MARK: - Helpers

    private func makeConfiguration(attachDefaults: Bool = true) -> PaymentSheet.Configuration {
        var configuration = PaymentSheet.Configuration()
        configuration.billingDetailsCollectionConfiguration.address = .never
        configuration.billingDetailsCollectionConfiguration.attachDefaultsToPaymentMethod = attachDefaults
        configuration.defaultBillingDetails = .init(
            address: defaultAddress,
            email: "default@example.com",
            name: "Jane Doe",
            phone: "+15555555555"
        )
        return configuration
    }

    private func makePaymentDetails(billingAddress: BillingAddress?) -> ConsumerPaymentDetails {
        return ConsumerPaymentDetails(
            stripeID: "pd1",
            details: .card(card: .init(
                expiryYear: 2055,
                expiryMonth: 12,
                brand: "visa",
                networks: ["visa"],
                last4: "1234",
                funding: .credit,
                checks: nil
            )),
            billingAddress: billingAddress,
            billingEmailAddress: nil,
            nickname: nil,
            isDefault: true
        )
    }
}
