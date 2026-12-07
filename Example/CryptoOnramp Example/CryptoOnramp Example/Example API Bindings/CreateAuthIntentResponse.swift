//
//  CreateAuthIntentResponse.swift
//  CryptoOnramp Example
//
//  Created by Michael Liberatore on 10/15/25.
//

import Foundation

struct CreateAuthIntentResponse: Decodable {

    /// The Link auth intent ID passed to the Stripe SDK.
    let authIntentId: String

    /// The 15-minute bearer token used to complete this intent with the backend.
    let flowToken: String
}
