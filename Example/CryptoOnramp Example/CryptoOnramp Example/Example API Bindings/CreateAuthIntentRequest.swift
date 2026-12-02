//
//  CreateAuthIntentRequest.swift
//  CryptoOnramp Example
//
//  Created by Michael Liberatore on 10/15/25.
//

import Foundation

struct CreateAuthIntentRequest: Encodable {
    let email: String
    let livemode: Bool
}
