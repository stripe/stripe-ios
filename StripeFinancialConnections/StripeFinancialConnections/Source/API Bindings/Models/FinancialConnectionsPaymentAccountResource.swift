//
//  FinancialConnectionsPaymentAccountResource.swift
//  StripeFinancialConnections
//
//  Created by Krisjanis Gaidis on 10/27/22.
//  Copyright © 2022 Stripe, Inc. All rights reserved.
//

import Foundation

typealias MicrodepositVerificationMethod = FinancialConnectionsPaymentAccountResource.MicrodepositVerificationMethod
struct FinancialConnectionsPaymentAccountResource: Decodable {

    enum MicrodepositVerificationMethod: String, SafeEnumCodable, Equatable {
        case descriptorCode = "descriptor_code"
        case amounts = "amounts"
        case unparsable
    }

    let id: String
    let nextPane: FinancialConnectionsSessionManifest.NextPane?
    let microdepositVerificationMethod: MicrodepositVerificationMethod?
    let networkingSuccessful: Bool?
    let generatedPaymentDetailIds: [String]?
    /// Server-driven content for the instant microdeposit verification panes.
    /// Only present when the backend chose the synchronous microdeposit verification flow.
    let display: Display?

    struct Display: Decodable {
        let manualEntrySendingMicrodepositPane: FinancialConnectionsMicrodepositPane?
        let manualEntryAmountsVerificationPane: FinancialConnectionsMicrodepositPane?
        /// The "verify later" variant of the failed pane.
        let manualEntryFailedPane: FinancialConnectionsMicrodepositPane?
        let successPane: FinancialConnectionsMicrodepositSuccessPane?
    }
}
