//
//  FCLiteImplementation.swift
//  StripeFinancialConnectionsLite
//
//  Created by Mat Schmid on 2025-03-25.
//

@_spi(InternalOnlyAPI) import StripeCore
import UIKit

/// NOTE: If you change the name of this class, make sure to also change it in the `FinancialConnectionsSDKAvailability` file.
@_spi(InternalOnlyAPI) public class FCLiteImplementation: FinancialConnectionsSDKInterface {
    required public init() {}

    public func presentFinancialConnectionsSheet(
        apiClient: STPAPIClient,
        clientSecret: String,
        returnURL: String?,
        existingConsumer: FinancialConnectionsConsumer?,
        hasRequestedDataPermissions: Bool,
        style: FinancialConnectionsStyle,
        elementsSessionContext: ElementsSessionContext?,
        preCollectedConsent: FinancialConnectionsPreCollectedConsent?,
        linkBrand: LinkBrand?,
        onEvent: ((FinancialConnectionsEvent) -> Void)?,
        from presentingViewController: UIViewController,
        completion: @escaping (FinancialConnectionsSDKResult) -> Void
    ) {
        let returnUrl = returnURL.flatMap(URL.init(string:))

        let fcLite = FinancialConnectionsLite(
            clientSecret: clientSecret,
            returnUrl: returnUrl
        )
        fcLite.apiClient = apiClient
        fcLite.elementsSessionContext = elementsSessionContext
        fcLite.existingConsumer = existingConsumer
        fcLite.hasRequestedDataPermissions = hasRequestedDataPermissions
        fcLite.preCollectedConsent = preCollectedConsent
        fcLite.present(from: presentingViewController, completion: completion)
    }
}
