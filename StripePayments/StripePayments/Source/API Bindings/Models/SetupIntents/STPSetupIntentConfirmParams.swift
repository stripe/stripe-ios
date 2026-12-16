//
//  STPSetupIntentConfirmParams.swift
//  StripePayments
//
//  Created by Yuki Tokuhiro on 6/27/19.
//  Copyright © 2019 Stripe, Inc. All rights reserved.
//

import Foundation
@_spi(InternalOnlyAPI) import StripeCore

/// An object representing parameters to confirm a SetupIntent object.
/// For example, you would confirm a SetupIntent when a customer hits the “Save” button on a payment method management view in your app.
/// If the selected payment method does not require any additional steps from the customer, the SetupIntent's status will transition to `STPSetupIntentStatusSucceeded`.  Otherwise, it will transition to `STPSetupIntentStatusRequiresAction`, and suggest additional actions via `nextAction`.
/// Instead of passing this to `STPAPIClient.confirmSetupIntent(...)` directly, we recommend using `STPPaymentHandler` to handle any additional steps for you.
/// - seealso: https://stripe.com/docs/api/setup_intents/confirm
public class STPSetupIntentConfirmParams: NSObject, NSCopying, STPFormEncodable {
    @objc public var additionalAPIParameters: [AnyHashable: Any] = [:]

    /// Initialize this `STPSetupIntentConfirmParams` with a `clientSecret`.
    /// - Parameter clientSecret: the client secret for this SetupIntent
    @objc
    public init(
        clientSecret: String
    ) {
        self.clientSecret = clientSecret
        super.init()
        additionalAPIParameters = [:]
    }

    /// Initialize this `STPSetupIntentConfirmParams` with a `clientSecret` and `paymentMethodType`.
    /// Use this initializer for SetupIntents that already have a PaymentMethod attached.
    /// - Parameter clientSecret: the client secret for this SetupIntent
    /// - Parameter paymentMethodType: the known type of the SetupIntent's attached PaymentMethod
    @objc
    public init(
        clientSecret: String,
        paymentMethodType: STPPaymentMethodType
    ) {
        self.clientSecret = clientSecret
        self._paymentMethodType = paymentMethodType
        super.init()
        additionalAPIParameters = [:]
    }

    /// The client secret of the SetupIntent. Required.
    @objc public var clientSecret: String
    /// Provide a supported `STPPaymentMethodParams` object, and Stripe will create a
    /// PaymentMethod during PaymentIntent confirmation.
    /// @note alternative to `paymentMethodId`
    @objc public var paymentMethodParams: STPPaymentMethodParams?
    /// Provide an already created PaymentMethod's id, and it will be used to confirm the SetupIntent.
    /// @note alternative to `paymentMethodParams`
    @objc public var paymentMethodID: String?
    /// Options to update the associated PaymentMethod during SetupIntent confirmation.
    @objc @_spi(KlarnaSDKPrivatePreview) public var paymentMethodOptions: STPConfirmPaymentMethodOptions?
    /// `@YES` to set this PaymentIntent’s PaymentMethod as the associated Customer's default
    /// This should be a boolean NSNumber, so that it can be `nil`
    @objc @_spi(InternalOnlyAPI) public var setAsDefaultPM: NSNumber?
    /// The URL to redirect your customer back to after they authenticate or cancel
    /// their payment on the payment method’s app or site.
    /// This should probably be a URL that opens your iOS app.
    @objc public var returnURL: String?
    /// A boolean number to indicate whether you intend to use the Stripe SDK's functionality to handle any SetupIntent next actions.
    /// If set to false, STPSetupIntent.nextAction will only ever contain a redirect url that can be opened in a webview or mobile browser.
    /// When set to true, the nextAction may contain information that the Stripe SDK can use to perform native authentication within your
    /// app.
    @objc(useStripeSDK)
    @available(swift, obsoleted: 1.0, renamed: "useStripeSDK")
    public var useStripeSDK_objc: NSNumber? {
        get {
            return useStripeSDK.map { NSNumber(value: $0) }
        }
        set { useStripeSDK = newValue?.boolValue }
    }
    /// A boolean number to indicate whether you intend to use the Stripe SDK's functionality to handle any SetupIntent next actions.
    /// If set to false, STPSetupIntent.nextAction will only ever contain a redirect url that can be opened in a webview or mobile browser.
    /// When set to true, the nextAction may contain information that the Stripe SDK can use to perform native authentication within your
    /// app.
    public var useStripeSDK: Bool?
    /// Details about the Mandate to create.
    /// @note If this value is null, the SDK will set this to an internal value indicating that the mandate data should be inferred from the current context if it's required for `self.paymentMethodType`
    @objc public var mandateData: STPMandateDataParams? {
        get {
            if let _mandateData = _mandateData {
                return _mandateData
            }
            guard let paymentMethodType = paymentMethodType else {
                return nil
            }
            return Self.mandateDataIfRequired(for: paymentMethodType)
        }
        set(newMandateData) {
            _mandateData = newMandateData
        }
    }
    private var _mandateData: STPMandateDataParams?
    /// Radar options that may contain HCaptcha token
    @objc @_spi(InternalOnlyAPI) public var radarOptions: STPRadarOptions?

    internal var _paymentMethodType: STPPaymentMethodType?
    @_spi(InternalOnlyAPI) public var paymentMethodType: STPPaymentMethodType? {
        if let type = _paymentMethodType {
            return type
        }
        return paymentMethodParams?.type
    }

    /// Contains metadata with identifiers for the session and information about the integration
    @objc @_spi(InternalOnlyAPI) public var clientAttributionMetadata: STPClientAttributionMetadata?

    /// ID of an existing ConfirmationToken to use for this SetupIntent confirmation.
    @objc @_spi(InternalOnlyAPI) public var confirmationToken: String?

    /// The raw payment method type of the ConfirmationToken in `confirmationToken`, e.g. from its `payment_method_preview`.
    /// Only used for analytics; it is not sent to the API.
    @_spi(InternalOnlyAPI) public var confirmationTokenPaymentMethodType: String?

    /// The payment method type to report in analytics, falling back to the ConfirmationToken's type when confirming with one.
    var analyticsPaymentMethodType: String? {
        return _paymentMethodType?.identifier
            ?? paymentMethodParams?.rawTypeString
            ?? confirmationTokenPaymentMethodType
    }

    override convenience init() {
        // Not a valid clientSecret, but at least it'll be non-null
        self.init(clientSecret: "")
    }

    /// :nodoc:
    @objc public override var description: String {
        let props = [
            // Object
            String(format: "%@: %p", NSStringFromClass(STPSetupIntentConfirmParams.self), self),
            // SetupIntentParams details (alphabetical)
            "clientSecret = \(((clientSecret.count) > 0) ? "<redacted>" : "")",
            "returnURL = \(returnURL ?? "")",
            "paymentMethodId = \(paymentMethodID ?? "")",
            "paymentMethodParams = \(String(describing: paymentMethodParams))",
            "paymentMethodOptions = \(String(describing: paymentMethodOptions))",
            "useStripeSDK = \(useStripeSDK ?? false)",
            // Set as default payment method
            "setAsDefaultPM = \(setAsDefaultPM ?? 0)",
            // Mandate
            "mandateData = \(String(describing: mandateData))",
            // RadarOptions
            "radarOptions = \(String(describing: radarOptions))",
            // ClientAttributionMetadata
            "clientAttributionMetadata = @\(String(describing: clientAttributionMetadata))",
            // ConfirmationToken
            "confirmationToken = \(String(describing: confirmationToken))",
            // Additional params set by app
            "additionalAPIParameters = \(additionalAPIParameters )",
        ]

        return "<\(props.joined(separator: "; "))>"
    }

    // MARK: - NSCopying
    /// :nodoc:
    @objc
    public func copy(with zone: NSZone? = nil) -> Any {
        let copy = STPSetupIntentConfirmParams()

        copy.clientSecret = clientSecret
        copy._paymentMethodType = _paymentMethodType
        copy.paymentMethodParams = paymentMethodParams
        copy.paymentMethodID = paymentMethodID
        copy.paymentMethodOptions = paymentMethodOptions
        copy.setAsDefaultPM = setAsDefaultPM
        copy.returnURL = returnURL
        copy.useStripeSDK = useStripeSDK
        copy.mandateData = mandateData
        copy.radarOptions = radarOptions
        copy.clientAttributionMetadata = clientAttributionMetadata
        copy.confirmationToken = confirmationToken
        copy.confirmationTokenPaymentMethodType = confirmationTokenPaymentMethodType
        copy.additionalAPIParameters = additionalAPIParameters

        return copy
    }

    // MARK: - STPFormEncodable
    public class func rootObjectName() -> String? {
        return nil
    }

    public class func propertyNamesToFormFieldNamesMapping() -> [String: String] {
        return [
            NSStringFromSelector(#selector(getter: clientSecret)): "client_secret",
            NSStringFromSelector(#selector(getter: paymentMethodParams)): "payment_method_data",
            NSStringFromSelector(#selector(getter: paymentMethodID)): "payment_method",
            NSStringFromSelector(#selector(getter: paymentMethodOptions)): "payment_method_options",
            NSStringFromSelector(#selector(getter: setAsDefaultPM)): "set_as_default_payment_method",
            NSStringFromSelector(#selector(getter: returnURL)): "return_url",
            NSStringFromSelector(#selector(getter: useStripeSDK_apiValue)): "use_stripe_sdk",
            NSStringFromSelector(#selector(getter: mandateData)): "mandate_data",
            NSStringFromSelector(#selector(getter: radarOptions)): "radar_options",
            NSStringFromSelector(#selector(getter: clientAttributionMetadata)): "client_attribution_metadata",
            NSStringFromSelector(#selector(getter: confirmationToken)): "confirmation_token",
        ]
    }

    // MARK: - Utilities
    @objc private var useStripeSDK_apiValue: NSNumber? { useStripeSDK.map { NSNumber(value: $0) } }
    static private let regex = try! NSRegularExpression(
        pattern: "^seti_[^_]+_secret_[^_]+$",
        options: []
    )
    @_spi(InternalOnlyAPI) public static func isClientSecretValid(_ clientSecret: String) -> Bool {
        return
            (regex.numberOfMatches(
                in: clientSecret,
                options: .anchored,
                range: NSRange(location: 0, length: clientSecret.count)
            )) == 1
    }

    /// Returns mandate data for the specified payment method type, if required.
    /// - Parameter paymentMethodType: The payment method type to check
    /// - Returns: STPMandateDataParams with inferred values if mandate is required for the payment method type, nil otherwise
    @_spi(InternalOnlyAPI) public static func mandateDataIfRequired(for paymentMethodType: STPPaymentMethodType) -> STPMandateDataParams? {
        switch paymentMethodType {
        case .gcash, .touchNGo, .trueMoney, .AUBECSDebit, .alipay, .bacsDebit, .bancontact, .iDEAL, .SEPADebit, .EPS, .link, .USBankAccount,
             .cashApp, .payPal, .revolutPay, .klarna, .amazonPay, .twint, .kakaoPay, .krCard, .naverPay, .pix:
            return .makeWithInferredValues()
        default:
            return nil
        }
    }
}
