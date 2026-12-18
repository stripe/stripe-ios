//
//  String+Localized.swift
//  StripeIdentity
//
//  Created by Mel Ludowise on 9/27/21.
//  Copyright © 2021 Stripe, Inc. All rights reserved.
//

import Foundation
@_spi(InternalOnlyAPI) import StripeCore

// Localized strings that are used in multiple contexts. Collected here to avoid re-translation
// We use snake case to make long names easier to read.
extension String.Localized {
    // MARK: - Additional Info fields

    static var date_of_birth_invalid: String {
        STPLocalizedString(
            "Date of birth does not look valid",
            "Message for invalid Date of birth field"
        )
    }

    static var id_number_title: String {
        STPLocalizedString(
            "ID Number",
            "Label for ID number section"
        )
    }

    static var personal_id_number: String {
        STPLocalizedString(
            "Personal ID number",
            "Label for the personal id number field in the hosted verification details collection form for countries without an exception"
        )
    }

    static var last_4_of_ssn: String {
        STPLocalizedString(
            "Last 4 of Social Security number",
            "Label for the ID field to collect last 4 of social security number for US ID"
        )
    }

    static var individual_cpf: String {
        STPLocalizedString(
            "Individual CPF",
            "Label for the ID field to collect individual CPF for Brazilian ID"
        )
    }

    static var nric_or_fin: String {
        STPLocalizedString(
            "NRIC or FIN",
            "Label for the ID field to collect NRIC or FIN for Singaporean ID"
        )
    }

    // MARK: - Document Capture

    static var position_in_center: String {
        return STPLocalizedString(
            "Position your %@ in the center of the frame",
            "Instructional text for scanning front of a driver's license, passport, or government issued photo id")
    }

    static var flip_to_other_side: String {
        return STPLocalizedString(
            "Flip your %@ over to the other side",
            "Instructional text for scanning back of a driver's license, passport, or government issued photo id"
        )
    }

    static var back_of_id_not_detected: String {
        return STPLocalizedString(
            "Back of ID not detected",
            "Instructional text when the user is expected to scan the back of their ID but the camera is seeing the front or a passport instead"
        )
    }

    static var front_of_id_not_detected: String {
        return STPLocalizedString(
            "Front of ID not detected",
            "Instructional text when the user is expected to scan the front of their ID but the camera is seeing the back instead"
        )
    }

    static var position_in_center_identity_card: String {
        return STPLocalizedString(
            "Position your identity document in the center of the frame",
            "Instructional text for scanning front of a identity document")
    }

    static var flip_to_other_side_identity_card: String {
        return STPLocalizedString(
            "Flip your identity card over to the other side",
            "Instructional text for scanning back of a identity card"
        )
    }

    static var scanning: String {
        return STPLocalizedString(
            "Hold still, scanning",
            "Instructional text when camera is focusing on a document while scanning it"
        )
    }

    static var move_closer: String {
        return STPLocalizedString(
            "Move closer",
            "Instructional text when camera is too far from a document"
        )
    }

    static var move_farther: String {
        return STPLocalizedString(
            "Move farther",
            "Instructional text when camera is too close to a document"
        )
    }

    static var rotate_document: String {
        return STPLocalizedString(
            "Keep ID level",
            "Instructional text when user needs to rorate to document to align with camera"
        )
    }

    static var keep_fully_visibile: String {
        return STPLocalizedString(
            "Details not visible",
            "Instructional text when user needs remove anything blocking the document"
        )
    }

    static var align_document: String {
        return STPLocalizedString(
            "Keep ID level",
            "Instructional text when user align the edge with camera"
        )
    }

    static var increase_lighting: String {
        return STPLocalizedString(
            "Move to a well-lit area",
            "Instructional text when environement is too dark"
        )
    }

    static var decrease_lighting: String {
        return STPLocalizedString(
            "Details not visible",
            "Instructional text when environement is too bright"
        )
    }

    static var decrease_lighting_2: String {
        return STPLocalizedString(
            "Move to a darker area",
            "Instructional text when environement is too bright"
        )
    }

    static var reduce_glare: String {
        return STPLocalizedString(
            "Details not visible",
            "Instructional text when the document is too glarry"
        )
    }

    static var reduce_glare_2: String {
        return STPLocalizedString(
            "Try reduce glare and make ID visible",
            "Instructional text when the document is too glarry"
        )
    }

    static var reduce_blur: String {
        return STPLocalizedString(
            "Image is blurry. Hold your phone steady and try again.",
            "Instructional text when the document is too blurry"
        )
    }

    static var invalid_document: String {
        return STPLocalizedString(
            "Invalid document",
            "Instructional text when the scanned document appears not to be a valid ID document"
        )
    }

    static var center_id_in_view: String {
        return STPLocalizedString(
            "Center ID in view",
            "Instructional text when the document is not centered in the frame"
        )
    }

    static var point_camera_to_document: String {
        return STPLocalizedString(
            "No document detected",
            "Instructional text when there is no document in camera frame"
        )
    }

    // MARK: - Document Upload

    static var app_settings: String {
        STPLocalizedString(
            "App Settings",
            "Opens the app's settings in the Settings app"
        )
    }

    static var select: String {
        STPLocalizedString(
            "Select",
            "Button to select a file to upload"
        )
    }

    static var upload_your_photo_id: String {
        STPLocalizedString(
            "Upload your photo ID",
            "Title of document upload screen"
        )
    }

    static var liveCaptureMode: String {
        STPLocalizedString(
            "Auto",
            "Segmented control option for automatic identity document capture"
        )
    }

    static var manualCaptureMode: String {
        STPLocalizedString(
            "Manual",
            "Segmented control option for manual identity document upload"
        )
    }

    // MARK: - Camera Capturing

    static var upload_a_photo: String {
        STPLocalizedString(
            "Upload a Photo",
            "Button that opens file upload screen"
        )
    }

    static var havingTrouble: String {
        STPLocalizedString(
            "Having trouble?",
            "Link below the identity document scanner that opens other ways to provide the document"
        )
    }

    static var captureIDManually: String {
        STPLocalizedString(
            "Capture ID manually",
            "Bottom sheet option that switches the identity document scanner to manual capture"
        )
    }

    static var captureIDAutomatically: String {
        STPLocalizedString(
            "Capture ID automatically",
            "Bottom sheet option that switches the identity document scanner to automatic capture"
        )
    }

    static var try_again_button: String {
        STPLocalizedString(
            "Try Again",
            "Button to attempt to re-scan identity document image"
        )
    }

    static var noCameraAccessErrorTitleText: String {
        STPLocalizedString(
            "Camera permission",
            "Error title displayed to the user when camera permissions have been denied"
        )
    }

    static var noCameraAccessErrorBodyText: String {
        STPLocalizedString(
            "We need permission to use your camera. Please allow camera access in app settings.",
            "Line 1 of error text displayed to the user when camera permissions have been denied"
        )
    }

    static var timeoutErrorTitleText: String {
        STPLocalizedString(
            "Could not capture image",
            "Error title displayed to the user if we could not scan a high quality image of the user's identity document in a reasonable amount of time"
        )
    }

    static var timeoutErrorBodyText: String {
        STPLocalizedString(
            "We could not capture a high-quality image.",
            "Error text displayed to the user if we could not scan a high quality image of the user's identity document in a reasonable amount of time"
        )
    }

    static var unsavedChanges: String {
        STPLocalizedString(
            "Unsaved changes",
            "Title for warning alert"
        )
    }

    static var cameraUnavailableErrorTitleText: String {
        STPLocalizedString(
            "Camera unavailable",
            "Error title displayed to the user when the device's camera is not available"
        )
    }

    static var cameraUnavailableErrorBodyText: String {
        STPLocalizedString(
            "There was an error accessing the camera.",
            "Error text displayed to the user when the device's camera is not available"
        )
    }

    // MARK: - Phone
    static var phoneNumber: String {
        STPLocalizedString(
            "Phone Number",
            "Section title for collection phone number"
        )
    }

    // MARK: - Selfie
    static var selfieWarmupTitle: String {
        STPLocalizedString(
            "Get ready to take a selfie",
            "Title for selfie warmup page"
        )
    }

    static var selfieWarmupBody: String {
        STPLocalizedString(
            "Follow the instructions to take selfies to compare against the image on your photo ID.",
            "Body for selfie warmup page"
        )
    }

    static var selfieWarmupConsentTitle: String {
        STPLocalizedString(
            "Verify with a selfie",
            "Title for selfie warmup page with biometric training consent"
        )
    }

    static var selfieWarmupConsentBody: String {
        STPLocalizedString(
            "With your permission, Stripe may use your images to improve fraud detection. Declining doesn't affect your verification.",
            "Body for selfie warmup page with biometric training consent"
        )
    }

    static var selfieWarmupTrainingConsentTitle: String {
        STPLocalizedString(
            "Help us improve verifications",
            "Title for the optional training consent section on the selfie warmup page"
        )
    }

    static var allow: String {
        STPLocalizedString(
            "Allow",
            "Button text to allow the optional training consent choice"
        )
    }

    static var decline: String {
        STPLocalizedString(
            "Decline",
            "Button text to decline the optional training consent choice"
        )
    }

    // MARK: - DocumentFileUpload
    static var fileUploadInstructionText: String {
        STPLocalizedString(
            "Please upload images of the front and back of your identity document",
            "Instructions for uploading images of identity document"
        )
    }

    static var digitalIdFileUploadInstructionText: String {
        STPLocalizedString(
            "Download your digital ID from your government’s official app, then upload it below.",
            "Instructions for uploading a digital ID downloaded from a government app"
        )
    }

    static var fileUploadInstructionTextSpecific: String {
        STPLocalizedString(
            "Please upload images of the front and back of your %@",
            "Instructions for uploading images of a driver's license, government issued photo id, or passport"
        )
    }

    static var uploadYourSpecificDocument: String {
        STPLocalizedString(
            "Upload your %@",
            "Title of document upload screen"
        )
    }

    // MARK: - Document Selection Accessibility Labels
    static var selectFrontSpecificDocumentPhoto: String {
        STPLocalizedString(
            "Select front %@ photo",
            "Accessibility label to select a photo of front of driver's license, passport, or government issued photo id"
        )
    }

    static var selectBackSpecificDocumentPhoto: String {
        STPLocalizedString(
            "Select back %@ photo",
            "Accessibility label to select a photo of back of driver's license, passport, or government issued photo id"
        )
    }

    static var selectFrontIdentityDocumentPhoto: String {
        STPLocalizedString(
            "Select front identity document photo",
            "Accessibility label to select a photo of front of identity document"
        )
    }

    static var selectBackIdentityDocumentPhoto: String {
        STPLocalizedString(
            "Select back identity document photo",
            "Accessibility label to select a photo of back of identity document"
        )
    }

    // MARK: - Document Upload Accessibility Labels
    static var uploadingFrontSpecificDocumentPhoto: String {
        STPLocalizedString(
            "Uploading front %@ photo",
            "Accessibility label while photo of front of driver's license, passport, or government issued photo id is uploading"
        )
    }

    static var uploadingBackSpecificDocumentPhoto: String {
        STPLocalizedString(
            "Uploading back %@ photo",
            "Accessibility label while photo of back of driver's license, passport, or government issued photo id is uploading"
        )
    }

    static var uploadingFrontIdentityDocumentPhoto: String {
        STPLocalizedString(
            "Uploading front identity document photo",
            "Accessibility label while photo of front of identity document is uploading"
        )
    }

    static var uploadingBackIdentityDocumentPhoto: String {
        STPLocalizedString(
            "Uploading back identity document photo",
            "Accessibility label while photo of back of identity document is uploading"
        )
    }

    // MARK: - Document Upload Success Accessibility Labels
    static var frontSpecificDocumentPhotoUploadedSuccessfully: String {
        STPLocalizedString(
            "Front %@ photo successfully uploaded",
            "Accessibility label when front driver's license, passport, or government issued photo id photo has successfully uploaded"
        )
    }

    static var backSpecificDocumentPhotoUploadedSuccessfully: String {
        STPLocalizedString(
            "Back %@ photo successfully uploaded",
            "Accessibility label when back driver's license, passport, or government issued photo id photo has successfully uploaded"
        )
    }

    static var frontIdentityDocumentPhotoUploadedSuccessfully: String {
        STPLocalizedString(
            "Front identity document photo successfully uploaded",
            "Accessibility label when front identity document photo has successfully uploaded"
        )
    }

    static var backIdentityDocumentPhotoUploadedSuccessfully: String {
        STPLocalizedString(
            "Back identity document photo successfully uploaded",
            "Accessibility label when back identity document photo has successfully uploaded"
        )
    }

    // MARK: - Document Side Titles 
    static var frontOfSpecificDocument: String {
        STPLocalizedString(
            "Front of %@",
            "Title of ID document scanning screen when scanning the front of either a driver's license, passport, or government issued photo id "
        )
    }

    static var backOfSpecificDocument: String {
        STPLocalizedString(
            "Back of %@",
            "Title of ID document scanning screen when scanning the back of either a driver's license, passport, or government issued photo id"
        )
    }

    // MARK: - DocumentWarmup
    static var documentFrontWarmupTitle: String {
        STPLocalizedString(
            "Get ready to scan your photo ID",
            "Title for document front warmup page"
        )
    }

    static var documentFrontWarmupBody: String {
        STPLocalizedString(
            "Make sure you're in a well lit space.",
            "Body for selfie warmup page"
        )
    }

    static var acceptFormsOfId: String {
        STPLocalizedString(
            "Accepted forms of ID include",
            "Title for accepted types of ids"
        )
    }

    static var imReady: String {
        STPLocalizedString(
            "I'm ready",
            "Ready button text on warmup screen"
        )
    }

    static var documentChooseIdWarmupTitle: String {
        STPLocalizedString(
            "Choose how to verify your identity",
            "Title for document front warmup page when the user can upload a digital ID or scan a physical ID"
        )
    }

    static var digitalIdUploadHint: String {
        STPLocalizedString(
            "If you have a digital ID, you can upload it instead.",
            "Text below the accepted types of ids, telling users with a digital ID that they can upload it instead of scanning a physical ID"
        )
    }

    static var uploadDigitalId: String {
        STPLocalizedString(
            "Upload digital ID",
            "Button on document warmup page that opens the file upload screen for a digital ID"
        )
    }

    static var scanPhysicalId: String {
        STPLocalizedString(
            "Scan physical ID",
            "Button on document warmup page that opens the camera to scan a physical ID"
        )
    }

    static var passport: String {
        STPLocalizedString(
            "passport",
            "passport"
        )
    }

    static var governmentIssuedId: String {
        STPLocalizedString(
            "government-issued photo ID",
            "id issued by government"
        )
    }

    static var driverLicense: String {
        STPLocalizedString(
            "driver's license",
            "driver's license"
        )
    }

    // MARK: - Document Type Combinations for DocumentSide titles
    static var frontOfDriverLicenseOrPassport: String {
        STPLocalizedString(
            "Front of driver's license or passport",
            "Front of driver's license or passport"
        )
    }

    static var frontOfDriverLicenseOrGovernmentId: String {
        STPLocalizedString(
            "Front of driver's license or government-issued photo ID",
            "Front of driver's license or government-issued photo ID"
        )
    }

    static var backOfDriverLicenseOrGovernmentId: String {
        STPLocalizedString(
            "Back of driver's license or government-issued photo ID",
            "Back of driver's license or government-issued photo ID"
        )
    }

    static var frontOfPassportOrGovernmentId: String {
        STPLocalizedString(
            "Front of passport or government-issued photo ID",
            "Front of passport or government-issued photo ID"
        )
    }

    static var frontOfAllIdTypes: String {
        STPLocalizedString(
            "Front of driver's license, passport, or government-issued photo ID",
            "Front of driver's license, passport, or government-issued photo ID"
        )
    }

    // MARK: - Document Type Combinations for scanning instructions
    static var positionDriverLicenseOrPassport: String {
        STPLocalizedString(
            "Position your driver's license or passport in the center of the frame",
            "Position your driver's license or passport in the center of the frame"
        )
    }

    static var positionDriverLicenseOrGovernmentId: String {
        STPLocalizedString(
            "Position your driver's license or government-issued photo ID in the center of the frame",
            "Position your driver's license or government-issued photo ID in the center of the frame"
        )
    }

    static var flipDriverLicenseOrGovernmentId: String {
        STPLocalizedString(
            "Flip your driver's license or government-issued photo ID over to the other side",
            "Flip your driver's license or government-issued photo ID over to the other side"
        )
    }

    static var positionPassportOrGovernmentId: String {
        STPLocalizedString(
            "Position your passport or government-issued photo ID in the center of the frame",
            "Position your passport or government-issued photo ID in the center of the frame"
        )
    }

    static var positionAllIdTypes: String {
        STPLocalizedString(
            "Position your driver's license, passport, or government-issued photo ID in the center of the frame",
            "Position your driver's license, passport, or government-issued photo ID in the center of the frame"
        )
    }

}
