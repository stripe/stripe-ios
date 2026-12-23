//
//  IdentityAnalyticsClient.swift
//  StripeIdentity
//
//  Created by Mel Ludowise on 6/7/22.
//  Copyright © 2022 Stripe, Inc. All rights reserved.
//

import Foundation
@_spi(InternalOnlyAPI) import StripeCore
import UIKit

enum IdentityAnalyticsClientError: AnalyticLoggableErrorV2 {
    /// `startTrackingTimeToScreen` was called twice in a row without calling
    /// `stopTrackingTimeToScreenAndLogIfNeeded`
    case timeToScreenAlreadyStarted(
        alreadyStartedForScreen: IdentityAnalyticsClient.ScreenName?,
        requestedForScreen: IdentityAnalyticsClient.ScreenName?
    )

    func analyticLoggableSerializeForLogging() -> [String: Any] {
        var payload: [String: Any] = [
            "domain": (self as NSError).domain,
        ]
        switch self {
        case .timeToScreenAlreadyStarted(let alreadyStartedForScreen, let requestedForScreen):
            payload["type"] = "timeToScreenAlreadyStarted"
            if let alreadyStartedForScreen = alreadyStartedForScreen {
                payload["previous_tracked_screen"] = alreadyStartedForScreen.rawValue
            }
            if let requestedForScreen = requestedForScreen {
                payload["new_tracked_screen"] = requestedForScreen.rawValue
            }
        }
        return payload
    }
}

private enum CameraPermissionError: String, AnalyticLoggableStringErrorV2 {
    case denied = "cameraPermissionDenied"
    case unknown = "cameraPermissionUnknown"
}

/// Wrapper for AnalyticsClient that formats Identity-specific analytics
final class IdentityAnalyticsClient {

    enum EventName: String {
        // MARK: UI
        case sheetPresented = "sheet_presented"
        case sheetClosed = "sheet_closed"
        case verificationFailed = "verification_failed"
        case verificationCanceled = "verification_canceled"
        case verificationSucceeded = "verification_succeeded"
        case screenAppeared = "screen_presented"
        case cameraError = "camera_error"
        case cameraPermissionDenied = "camera_permission_denied"
        case cameraPermissionGranted = "camera_permission_granted"
        case documentCaptureTimeout = "document_timeout"
        case selfieCaptureTimeout = "selfie_timeout"
        case haveDigitalIdClicked = "have_digital_id_clicked"
        case havePhysicalIdClicked = "have_physical_id_clicked"
        // MARK: Performance
        case averageFPS = "average_fps"
        case modelPerformance = "model_performance"
        case imageUpload = "image_upload"
        case timeToScreen = "time_to_screen"
        // MARK: Errors
        case genericError = "generic_error"
        // MARK: Experiment
        case experimentExposure = "preloaded_experiment_retrieved"
    }

    enum ScreenName: String {
        case biometricConsent = "consent"
        case documentCapture = "live_capture"
        case documentFileUpload = "file_upload"
        case documentWarmup = "document_warmup"
        case documentChooseId = "document_choose_id"
        case selfieCapture = "selfie"
        case selfieWarmup = "selfie_warmup"
        case success = "confirmation"
        case individual = "individual"
        case phoneOtp = "phone_otp"
        case individual_welcome = "individual_welcome"
        case error = "error"
        case countryNotListed = "country_not_listed"
        case debug = "debug"
    }

    /// Name of the scanner logged in scanning performance events
    enum ScannerName: String {
        case document
        case selfie
    }

    enum CameraSource: String {
        case cameraSession = "camera_session"
        case imagePicker = "image_picker"
    }
    enum CameraEventKind: String {
        case permission = "permission"
        case runtimeError = "runtime_error"
    }

    static let sharedAnalyticsClient = AnalyticsClientV2(
        clientId: "mobile-identity-sdk",
        origin: "stripe-identity-ios"
    )

    let verificationSessionId: String
    let analyticsClient: AnalyticsClientV2Protocol

    /// Total number of times the front of the document was attempted to be scanned.
    private(set) var numDocumentFrontScanAttempts = 0

    /// Total number of times the back of the document was attempted to be scanned.
    private(set) var numDocumentBackScanAttempts = 0

    /// Total number of times a selfie was attempted to be scanned.
    private(set) var numSelfieScanAttempts = 0

    /// Tracks the start time for `timeToScreen` analytic
    private(set) var timeToScreenStartTime: Date?
    /// The last screen transitioned to for `timeToScreen` analytic
    private(set) var timeToScreenFromScreen: ScreenName?

    private(set) var blurScoreFront: Float?
    private(set) var blurScoreBack: Float?

    init(
        verificationSessionId: String,
        analyticsClient: AnalyticsClientV2Protocol = IdentityAnalyticsClient.sharedAnalyticsClient
    ) {
        self.verificationSessionId = verificationSessionId
        self.analyticsClient = analyticsClient
    }

    // MARK: - UI Events

    /// Increments the number of times a scan was initiated for the specified side of the document
    func countDidStartDocumentScan(for side: DocumentSide) {
        switch side {
        case .front:
            numDocumentFrontScanAttempts += 1
        case .back:
            numDocumentBackScanAttempts += 1
        }
    }

    /// Increments the number of times a scan was initiated for a selfie
    func countDidStartSelfieScan() {
        numSelfieScanAttempts += 1
    }

    func updateBlurScore(_ blurScore: Float, for side: DocumentSide) {
        if side == .front {
            blurScoreFront = blurScore
        } else {
            blurScoreBack = blurScore
        }
    }

    private func cameraMetadata(
        screenName: ScreenName,
        cameraSource: CameraSource,
        cameraEventKind: CameraEventKind
    ) -> [String: Any] {
        return [
            "screen_name": screenName.rawValue,
            "camera_source": cameraSource.rawValue,
            "camera_event_kind": cameraEventKind.rawValue,
        ]
    }

    private func cameraAccessState(isGranted: Bool?) -> String {
        guard let isGranted = isGranted else {
            return "unknown"
        }
        return isGranted ? "granted" : "denied"
    }

    private func cameraPermissionError(isGranted: Bool?) -> CameraPermissionError {
        guard let isGranted = isGranted else {
            return .unknown
        }
        if isGranted {
            assertionFailure("cameraPermissionError should not be created for granted camera access")
            return .unknown
        }
        return .denied
    }

    private func logAnalytic(
        _ eventName: EventName,
        metadata: [String: Any],
        verificationPage: StripeAPI.VerificationPage?
    ) {
        var metadata = metadata
        if let verificationPage = verificationPage {
            metadata["digital_id_upload_enabled"] = verificationPage.documentCapture.digitalIdUploadEnabled ?? false
            let userSessionId = verificationPage.userSessionId
            let experiments = verificationPage.experiments

            for exp in experiments {
                if exp.eventName == eventName.rawValue &&
                    (exp.eventMetadata.allSatisfy { (key, value) in
                        return metadata[key] as? String == value
                    }) {
                    analyticsClient.log(
                        eventName: EventName.experimentExposure.rawValue,
                        parameters: [
                            "arb_id": userSessionId,
                            "experiment_retrieved": exp.experimentName,
                        ]
                    )
                }
            }
        }

        analyticsClient.log(
            eventName: eventName.rawValue,
            parameters: [
                "verification_session": verificationSessionId,
                "event_metadata": metadata,
            ]
        )
    }

    /// Logs an event when the verification sheet is presented
    func logSheetPresented(sheetController: VerificationSheetControllerProtocol) {
        logAnalytic(
            .sheetPresented,
            metadata: [:],
            verificationPage: try? sheetController.verificationPageResponse?.get()
        )
    }

    /// Logs a closed, failed, or canceled analytic events, depending on the result
    func logSheetClosedFailedOrCanceled(
        result: IdentityVerificationSheet.VerificationFlowResult,
        sheetController: VerificationSheetControllerProtocol,
        filePath: StaticString = #filePath,
        line: UInt = #line
    ) {
        switch result {
        case .flowCompleted:
            logSheetClosed(
                sessionResult: "flow_complete",
                sheetController: sheetController
            )

        case .flowCanceled:
            logVerificationCanceled(
                sheetController: sheetController
            )
            logSheetClosed(
                sessionResult: "flow_canceled",
                sheetController: sheetController
            )

        case .flowFailed(let error):
            logVerificationFailed(
                sheetController: sheetController,
                error: error,
                filePath: filePath,
                line: line
            )
        }
    }

    /// Helper to create metadata common to flow outcome analytic events
    private func flowOutcomeCommonMetadataPayload(
        sheetController: VerificationSheetControllerProtocol
    ) -> [String: Any] {
        var metadata: [String: Any] = [:]

        if let verificationPage = try? sheetController.verificationPageResponse?.get() {
            metadata["require_selfie"] = verificationPage.requirements.missing.contains(.face)
            metadata["from_fallback_url"] = verificationPage.unsupportedClient
        }
        if let frontUploadMethod = sheetController.collectedData.idDocumentFront?.uploadMethod {
            metadata["doc_front_upload_type"] = frontUploadMethod.rawValue
        }
        if let backUploadMethod = sheetController.collectedData.idDocumentBack?.uploadMethod {
            metadata["doc_back_upload_type"] = backUploadMethod.rawValue
        }

        return metadata
    }

    private func addLastScreenNameIfAvailable(
        to metadata: inout [String: Any],
        sheetController: VerificationSheetControllerProtocol
    ) {
        if let lastScreenName = sheetController.flowController.analyticsLastScreen?.analyticsScreenName.rawValue {
            metadata["last_screen_name"] = lastScreenName
        }
    }

    /// Logs an event when the verification sheet is closed
    private func logSheetClosed(sessionResult: String, sheetController: VerificationSheetControllerProtocol) {
        var metadata = flowOutcomeCommonMetadataPayload(
            sheetController: sheetController
        )
        metadata["session_result"] = sessionResult
        addLastScreenNameIfAvailable(
            to: &metadata,
            sheetController: sheetController
        )
        logAnalytic(
            .sheetClosed,
            metadata: metadata,
            verificationPage: try? sheetController.verificationPageResponse?.get()
        )
    }

    /// Logs an event when verification sheet fails
    private func logVerificationFailed(
        sheetController: VerificationSheetControllerProtocol,
        error: Error,
        filePath: StaticString,
        line: UInt
    ) {
        var metadata = flowOutcomeCommonMetadataPayload(
            sheetController: sheetController
        )
        addLastScreenNameIfAvailable(
            to: &metadata,
            sheetController: sheetController
        )
        metadata["error"] = AnalyticsClientV2.serialize(
            error: error,
            filePath: filePath,
            line: line
        )

        logAnalytic(.verificationFailed, metadata: metadata, verificationPage: try? sheetController.verificationPageResponse?.get())
    }

    /// Logs an event when verification sheet is canceled
    private func logVerificationCanceled(
        sheetController: VerificationSheetControllerProtocol
    ) {
        var metadata = flowOutcomeCommonMetadataPayload(
            sheetController: sheetController
        )
        addLastScreenNameIfAvailable(
            to: &metadata,
            sheetController: sheetController
        )

        logAnalytic(.verificationCanceled, metadata: metadata, verificationPage: try? sheetController.verificationPageResponse?.get())
    }

    /// Logs an event when verification sheet succeeds
    func logVerificationSucceeded(
        sheetController: VerificationSheetControllerProtocol
    ) {
        var metadata = flowOutcomeCommonMetadataPayload(
            sheetController: sheetController
        )

        metadata["doc_front_retry_times"] = max(0, numDocumentFrontScanAttempts - 1)
        metadata["doc_back_retry_times"] = max(0, numDocumentBackScanAttempts - 1)
        metadata["selfie_retry_times"] = max(0, numSelfieScanAttempts - 1)

        if let frontScore = sheetController.collectedData.frontDocumentScore {
            metadata["doc_front_model_score"] = frontScore.value
        }
        if let backScore = sheetController.collectedData.idDocumentBack?.backScore {
            metadata["doc_back_model_score"] = backScore.value
        }
        if let bestFaceScore = sheetController.collectedData.face?.bestFaceScore {
            metadata["selfie_model_score"] = bestFaceScore.value
        }
        if let blurScoreFront = blurScoreFront {
            metadata["doc_front_blur_score"] = blurScoreFront
        }
        if let blurScoreBack = blurScoreBack {
            metadata["doc_back_blur_score"] = blurScoreBack
        }

        logAnalytic(.verificationSucceeded, metadata: metadata, verificationPage: try? sheetController.verificationPageResponse?.get())
    }

    /// Logs an event when a screen is presented
    func logScreenAppeared(
        screenName: ScreenName,
        previousScreenName: ScreenName? = nil,
        sheetController: VerificationSheetControllerProtocol
    ) {
        var metadata: [String: Any] = [
            "screen_name": screenName.rawValue,
        ]
        if let previousScreenName = previousScreenName {
            metadata["previous_screen_name"] = previousScreenName.rawValue
        }

        logAnalytic(.screenAppeared, metadata: metadata, verificationPage: try? sheetController.verificationPageResponse?.get())
    }

    /// Logs an event when a camera error occurs
    func logCameraError(
        sheetController: VerificationSheetControllerProtocol,
        error: Error,
        screenName: ScreenName,
        cameraSource: CameraSource,
        filePath: StaticString = #filePath,
        line: UInt = #line
    ) {
        var metadata = cameraMetadata(
            screenName: screenName,
            cameraSource: cameraSource,
            cameraEventKind: .runtimeError
        )
        metadata["error"] = AnalyticsClientV2.serialize(
            error: error,
            filePath: filePath,
            line: line
        )
        logAnalytic(.cameraError, metadata: metadata, verificationPage: try? sheetController.verificationPageResponse?.get())
    }

    /// Logs a permission analytic when camera access is checked prior to starting a camera session
    func logCameraPermissionsChecked(
        sheetController: VerificationSheetControllerProtocol,
        isGranted: Bool?,
        screenName: ScreenName,
        cameraSource: CameraSource,
        filePath: StaticString = #filePath,
        line: UInt = #line
    ) {
        guard isGranted != true else {
            var metadata = cameraMetadata(
                screenName: screenName,
                cameraSource: cameraSource,
                cameraEventKind: .permission
            )
            metadata["camera_access_state"] = cameraAccessState(isGranted: isGranted)
            logAnalytic(
                .cameraPermissionGranted,
                metadata: metadata,
                verificationPage: try? sheetController.verificationPageResponse?.get()
            )
            return
        }
        logCameraPermissionDeniedOrUnknown(
            sheetController: sheetController,
            isGranted: isGranted,
            screenName: screenName,
            cameraSource: cameraSource,
            filePath: filePath,
            line: line
        )
    }

    /// Logs a permission analytic only when camera access is denied or unknown
    func logCameraPermissionDeniedOrUnknown(
        sheetController: VerificationSheetControllerProtocol,
        isGranted: Bool?,
        screenName: ScreenName,
        cameraSource: CameraSource,
        filePath: StaticString = #filePath,
        line: UInt = #line
    ) {
        guard isGranted != true else {
            return
        }
        var metadata = cameraMetadata(
            screenName: screenName,
            cameraSource: cameraSource,
            cameraEventKind: .permission
        )
        metadata["camera_access_state"] = cameraAccessState(isGranted: isGranted)

        logAnalytic(
            .cameraPermissionDenied,
            metadata: metadata,
            verificationPage: try? sheetController.verificationPageResponse?.get()
        )

        metadata["error"] = AnalyticsClientV2.serialize(
            error: cameraPermissionError(isGranted: isGranted),
            filePath: filePath,
            line: line
        )
        logAnalytic(
            .cameraError,
            metadata: metadata,
            verificationPage: try? sheetController.verificationPageResponse?.get()
        )
    }

    /// Logs an event when document capture times out
    func logDocumentCaptureTimeout(
        documentSide: DocumentSide,
        sheetController: VerificationSheetControllerProtocol
    ) {
        logAnalytic(
            .documentCaptureTimeout,
            metadata: [
                "side": documentSide.rawValue,
            ],
            verificationPage: try? sheetController.verificationPageResponse?.get()
        )
    }

    /// Logs an event when the user chooses to upload a digital ID on the document warmup screen
    func logHaveDigitalIdClicked(sheetController: VerificationSheetControllerProtocol) {
        logAnalytic(.haveDigitalIdClicked, metadata: [:], verificationPage: try? sheetController.verificationPageResponse?.get())
    }

    /// Logs an event when the user chooses to scan a physical ID on the document warmup screen
    func logHavePhysicalIdClicked(sheetController: VerificationSheetControllerProtocol) {
        logAnalytic(.havePhysicalIdClicked, metadata: [:], verificationPage: try? sheetController.verificationPageResponse?.get())
    }

    /// Logs an event when selfie capture times out
    func logSelfieCaptureTimeout(sheetController: VerificationSheetControllerProtocol) {
        logAnalytic(.selfieCaptureTimeout, metadata: [:], verificationPage: try? sheetController.verificationPageResponse?.get())
    }

    // MARK: - Performance Events

    /// Logs the a scan's average number of frames per seconds processed
    func logAverageFramesPerSecond(
        averageFPS: Double,
        numFrames: Int,
        scannerName: ScannerName,
        sheetController: VerificationSheetControllerProtocol
    ) {
        logAnalytic(
            .averageFPS,
            metadata: [
                "type": scannerName.rawValue,
                "value": averageFPS,
                "frames": numFrames,
            ],
            verificationPage: try? sheetController.verificationPageResponse?.get()
        )
    }

    /// Logs the average inference and post-processing times for every ML model used for one scan
    @MainActor
    func logModelPerformance(
        mlModelMetricsTrackers: [MLDetectorMetricsTrackerProtocol],
        sheetController: VerificationSheetControllerProtocol
    ) {
        for metricsTracker in mlModelMetricsTrackers {
            // Cache values to avoid weakly capturing performanceTracker
            let modelName = metricsTracker.modelName
            let metrics = metricsTracker.getPerformanceMetrics()
            guard metrics.numFrames > 0 else {
                continue
            }

            logModelPerformance(
                modelName: modelName,
                averageMetrics: metrics.averageMetrics,
                numFrames: metrics.numFrames,
                sheetController: sheetController
            )
        }
    }

    /// Logs an ML model's average inference and post-process time during a scan
    private func logModelPerformance(
        modelName: String,
        averageMetrics: MLDetectorMetricsTracker.Metrics,
        numFrames: Int,
        sheetController: VerificationSheetControllerProtocol
    ) {
        logAnalytic(
            .modelPerformance,
            metadata: [
                "ml_model": modelName,
                "inference": averageMetrics.inference.milliseconds,
                "postprocess": averageMetrics.postProcess.milliseconds,
                "frames": numFrames,
            ],
            verificationPage: try? sheetController.verificationPageResponse?.get()
        )
    }

    /// Logs the time it takes to upload an image along with its file size and compression quality
    @MainActor
    func logImageUpload(
        timeToUpload: TimeInterval,
        compressionQuality: CGFloat,
        fileId: String,
        fileName: String,
        fileSizeBytes: Int,
        sheetController: VerificationSheetControllerProtocol
    ) {
        // NOTE: File size is logged in kB
        let metadata: [String: Any] = [
            "value": timeToUpload.milliseconds,
            "id": fileId,
            "compression_quality": compressionQuality,
            "file_name": fileName,
            "file_size": fileSizeBytes / 1024,
        ]

        logAnalytic(.imageUpload, metadata: metadata, verificationPage: try? sheetController.verificationPageResponse?.get())
    }

    /// Tracks the time when a user taps a button to continue to the next screen.
    /// Should be followed by a call to `stopTrackingTimeToScreenAndLogIfNeeded`
    /// when the next screen appears.
    func startTrackingTimeToScreen(
        from fromScreen: ScreenName?,
        sheetController: VerificationSheetControllerProtocol
    ) {
        if timeToScreenStartTime != nil {
            logGenericError(
                error: IdentityAnalyticsClientError.timeToScreenAlreadyStarted(
                    alreadyStartedForScreen: timeToScreenFromScreen,
                    requestedForScreen: fromScreen
                ),
                sheetController: sheetController
            )
        }
        timeToScreenStartTime = Date()
        timeToScreenFromScreen = fromScreen
    }

    /// Clears an in-progress measurement when the action ends without navigating.
    func cancelTrackingTimeToScreen() {
        timeToScreenStartTime = nil
        timeToScreenFromScreen = nil
    }

    /// Logs the time it takes for a screen to appear after the user takes an
    /// action to proceed to the next screen in the flow.
    /// If `startTrackingTimeToScreen` was not called before calling this method,
    /// an analytic is not logged.
    func stopTrackingTimeToScreenAndLogIfNeeded(
        to toScreen: ScreenName,
        sheetController: VerificationSheetControllerProtocol
    ) {
        let endTime = Date()

        defer {
            // Reset state properties
            self.timeToScreenStartTime = nil
            self.timeToScreenFromScreen = nil
        }

        // This method could be called unnecessarily from `viewDidAppear` in the
        // case that the view controller was presenting another screen that was
        // dismissed or the back button was used. Only log an analytic if there's
        // `startTrackingTimeToScreen` was called.
        guard let startTime = timeToScreenStartTime,
            timeToScreenFromScreen != toScreen
        else {
            return
        }

        var metadata: [String: Any] = [
            "value": endTime.timeIntervalSince(startTime).milliseconds,
            "to_screen_name": toScreen.rawValue,
        ]
        if let fromScreen = timeToScreenFromScreen {
            metadata["from_screen_name"] = fromScreen.rawValue
        }

        logAnalytic(.timeToScreen, metadata: metadata, verificationPage: try? sheetController.verificationPageResponse?.get())
    }

    // MARK: - Error Events

    /// Logs when an error occurs.
    func logGenericError(
        error: Error,
        additionalMetadata: [String: Any] = [:],
        filePath: StaticString = #filePath,
        line: UInt = #line,
        sheetController: VerificationSheetControllerProtocol
    ) {
        var metadata = additionalMetadata
        metadata["error_details"] = AnalyticsClientV2.serialize(
            error: error,
            filePath: filePath,
            line: line
        )
        logAnalytic(
            .genericError,
            metadata: metadata,
            verificationPage: try? sheetController.verificationPageResponse?.get()
        )
    }

    static func logUnscopedGenericError(
        _ error: Error,
        context: String,
        additionalMetadata: [String: Any] = [:],
        filePath: StaticString = #filePath,
        line: UInt = #line
    ) {
        var eventMetadata = additionalMetadata
        eventMetadata["error_context"] = context
        eventMetadata["error_details"] = AnalyticsClientV2.serialize(
            error: error,
            filePath: filePath,
            line: line
        )

        sharedAnalyticsClient.log(
            eventName: EventName.genericError.rawValue,
            parameters: [
                "event_metadata": eventMetadata,
            ]
        )
    }
}
