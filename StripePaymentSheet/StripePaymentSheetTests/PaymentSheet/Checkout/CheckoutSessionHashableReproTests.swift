//
//  CheckoutSessionHashableReproTests.swift
//  StripePaymentSheetTests
//
//  Created by George Birch on 12/1/26.
//

@testable @_spi(InternalOnlyAPI) @_spi(CheckoutSessionPreview) import StripePaymentSheet
import XCTest

/// The approved Checkout Elements API review says that on iOS all Session types are Hashable, so
/// merchants can use them with SwiftUI APIs like `.onChange(of:)`, `.task(id:)`, `Set`, and
/// `NavigationLink(value:)`. A missing conformance normally shows up only as a compile error in
/// merchant code. These tests check the conformances at runtime instead, so the gap shows up as a
/// test failure.
@MainActor
final class CheckoutSessionHashableReproTests: XCTestCase {

    func testSessionIsEquatableAndHashable() {
        // Given the Session type that CheckoutElementsController publishes as `checkout.session`
        // (this line only compiles if `session` has this type)
        let _: (CheckoutElementsController) -> CheckoutElementsController.Session = { $0.session }
        let sessionType: Any.Type = CheckoutElementsController.Session.self

        // ...and a nested Session type that the SDK already declares Equatable and Hashable. If the
        // runtime check recognizes it, a failure below can't come from the check itself.
        let shippingAddressType: Any.Type = CheckoutElementsController.Session.ShippingAddress.self
        XCTAssertTrue(
            shippingAddressType is any Equatable.Type,
            "Precondition: the runtime check recognizes Equatable on Session.ShippingAddress"
        )
        XCTAssertTrue(
            shippingAddressType is any Hashable.Type,
            "Precondition: the runtime check recognizes Hashable on Session.ShippingAddress"
        )

        // When checking which of these protocols Session conforms to
        let sessionIsEquatable = sessionType is any Equatable.Type
        let sessionIsHashable = sessionType is any Hashable.Type

        // Then Session is Equatable, which `.onChange(of:)`, `.task(id:)`, and `.animation(_:value:)` require
        XCTAssertTrue(
            sessionIsEquatable,
            "CheckoutElementsController.Session isn't Equatable, so merchant code like `.onChange(of: checkout.session)` or `.task(id: checkout.session)` doesn't compile"
        )
        // ...and Session is Hashable, as the approved API review promises for all Session types
        XCTAssertTrue(
            sessionIsHashable,
            "CheckoutElementsController.Session isn't Hashable, so merchants can't keep it in their own Hashable state, a Set, or a Dictionary key"
        )
    }

    func testPaymentOptionDisplayDataIsHashable() {
        // Given the payment option type that Session exposes as `session.paymentOption`, and its nested billing types
        // (this line only compiles if `paymentOption` has this type)
        let _: (CheckoutElementsController.Session) -> CheckoutElementsController.Session.PaymentOptionDisplayData? = { $0.paymentOption }
        let paymentOptionType: Any.Type = CheckoutElementsController.Session.PaymentOptionDisplayData.self
        let billingDetailsType: Any.Type = CheckoutElementsController.Session.PaymentOptionDisplayData.BillingDetails.self
        let billingAddressType: Any.Type = CheckoutElementsController.Session.PaymentOptionDisplayData.BillingDetails.Address.self

        // ...and a nested Session type that the SDK already declares Hashable. If the runtime check
        // recognizes it, a failure below can't come from the check itself.
        let totalsType: Any.Type = CheckoutElementsController.Session.Totals.self
        XCTAssertTrue(
            totalsType is any Hashable.Type,
            "Precondition: the runtime check recognizes Hashable on Session.Totals"
        )
        // ...and the payment option types are already Equatable, so only Hashable is missing.
        // That is why `.onChange(of: checkout.session.paymentOption)` compiles today.
        XCTAssertTrue(
            paymentOptionType is any Equatable.Type,
            "Precondition: PaymentOptionDisplayData is Equatable"
        )
        XCTAssertTrue(
            billingDetailsType is any Equatable.Type,
            "Precondition: PaymentOptionDisplayData.BillingDetails is Equatable"
        )
        XCTAssertTrue(
            billingAddressType is any Equatable.Type,
            "Precondition: PaymentOptionDisplayData.BillingDetails.Address is Equatable"
        )

        // When checking whether the payment option types conform to Hashable
        let paymentOptionIsHashable = paymentOptionType is any Hashable.Type
        let billingDetailsIsHashable = billingDetailsType is any Hashable.Type
        let billingAddressIsHashable = billingAddressType is any Hashable.Type

        // Then all three are Hashable, as the approved API review promises for all Session types
        XCTAssertTrue(
            paymentOptionIsHashable,
            "Session.PaymentOptionDisplayData isn't Hashable, so merchants can't put `session.paymentOption` in a Set or Dictionary key, use it as a NavigationLink value, or keep it in their own Hashable state"
        )
        // ...and its billing details types are Hashable too, since synthesized Hashable on the payment option needs them
        XCTAssertTrue(
            billingDetailsIsHashable,
            "Session.PaymentOptionDisplayData.BillingDetails isn't Hashable"
        )
        XCTAssertTrue(
            billingAddressIsHashable,
            "Session.PaymentOptionDisplayData.BillingDetails.Address isn't Hashable"
        )
    }
}
