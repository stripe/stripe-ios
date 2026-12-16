//
//  CheckoutSessionUpdate.swift
//  StripePaymentSheet
//
//  Created by Nick Porter on 2/25/26.
//  Copyright © 2026 Stripe, Inc. All rights reserved.
//

import Foundation
@_spi(InternalOnlyAPI) import StripeCore

extension CheckoutElementsController {
    enum SessionUpdate {
        case setPromotionCode(String)
        case setTaxRegion(Address?)
        case setCurrency(String)

        var parameters: [String: Any] {
            switch self {
            case .setPromotionCode(let code):
                return ["promotion_code": code]
            case .setTaxRegion(let address):
                guard let address else {
                    return ["tax_region": ""]
                }
                // Omit nil and empty-string fields. The server rejects empty tax_region
                // values with parameter_invalid_empty, and the SDK's other address sources
                // already treat empty fields as absent (see Checkout+BillingAddress and
                // STPPaymentMethodAddress+Checkout), so a merchant-supplied address with a
                // blank field such as line2 "" must not be sent as an empty parameter.
                return ([
                    "tax_region[country]": address.country,
                    "tax_region[line1]": address.line1,
                    "tax_region[line2]": address.line2,
                    "tax_region[city]": address.city,
                    "tax_region[state]": address.state,
                    "tax_region[postal_code]": address.postalCode,
                ] as [String: String?]).compactMapValues { $0?.nonEmpty }
            case .setCurrency(let currency):
                return ["adaptive_pricing[currency]": currency]
            }
        }
    }
}
