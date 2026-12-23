//
//  IdentityMockData.swift
//  StripeIdentityTests
//
//  Created by Mel Ludowise on 10/27/21.
//  Copyright © 2021 Stripe, Inc. All rights reserved.
//

import Foundation
@_spi(InternalOnlyAPI) import StripeCore
import StripeCoreTestUtils
import UIKit
import XCTest

@testable import StripeIdentity

// Dummy class to determine this bundle
private class ClassForBundle {}

enum VerificationPageMock: String, MockData {
    typealias ResponseType = StripeAPI.VerificationPage
    var bundle: Bundle { return Bundle(for: ClassForBundle.self) }

    case response200 = "VerificationPage_200"
    case response200NoExp = "VerificationPage_200_no_exp"
    case response200NoConsentHeader = "VerificationPage_200_no_consent_header"
    case response200TestMode = "VerificationPage_200_testMode"
    case response200Submitted = "VerificationPage_200_submitted"
    case requireLiveCapture = "VerificationPage_require_live_capture"
    case noSelfie = "VerificationPage_no_selfie"
    case typeDocumentRequireIdNumber = "VerificationPage_type_doc_require_idNumber"
    case typeDocumentRequireAddress = "VerificationPage_type_doc_require_address"
    case typeDocumentRequireIdNumberAndAddress = "VerificationPage_type_doc_require_idNumber_and_address"
    case typeIdNumber = "VerificationPage_type_idNumber"
    case typeAddress = "VerificationPage_type_address"
    case typePhone = "VerificationPage_type_phone"
}

enum VerificationPageDataMock: String, MockData {
    typealias ResponseType = StripeAPI.VerificationPageData
    var bundle: Bundle { return Bundle(for: ClassForBundle.self) }

    case response200 = "VerificationPageData_200"
    case noErrors = "VerificationPageData_no_errors"
    case noErrorsNeedback = "VerificationPageData_no_errors_needback"
    case submitted = "VerificationPageData_submitted"
    case submittedNotClosed = "VerificationPageData_submitted_not_closed"

    static func noErrorsWithMissings(
        with missingRequirements: Set<StripeAPI.VerificationPageFieldType>
    ) throws -> ResponseType {
        let noErrorsResponse = try noErrors.make()
        return .init(
            id: noErrorsResponse.id,
            requirements: .init(
                errors: noErrorsResponse.requirements.errors,
                missing: missingRequirements
            ),
            status: noErrorsResponse.status,
            submitted: noErrorsResponse.submitted,
            closed: noErrorsResponse.closed
        )
    }
}

enum CapturedImageMock: String {
    var bundle: Bundle { return Bundle(for: ClassForBundle.self) }

    case frontDriversLicense = "front_drivers_license"
    case backDriversLicense = "back_drivers_license"

    var url: URL {
        return bundle.url(forResource: rawValue, withExtension: "jpg")!
    }

    var image: UIImage {
        return UIImage(named: "\(rawValue).jpg", in: bundle, compatibleWith: nil)!
    }
}

enum VerificationPageDataUpdateMock {
    static let `default` = StripeAPI.VerificationPageDataUpdate(
        clearData: nil,
        collectedData: .init(
            biometricConsent: false,
            face: .init(
                bestHighResImage: "best_high_res_id",
                bestLowResImage: "best_low_res_id",
                firstHighResImage: "first_high_res_id",
                firstLowResImage: "first_low_res_id",
                lastHighResImage: "last_high_res_id",
                lastLowResImage: "last_low_res_id",
                bestFaceScore: .init(0.9),
                faceScoreVariance: .init(0.2),
                numFrames: 8,
                bestBrightnessValue: nil,
                bestCameraLensModel: nil,
                bestExposureDuration: nil,
                bestExposureIso: nil,
                bestFocalLength: nil,
                bestIsVirtualCamera: nil,
                trainingConsent: true
            ),
            idDocumentBack: .init(
                backScore: .init(1),
                brightnessValue: nil,
                cameraLensModel: nil,
                exposureDuration: nil,
                exposureIso: nil,
                focalLength: nil,
                frontCardScore: .init(0),
                highResImage: "back_user_upload_id",
                invalidScore: .init(0),
                iosBarcodeDecoded: nil,
                iosBarcodeSymbology: nil,
                iosTimeToFindBarcode: nil,
                isVirtualCamera: nil,
                lowResImage: "back_full_frame_id",
                passportScore: .init(0),
                uploadMethod: .autoCapture
            ),
            idDocumentFront: .init(
                backScore: .init(0),
                brightnessValue: nil,
                cameraLensModel: nil,
                exposureDuration: nil,
                exposureIso: nil,
                focalLength: nil,
                frontCardScore: .init(1),
                highResImage: "front_user_upload_id",
                invalidScore: .init(0),
                iosBarcodeDecoded: nil,
                iosBarcodeSymbology: nil,
                iosTimeToFindBarcode: nil,
                isVirtualCamera: nil,
                lowResImage: "front_full_frame_id",
                passportScore: .init(0),
                uploadMethod: .autoCapture
            )
        )
    )

    static let frontOnly = StripeAPI.VerificationPageDataUpdate(
        clearData: nil,
        collectedData: .init(
            biometricConsent: false,
            face: nil,
            idDocumentBack: nil,
            idDocumentFront: .init(
                backScore: .init(0),
                brightnessValue: nil,
                cameraLensModel: nil,
                exposureDuration: nil,
                exposureIso: nil,
                focalLength: nil,
                frontCardScore: .init(1),
                highResImage: "front_user_upload_id",
                invalidScore: .init(0),
                iosBarcodeDecoded: nil,
                iosBarcodeSymbology: nil,
                iosTimeToFindBarcode: nil,
                isVirtualCamera: nil,
                lowResImage: "front_full_frame_id",
                passportScore: .init(0),
                uploadMethod: .autoCapture
            )
        )
    )
}

enum PhoneOtpPageMock {
    static let`default` = StripeAPI.VerificationPageStaticContentPhoneOtpPage(
        title: "Enter verification code",
        body: "Enter the code sent to you phone {phone_number} to continue.",
        redactedPhoneNumber: "(***)*****35",
        errorOtpMessage: "Error confirming verification code",
        resendButtonText: "Resend code",
        cannotVerifyButtonText: "I cannot verify this phone number",
        otpLength: 6
    )
}

extension VerificationPageMock {
    func makeWithDigitalIdUploadEnabled(
        idDocumentTypeAllowlist: [String: String]? = nil
    ) throws -> StripeAPI.VerificationPage {
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: data()) as? [String: Any])
        var documentCapture = try XCTUnwrap(json["document_capture"] as? [String: Any])
        documentCapture["digital_id_upload_enabled"] = true
        json["document_capture"] = documentCapture
        if let idDocumentTypeAllowlist {
            var documentSelect = try XCTUnwrap(json["document_select"] as? [String: Any])
            documentSelect["id_document_type_allowlist"] = idDocumentTypeAllowlist
            json["document_select"] = documentSelect
        }
        let result: Result<StripeAPI.VerificationPage, Error> = STPAPIClient.decodeResponse(
            data: try JSONSerialization.data(withJSONObject: json),
            error: nil,
            response: HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)
        )
        return try result.get()
    }
}

extension StripeAPI.VerificationPage {
    func copy(
        experiments: [StripeAPI.VerificationPageStaticContentExperiment]? = nil,
        skipSuccessPage: Bool? = nil
    ) -> StripeAPI.VerificationPage {
        return .init(
            biometricConsent: biometricConsent,
            documentCapture: documentCapture,
            documentSelect: documentSelect,
            individual: individual,
            countryNotListed: countryNotListed,
            individualWelcome: individualWelcome,
            phoneOtp: phoneOtp,
            fallbackUrl: fallbackUrl,
            id: id,
            livemode: livemode,
            requirements: requirements,
            selfie: selfie,
            status: status,
            submitted: submitted,
            success: success,
            unsupportedClient: unsupportedClient,
            bottomsheet: bottomsheet,
            userSessionId: userSessionId,
            experiments: experiments ?? self.experiments,
            isStripe: isStripe,
            skipSuccessPage: skipSuccessPage ?? self.skipSuccessPage
        )
    }
}
