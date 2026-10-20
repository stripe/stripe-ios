//
//  LinkRequestSurface.swift
//  StripePaymentSheet
//
//  Created by Mat Schmid on 8/9/25.
//

import Foundation

@_spi(InternalOnlyAPI) public enum LinkRequestSurface: String {
    /// Used for requests from the `StripePaymentSheet` SDK.
    case paymentElement = "ios_payment_element"
    /// Used for requests from the `StripeCryptoOnramp` SDK.
    case cryptoOnramp = "ios_crypto_onramp"
    /// Used for requests from the `StripeIdentity` SDK.
    case identityProduct = "ios_identity_product"
    /// Used for requests from the standalone `LinkController` API.
    case standaloneLink = "ios_link_standalone"
}

@_spi(InternalOnlyAPI) public extension LinkRequestSurface {
    static let `default`: LinkRequestSurface = .paymentElement
}
