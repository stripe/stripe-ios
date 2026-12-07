//
//  CreateOnrampSessionResponse.swift
//  CryptoOnramp Example
//
//  Created by Michael Liberatore on 8/19/25.
//

import Foundation

/// Creating a session, refreshing its quote, and checking out all return the Onramp session.
typealias CheckoutResponse = CreateOnrampSessionResponse
typealias QuoteResponse = CreateOnrampSessionResponse

struct CreateOnrampSessionResponse: Decodable, Hashable {
    struct TransactionDetails: Decodable, Hashable {
        struct Fees: Decodable, Hashable {
            let networkFeeAmount: String?
            let transactionFeeAmount: String?
        }

        let destinationCurrency: String?
        let destinationAmount: String?
        let destinationNetwork: String?
        let fees: Fees?
        let lastError: String?
        let sourceCurrency: String?
        let walletAddress: String?
    }

    let id: String
    let clientSecret: String
    let livemode: Bool
    let sourceTotalAmount: String?
    let transactionDetails: TransactionDetails
}
