//
//  BackendSession.swift
//  CryptoOnramp Example
//
//  Created by Michael Liberatore on 11/30/26.
//

import Foundation

/// A verified backend session for customer and Onramp requests.
struct BackendSession: Codable {
    let email: String
    let cryptoCustomerId: String
    let livemode: Bool
    let sessionToken: String
}
