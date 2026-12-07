//
//  CreateOnrampSessionRequest.swift
//  CryptoOnramp Example
//
//  Created by Michael Liberatore on 8/19/25.
//

import Foundation

struct CreateOnrampSessionRequest: Encodable {
    enum SettlementSpeed: String, Encodable {
        case instant
        case standard
    }

    let cryptoCustomerId: String
    let paymentToken: String
    let sourceAmount: Decimal
    let sourceCurrency: String
    let destinationCurrency: String
    let destinationNetwork: String
    let walletAddress: String
    let settlementSpeed: SettlementSpeed
}
