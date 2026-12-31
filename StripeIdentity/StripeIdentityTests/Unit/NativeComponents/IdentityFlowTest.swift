//
//  IdentityFlowTest.swift
//  StripeIdentityTests
//
//  Created by Stripe on 12/24/26.
//  Copyright © 2026 Stripe, Inc. All rights reserved.
//

// The fake camera exists only in simulator builds
#if targetEnvironment(simulator)

@_spi(InternalOnlyAPI) import StripeCameraCoreTestUtils
@_spi(InternalOnlyAPI) import StripeCoreTestUtils
@_spi(InternalOnlyAPI) import StripeUICore
import UIKit
import XCTest

// swift-format-ignore
@testable @_spi(InternalOnlyAPI) import StripeCameraCore
@testable @_spi(InternalOnlyAPI) import StripeCore
@testable import StripeIdentity

/// Interruptions, retakes and retries in the real sheet controller, flow controller and screens.
/// Only the backend, the camera with its permission, the ML scanners and their loader, the analytics
/// client and the selfie sound are fakes.
///
/// This target has no host app. So the tests open the capture screens themselves, because the flow
/// controller asks for the real camera permission, and they do not cover pickers, alerts and sheets.
final class IdentityFlowTest: XCTestCase {
    private let documentScanner = DocumentScannerMock()
    private let faceScanner = FaceScannerMock(scanResult: .success(.validFace))

    private var window: UIWindow!
    private var backend: FakeIdentityBackend!
    private var flowController: VerificationSheetFlowController!
    private var sheetController: VerificationSheetController!

    override func setUp() {
        super.setUp()
        UIView.setAnimationsEnabled(false)
        STPLocalizationUtils.overrideLanguage(to: "en")
    }

    override func tearDown() {
        // Stops the camera
        flowController?.navigationController.viewControllers = []
        window?.isHidden = true
        STPLocalizationUtils.overrideLanguage(to: nil)
        UIView.setAnimationsEnabled(true)
        super.tearDown()
    }

    func testDocumentScanContinuesAfterBackground() throws {
        // Given a photo of the front
        try startFlow(missing: [.idDocumentFront, .idDocumentBack])
        try openDocumentCapture()
        try scanDocument(.front)

        // When the app goes to the background before the user accepts it
        sendAppToBackgroundAndBack()
        try tap("Continue")
        // ...and again during the scan of the back
        try waitForText("Back of driver's license or government-issued photo ID")
        sendAppToBackgroundAndBack()
        try scanDocument(.back)
        try tap("Continue")

        // Then the front is photo 1. The back is photo 3, because the camera stopped in the background.
        try waitFor("success") { self.screen is SuccessViewController }
        XCTAssertEqual(backend.photosOfUpdates, [["1"], ["3"]])
    }

    func testSelfieStartsAgainAfterBackground() throws {
        // Given the first frames of a selfie
        try startFlow(missing: [.face])
        try openSelfieCapture()
        try waitForText("Hold still...")

        // When
        sendAppToBackgroundAndBack()

        // Then the selfie has no frame from before
        try waitFor("success") { self.screen is SuccessViewController }
        XCTAssertEqual(backend.photosOfUpdates, [["2"]])
    }

    func testDocumentRetakes() throws {
        // Given
        try startFlow(missing: [.idDocumentFront, .idDocumentBack])
        try openDocumentCapture()

        // When the upload fails
        backend.failNext = .upload
        try scanDocument(.front)
        try tap("Continue")
        try tap("Go Back")
        // ...and the backend rejects the second photo
        backend.rejectsNextUpdate = true
        try scanDocument(.front)
        try tap("Continue")
        try tap("Take a new photo")
        try scanDocument(.front)
        try tap("Continue")

        // Then the third photo is accepted
        try waitForText("Back of driver's license or government-issued photo ID")
        XCTAssertEqual(backend.photosOfUpdates, [["2"], ["3"]])
    }

    func testSelfieRetakes() throws {
        // Given
        try startFlow(missing: [.face])

        // When the upload fails
        backend.failNext = .upload
        try openSelfieCapture()
        try waitForText("Go Back")
        // ...and the backend rejects the second selfie
        backend.rejectsNextUpdate = true
        try tap("Go Back")
        try waitForText("Take a new photo")
        // ...and the submission of the third selfie fails
        backend.failNext = .submit
        try tap("Take a new photo")
        try tap("Go Back")

        // Then the fourth selfie is submitted
        try waitFor("success") { self.screen is SuccessViewController }
        XCTAssertEqual(backend.photosOfUpdates, [["2"], ["3"], ["4"]])
        XCTAssertEqual(backend.submitCount, 2)
    }

    func testTryAgainAfterTimeouts() throws {
        // Given
        try startFlow(missing: [.idDocumentFront, .face])

        // When
        let documentCapture = try openDocumentCapture()
        try timeOut { documentCapture.imageScanningSession.timeoutTimer }
        try tap("Try Again")
        try scanDocument(.front)
        try tap("Continue")
        try waitFor("selfie warmup") { self.screen is SelfieWarmupViewController }

        faceScanner.scanResult = .failure(NSError.stp_genericConnectionError())
        let selfieCapture = try openSelfieCapture()
        try timeOut { selfieCapture.imageScanningSession.timeoutTimer }
        faceScanner.scanResult = .success(.validFace)
        try tap("Try Again")

        // Then
        try waitFor("success") { self.screen is SuccessViewController }
        XCTAssertEqual(backend.photosOfUpdates, [["2"], ["2"]])
    }

    func testConsentCanBeSentAgainAfterError() throws {
        // Given
        try startFlow(missing: [.biometricConsent, .idDocumentFront])
        backend.failNext = .update
        try tap("Agree and continue")

        // When
        try tap("Go Back")
        try tap("Agree and continue")

        // Then
        try waitFor("document warmup") { self.screen is DocumentWarmupViewController }
    }
}

// MARK: - Steps

private extension IdentityFlowTest {
    func startFlow(missing: Set<StripeAPI.VerificationPageFieldType>) throws {
        // Three samples make a selfie fast, and are enough for a first, a best and a last one
        let json = try XCTUnwrap(String(bytes: VerificationPageMock.response200.data(), encoding: .utf8))
            .replacingOccurrences(of: #""num_samples": 8"#, with: #""num_samples": 3"#)
        let page = try StripeJSONDecoder().decode(StripeAPI.VerificationPage.self, from: Data(json.utf8))
        backend = FakeIdentityBackend(page: page.copyWithNewMissings(newMissings: missing))
        flowController = VerificationSheetFlowController(configuration: .init(brandLogo: UIImage()))
        sheetController = VerificationSheetController(
            apiClient: backend,
            flowController: flowController,
            mlModelLoader: IdentityMLModelLoaderMock(),
            analyticsClient: .init(verificationSessionId: "", analyticsClient: MockAnalyticsClientV2())
        )
        window = UIWindow(frame: CGRect(x: 0, y: 0, width: 375, height: 812))
        window.rootViewController = flowController.navigationController
        window.isHidden = false
        sheetController.loadAndUpdateUI(skipTestMode: false)
        try waitFor("the first screen") { !(self.screen is LoadingViewController) }
    }

    @discardableResult
    func openDocumentCapture() throws -> DocumentCaptureViewController {
        let permissions = MockCameraPermissionsManager()
        let capture = DocumentCaptureViewController(
            apiConfig: backend.page.documentCapture,
            sheetController: sheetController,
            cameraSession: makeCamera(),
            cameraPermissionsManager: permissions,
            documentUploader: flowController.makeDocumentUploader(
                staticContent: backend.page,
                sheetController: sheetController
            ),
            anyDocumentScanner: .init(documentScanner),
            avaialableIDTypes: backend.page.documentSelect.idDocumentTypeAllowlistKeys,
            bestFramePicker: .init(window: 0)
        )
        try open(capture, with: permissions)
        return capture
    }

    @discardableResult
    func openSelfieCapture() throws -> SelfieCaptureViewController {
        let selfiePage = try XCTUnwrap(backend.page.selfie)
        let permissions = MockCameraPermissionsManager()
        let capture = SelfieCaptureViewController(
            apiConfig: selfiePage,
            sheetController: sheetController,
            cameraSession: makeCamera(),
            selfieUploader: SelfieUploader(
                imageUploader: .init(configuration: .init(from: selfiePage), sheetController: sheetController)
            ),
            anyFaceScanner: .init(faceScanner),
            captureAcceptanceFeedbackGenerator: SilentFeedbackGenerator(),
            cameraPermissionsManager: permissions
        )
        try open(capture, with: permissions)
        return capture
    }

    /// Shows photo 1, and the next photo each time that it starts again.
    func makeCamera() -> CameraSessionProtocol {
        return MockSimulatorCameraSession(images: (1...9).map(NumberedPhoto.make))
    }

    func open(_ capture: UIViewController, with permissions: MockCameraPermissionsManager) throws {
        flowController.transition(to: capture, shouldAnimate: false, completion: {})
        try waitFor("the camera request") { permissions.didRequestCameraAccess }
        permissions.respondToRequest(granted: true)
    }

    func scanDocument(_ side: DocumentSide) throws {
        documentScanner.scanResult = .success(.clearPhoto(of: side))
        try waitFor("a photo of the \(side)") { self.button("Continue") != nil }
        documentScanner.scanResult = .success(nil)
    }

    func timeOut(_ timer: () -> Timer?) throws {
        try waitFor("a running timeout") { timer()?.isValid == true }
        timer()?.fire()
        try waitForText("Could not capture image")
    }

    func sendAppToBackgroundAndBack() {
        NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        NotificationCenter.default.post(name: UIApplication.willEnterForegroundNotification, object: nil)
    }

    /// `sendActions(for:)` does nothing here, because without a host app there is no `UIApplication`.
    func tap(_ title: String) throws {
        try waitFor("button \"\(title)\"") { self.button(title) != nil }
        let button = try XCTUnwrap(button(title))
        for target in button.allTargets {
            for action in button.actions(forTarget: target, forControlEvent: .touchUpInside) ?? [] {
                (target as NSObject).perform(Selector(action), with: button)
            }
        }
    }

    // MARK: What the user sees

    var screen: UIViewController {
        return flowController.navigationController.topViewController!
    }

    var visibleViews: [UIView] {
        func visible(_ view: UIView) -> [UIView] {
            return view.isHidden ? [] : [view] + view.subviews.flatMap(visible)
        }
        return visible(screen.view)
    }

    var visibleTexts: [String] {
        return visibleViews.compactMap { ($0 as? UILabel)?.text }
    }

    func button(_ title: String) -> Button? {
        // UIKit ignores touches while a screen opens or closes
        guard flowController.navigationController.transitionCoordinator == nil else { return nil }
        return visibleViews.lazy.compactMap { $0 as? Button }.first { $0.title == title && $0.isEnabled }
    }

    func waitForText(_ text: String) throws {
        try waitFor("\"\(text)\"") { self.visibleTexts.contains(text) }
    }

    func waitFor(_ description: String, _ condition: () -> Bool) throws {
        struct Timeout: Error { let message: String }
        let deadline = Date().addingTimeInterval(10)
        while !condition() {
            guard Date() < deadline else {
                throw Timeout(message: "Did not see \(description). \(type(of: screen)) shows \(visibleTexts)")
            }
            RunLoop.main.run(until: Date().addingTimeInterval(0.001))
        }
    }
}

// MARK: - Fakes

/// Keeps the accepted data and returns what is still missing. The ID of a file is the number of its photo.
private final class FakeIdentityBackend: IdentityAPIClient {
    enum Request {
        case upload, update, submit
    }

    let verificationSessionId = "VS_123"
    let page: StripeAPI.VerificationPage
    var failNext: Request?
    var rejectsNextUpdate = false

    private(set) var photosOfUpdates: [Set<String>] = []
    private(set) var submitCount = 0
    private var accepted: Set<StripeAPI.VerificationPageFieldType> = []

    init(page: StripeAPI.VerificationPage) {
        self.page = page
    }

    func getIdentityVerificationPage() -> Promise<StripeAPI.VerificationPage> {
        return Promise(value: page)
    }

    func uploadImage(
        _ image: UIImage,
        compressionQuality: CGFloat,
        purpose: String,
        fileName: String
    ) -> Future<STPAPIClient.FileAndUploadMetrics> {
        let promise = Promise<STPAPIClient.FileAndUploadMetrics>()
        // The uploader calls this on its image encoding queue
        DispatchQueue.main.async {
            promise.fullfill(with: self.result(of: .upload, (
                file: StripeFile(
                    created: Date(),
                    id: String(NumberedPhoto.number(of: image)),
                    purpose: .identityPrivate,
                    size: 1,
                    type: "jpg"
                ),
                metrics: .init(timeToUpload: 0, fileSizeBytes: 1)
            )))
        }
        return promise
    }

    func updateIdentityVerificationPageData(
        updating verificationData: StripeAPI.VerificationPageDataUpdate
    ) -> Promise<StripeAPI.VerificationPageData> {
        let data = verificationData.collectedData!
        photosOfUpdates.append(data.photos)
        var errors: [StripeAPI.VerificationPageDataRequirementError] = []
        if rejectsNextUpdate {
            rejectsNextUpdate = false
            errors = [
                .init(
                    backButtonText: "Take a new photo",
                    body: "The photo is not clear",
                    continueButtonText: nil,
                    requirement: data.collectedTypes.first!,
                    title: "Photo rejected"
                ),
            ]
        } else if failNext != .update {
            if verificationData.clearData?.idDocumentFront == true {
                accepted.remove(.idDocumentFront)
            }
            accepted.formUnion(data.collectedTypes)
        }
        return respond(to: .update, errors: errors)
    }

    func submitIdentityVerificationPage() -> Promise<StripeAPI.VerificationPageData> {
        submitCount += 1
        return respond(to: .submit)
    }

    private func respond(
        to request: Request,
        errors: [StripeAPI.VerificationPageDataRequirementError] = []
    ) -> Promise<StripeAPI.VerificationPageData> {
        let promise = Promise<StripeAPI.VerificationPageData>()
        promise.fullfill(with: result(of: request, .init(
            id: verificationSessionId,
            requirements: .init(errors: errors, missing: page.requirements.missing.subtracting(accepted)),
            status: .requiresInput,
            submitted: request == .submit,
            closed: request == .submit
        )))
        return promise
    }

    private func result<Response>(of request: Request, _ response: Response) -> Result<Response, Error> {
        guard failNext == request else { return .success(response) }
        failNext = nil
        return .failure(NSError.stp_genericConnectionError())
    }

    // Test mode and phone verification are not part of these flows
    func verifyTestVerificationSession(simulateDelay: Bool) -> Promise<StripeAPI.VerificationPageData> { fatalError() }
    func unverifyTestVerificationSession(simulateDelay: Bool) -> Promise<StripeAPI.VerificationPageData> { fatalError() }
    func generatePhoneOtp() -> Promise<StripeAPI.VerificationPageData> { fatalError() }
    func cannotPhoneVerifyOtp() -> Promise<StripeAPI.VerificationPageData> { fatalError() }
}

/// A photo with one shade of gray, so that its number can still be read after crop and resize.
private enum NumberedPhoto {
    static func make(_ number: Int) -> UIImage {
        return UIGraphicsImageRenderer(size: CGSize(width: 90, height: 120)).image {
            UIColor(white: CGFloat(number) / 10, alpha: 1).setFill()
            $0.fill($0.format.bounds)
        }
    }

    static func number(of image: UIImage) -> Int {
        var gray: UInt8 = 0
        CGContext(
            data: &gray, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 1,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
        )!.draw(image.cgImage!, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return Int((CGFloat(gray) / 25.5).rounded())
    }
}

private struct SilentFeedbackGenerator: SelfieCaptureFeedbackGeneratorProtocol {
    func notifyCaptureAccepted() {}
}

private extension StripeAPI.VerificationPageCollectedData {
    /// The photos of all files in this data
    var photos: Set<String> {
        let ids = [
            idDocumentFront?.highResImage, idDocumentFront?.lowResImage,
            idDocumentBack?.highResImage, idDocumentBack?.lowResImage,
            face?.firstHighResImage, face?.firstLowResImage,
            face?.bestHighResImage, face?.bestLowResImage,
            face?.lastHighResImage, face?.lastLowResImage,
        ]
        return Set(ids.compactMap { $0 })
    }
}

private extension Optional where Wrapped == DocumentScannerOutput {
    static func clearPhoto(of side: DocumentSide) -> DocumentScannerOutput? {
        return .legacy(
            .init(
                classification: side == .front ? .idCardFront : .idCardBack,
                documentBounds: CGRect(x: 0.1, y: 0.33, width: 0.8, height: 0.33),
                allClassificationScores: [:]
            ),
            nil,
            .init(hasMotionBlur: false, iou: nil, frameCount: 0, duration: 0),
            nil,
            .init(isBlurry: false, variance: 0.1)
        )
    }
}

private extension FaceScannerOutput {
    static let validFace = FaceScannerOutput(
        faceDetectorOutput: .init(
            predictions: [.init(rect: CGRect(x: 0.3, y: 0.3, width: 0.4, height: 0.4), score: 0.9)]
        ),
        cameraProperties: nil,
        motionBlurResult: nil,
        isValid: true
    )
}

#endif
