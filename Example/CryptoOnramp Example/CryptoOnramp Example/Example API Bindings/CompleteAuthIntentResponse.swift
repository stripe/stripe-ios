//
//  CompleteAuthIntentResponse.swift
//  CryptoOnramp Example
//
//  Created by Michael Liberatore on 10/15/25.
//

import Foundation

struct CompleteAuthIntentResponse: Decodable {

    /// The 24-hour bearer token for protected requests to the example backend.
    let sessionToken: String
}
