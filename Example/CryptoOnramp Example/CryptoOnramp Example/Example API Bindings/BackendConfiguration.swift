//
//  BackendConfiguration.swift
//  CryptoOnramp Example
//
//  Created by Michael Liberatore on 11/30/26.
//

import Foundation

/// Public configuration for the selected backend mode.
struct BackendConfiguration: Decodable {
    let publishableKey: String
    let supportedModes: [String]
    let livemode: Bool
    let linkSsoEnabled: Bool
}
