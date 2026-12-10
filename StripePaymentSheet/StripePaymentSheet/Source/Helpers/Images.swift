//
//  Images.swift
//  StripePaymentSheet
//
//  Created by Yuki Tokuhiro on 5/19/21.
//  Copyright © 2021 Stripe, Inc. All rights reserved.
//

import Foundation
@_spi(InternalOnlyAPI) import StripeCore
@_spi(InternalOnlyAPI) import StripeUICore
import UIKit

// TODO(yuki|https://jira.corp.stripe.com/browse/MOBILESDK-309): Refactor STPImageLibrary's images to live here as well

/// The canonical set of all image files in the SDK.
/// This helps us avoid duplicates and automatically test that all images load properly
/// Raw value is the image file name. We use snake case to make long names easier to read.
enum Image: String, CaseIterable, ImageMaker {
    typealias BundleLocator = StripePaymentSheetBundleLocator

    /// https://developer.apple.com/apple-pay/marketing/
    case apple_pay_mark = "apple_pay_mark"

    /// https://developers.google.com/maps/documentation/places/web-service/policies
    case google_maps_mark = "google_maps_mark"

    // Payment Method Type images
    case pm_type_affirm = "icon-pm-affirm"
    case pm_type_afterpay = "icon-pm-afterpay"
    case pm_type_alipay = "icon-pm-alipay"
    case pm_type_alma = "icon-pm-alma"
    case pm_type_amazonpay = "icon-pm-amazonpay"
    // case pm_type_aubecsdebit = "icon-pm-bank" — we reuse the bank icon for AU BECS Debit
    case pm_type_us_bank = "icon-pm-bank"
    case pm_type_us_bank_outlined = "icon-pm-bank-outlined"
    case pm_type_bancontact = "icon-pm-bancontact"
    case pm_type_billie = "icon-pm-billie"
    case pm_type_bizum = "icon-pm-bizum"
    case pm_type_blik = "icon-pm-blik"
    case pm_type_boleto = "icon-pm-boleto"
    case pm_type_card = "icon-pm-card"
    case pm_type_card_outlined = "icon-pm-card-outlined"
    case pm_type_cashapp = "icon-pm-cashapp"
    case pm_type_crypto = "icon-pm-cryto"
    case pm_type_crypto_outlined = "icon-pm-cryto-outlined"
    case pm_type_eps = "icon-pm-eps"
    case pm_type_fpx = "icon-pm-fpx"
    case pm_type_momo = "icon-pm-momo"
    case pm_type_shopeepay = "icon-pm-shopeepay"
    case pm_type_qris = "icon-pm-qris"
    case pm_type_gcash = "icon-pm-gcash"
    case pm_type_ng_card = "icon-pm-ng_card"
    case pm_type_ng_bank_transfer = "icon-pm-ng_bank_transfer"
    case pm_type_truemoney = "icon-pm-truemoney"
    case pm_type_ng_ussd = "icon-pm-ng_ussd"
    case pm_type_ng_wallet = "icon-pm-ng_wallet"
    case pm_type_mondu = "icon-pm-mondu"
    case pm_type_stripe_balance = "icon-pm-stripe_balance"
    case pm_type_touch_n_go = "icon-pm-touch_n_go"
    case pm_type_gopay = "icon-pm-gopay"
    case pm_type_grabpay = "icon-pm-grabpay"
    case pm_type_ideal = "icon-pm-ideal"
    case pm_type_kakaopay = "icon-pm-kakaopay"
    case pm_type_klarna = "icon-pm-klarna"
    case pm_type_konbini = "icon-pm-konbini"
    case pm_type_kr_card = "icon-pm-kr-card"
    case pm_type_mobilepay = "icon-pm-mobilepay"
    case pm_type_mbway = "icon-pm-mbway"
    case pm_type_naverpay = "icon-pm-naverpay"
    case pm_type_vipps = "icon-pm-vipps"
    case pm_type_multibanco = "icon-pm-multibanco"
    case pm_type_oxxo = "icon-pm-oxxo"
    case pm_type_p24 = "icon-pm-p24"
    case pm_type_paybybank = "icon-pm-paybybank"
    case pm_type_payco = "icon-pm-payco"
    case pm_type_paynow = "icon-pm-paynow"
    case pm_type_paypal = "icon-pm-paypal"
    case pm_type_paypay = "icon-pm-paypay"
    case pm_type_promptpay = "icon-pm-promptpay"
    case pm_type_pix = "icon-pm-pix"
    case pm_type_revolutpay = "icon-pm-revolutpay"
    case pm_type_satispay = "icon-pm-satispay"
    case pm_type_scalapay = "icon-pm-scalapay"
    case pm_type_sequra = "icon-pm-sequra"
    case pm_type_wero = "icon-pm-wero"
    case pm_type_sepa = "icon-pm-sepa"
    case pm_type_sunbit = "icon-pm-sunbit"
    case pm_type_swish = "icon-pm-swish"
    case pm_type_twint = "icon-pm-twint"
    case pm_type_zip = "icon-pm-zip"

    // Icons/symbols
    case icon_checkmark = "icon_checkmark"
    case icon_chevron_left = "icon_chevron_left"
    case icon_chevron_right = "icon_chevron_right"
    case icon_info = "icon_info"
    case icon_lock = "icon_lock"
    /// Lucide "map-pin-house" (ISC license, https://lucide.dev/license)
    case icon_map_pin_house = "icon_map_pin_house"
    case icon_menu = "icon_menu"
    case icon_menu_horizontal = "icon_menu_horizontal"
    case icon_plus = "icon_plus"
    case icon_x = "icon_x"
    case icon_x_standalone = "icon_x_standalone"
    case icon_chevron_left_standalone = "icon_chevron_left_standalone"
    case icon_edit = "icon_edit"
    case icon_edit_outlined = "icon_edit_outlined"

    // Link
    case back_button = "back_button"
    case business_placeholder = "business_placeholder"
    case icon_cancel = "icon_cancel"
    case icon_link_success = "icon_link_success"
    case icon_link_error = "icon_link_error"
    case icon_link_warning_circle = "icon_link_warning_circle"
    case link_logo = "link_logo"
    case onelink_logo = "onelink_logo"
    case link_logo_bw = "link_logo_bw"
    case link_logo_knockout = "link_logo_knockout"
    case onelink_logo_knockout = "onelink_logo_knockout"
    case link_icon = "link_icon"
    case link_mark_bw = "link_mark_bw"
    case link_icon_with_inset = "link_icon_with_inset"
    case link_logo_tintable = "link_logo_tintable"
    case onelink_logo_tintable = "onelink_logo_tintable"
    case onelink_logo_bw = "onelink_logo_bw"

    // Carousel
    case carousel_applepay
    case carousel_card_amex
    case carousel_card_cartes_bancaires
    case carousel_card_diners
    case carousel_card_discover
    case carousel_card_jcb
    case carousel_card_mastercard
    case carousel_card_unionpay
    case carousel_card_unknown
    case carousel_card_visa
    case carousel_sepa

    // Affirm Images
    case affirm_copy = "affirm_mark"

    // Polling
    case polling_error = "polling_error_icon"

    // Mandates
    case bacsdd_logo = "bacsdd_logo"

    // Embedded payment element
    case embedded_check = "icon_check"

    // KYC Refresh
    case iconEditOutline = "icon_edit_outline"
}

extension Image {
    static var paymentSheetLinkLogoImage: UIImage {
        Image.link_icon_with_inset.makeImage(template: false)
    }
}

extension LinkBrand {
    var paymentSheetLogoImage: UIImage {
        switch self {
        case .link, .unparsable:
            return Image.link_logo.makeImage(template: false)
        case .onelink:
            return Image.onelink_logo.makeImage(template: false)
        }
    }

    var paymentSheetKnockoutLogoImage: UIImage {
        switch self {
        case .link, .unparsable:
            return Image.link_logo_knockout.makeImage(template: false)
        case .onelink:
            return Image.onelink_logo_knockout.makeImage(template: false)
        }
    }

    var paymentSheetTintableLogoImage: UIImage {
        switch self {
        case .link, .unparsable:
            return Image.link_logo_tintable.makeImage(template: true)
        case .onelink:
            return Image.onelink_logo_tintable.makeImage(template: true)
        }
    }
}
