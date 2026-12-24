//
//  VoiceOverTest.swift
//  StripeIdentityTests
//

@_spi(InternalOnlyAPI) import StripeCameraCoreTestUtils
@_spi(InternalOnlyAPI) import StripeCore
import XCTest

@testable import StripeIdentity

final class VoiceOverTest: XCTestCase {
    private let window = UIWindow()
    private let sheetController = VerificationSheetControllerMock()
    private var posted: [(notification: UIAccessibility.Notification, argument: Any?)] = []

    override func setUp() {
        super.setUp()
        VoiceOver.post = { [weak self] in self?.posted.append(($0, $1)) }
    }

    override func tearDown() {
        VoiceOver.post = UIAccessibility.post
        window.isHidden = true
        super.tearDown()
    }

    func testNewScreenStartsAtItsTitle() throws {
        let page = try VerificationPageMock.response200.make()
        let navigationController = UINavigationController()
        show(navigationController)

        // When a new screen appears
        navigationController.setViewControllers(
            [try DocumentWarmupViewController(sheetController: sheetController, staticContent: page.documentSelect, offersDigitalIdUpload: false)],
            animated: false
        )
        waitForAnnouncement()

        // Then VoiceOver goes to its title
        XCTAssertEqual(posted.map(\.notification), [.screenChanged])
        XCTAssertEqual(try focusedElement().accessibilityTraits, .header)

        // When the user comes back to it from another screen
        posted = []
        navigationController.pushViewController(UIViewController(), animated: false)
        waitForAnnouncement()
        navigationController.popViewController(animated: false)
        waitForAnnouncement()

        // Then UIKit selects the focus
        XCTAssertTrue(posted.isEmpty)
    }

    func testDocumentCaptureAnnouncesNewGuidanceAndFocusesErrors() throws {
        // Given a document scan on screen
        let page = try VerificationPageMock.response200.make()
        let viewController = DocumentCaptureViewController(
            apiConfig: page.documentCapture,
            initialState: .scanning(.front, nil),
            sheetController: sheetController,
            cameraSession: MockTestCameraSession(),
            cameraPermissionsManager: MockCameraPermissionsManager(),
            documentUploader: DocumentUploaderMock(),
            anyDocumentScanner: .init(ImageScannerMock<DocumentScannerOutput?>()),
            concurrencyManager: ImageScanningConcurrencyManagerMock(),
            appSettingsHelper: MockAppSettingsHelper(),
            avaialableIDTypes: []
        )
        let navigationController = UINavigationController(rootViewController: viewController)
        show(navigationController)
        waitForAnnouncement()

        // When a frame arrives that does not change the guidance
        posted = []
        viewController.imageScanningSessionDidUpdate(viewController.imageScanningSession)
        waitForAnnouncement()

        // Then VoiceOver gets nothing
        XCTAssertTrue(posted.isEmpty)

        // When the image is captured
        viewController.imageScanningSession.setStateScanned(expectedClassification: .front, capturedData: UIImage())
        waitForAnnouncement()

        // Then the new text is spoken
        XCTAssertEqual(posted.last?.notification, .announcement)
        XCTAssertEqual(posted.last?.argument as? String, "Scanned")

        // When the scan of the back starts and times out
        viewController.imageScanningSession.startScanning(expectedClassification: .back)
        viewController.imageScanningSession.startTimeoutTimer(expectedClassification: .back)
        viewController.imageScanningSession.timeoutTimer?.fire()
        waitForAnnouncement()

        // Then VoiceOver goes to the error title, and older guidance does not follow
        XCTAssertEqual(posted.last?.notification, .layoutChanged)
        XCTAssertEqual(try focusedElement().accessibilityTraits, .header)

        // When the user comes back from another screen
        navigationController.pushViewController(UIViewController(), animated: false)
        waitForAnnouncement()
        posted = []
        navigationController.popViewController(animated: false)
        waitForAnnouncement()

        // Then VoiceOver goes to the camera content again
        XCTAssertEqual(posted.map(\.notification), [.screenChanged])
        XCTAssertEqual(try focusedElement().accessibilityTraits, .header)

        // When an alert covers the error
        posted = []
        viewController.present(UIViewController(), animated: false)
        viewController.imageScanningSessionDidUpdate(viewController.imageScanningSession)
        waitForAnnouncement()

        // Then VoiceOver stays in the alert
        XCTAssertTrue(posted.isEmpty)
    }

    func testGuidanceIsAnnouncedWhenItIsStable() {
        // Given
        let view = SelfieScanningView()
        show(view)

        // When the guidance changes with each frame
        [.placeFace, .moveCloser, .placeFace, .moveCloser].forEach { configure(view, with: $0) }
        waitForAnnouncement()

        // Then only the last text is spoken
        XCTAssertEqual(posted.map(\.argument) as? [String], ["Move closer"])
    }

    func testGuidanceGetsTheFocusAfterItWaited() {
        // Given
        let view = SelfieScanningView()
        let viewController = UIViewController()
        viewController.view = view
        show(viewController)
        configure(view, with: .placeFace)

        // When the guidance changes while another screen is in front
        show(UIViewController())
        configure(view, with: .moveCloser)
        waitForAnnouncement()

        // Then nothing is spoken
        XCTAssertTrue(posted.isEmpty)

        // When the screen is in front again
        show(viewController)
        waitForAnnouncement()

        // Then VoiceOver goes to the new guidance
        XCTAssertEqual(posted.map(\.notification), [.layoutChanged])
        XCTAssertEqual((posted.last?.argument as? UIView)?.accessibilityLabel, "Move closer")
    }

    func testClosedScreenStopsWaiting() {
        // Given a view that something still holds after the flow closed
        let view = SelfieScanningView()
        configure(view, with: .placeFace)

        // When its text changes
        configure(view, with: .moveCloser)
        RunLoop.main.run(until: Date() + 2.6)

        // Then it does not wait for the screen any more
        show(view)
        waitForAnnouncement()
        XCTAssertTrue(posted.isEmpty)
    }

    func testUploadScreenAnnouncesStatusAndFocusesTheBack() throws {
        // Given
        let documentUploader = DocumentUploaderMock()
        let viewController = DocumentFileUploadViewController(
            requireLiveCapture: false,
            sheetController: sheetController,
            documentUploader: documentUploader,
            cameraPermissionsManager: MockCameraPermissionsManager(),
            appSettingsHelper: MockAppSettingsHelper(),
            availableIDTypes: ["driving_license"]
        )
        let navigationController = UINavigationController(rootViewController: viewController)
        show(navigationController)
        waitForAnnouncement()

        // When the upload of the front starts
        posted = []
        documentUploader.frontUploadStatus = .inProgress
        viewController.updateUI()
        waitForAnnouncement()

        // Then the status is spoken
        XCTAssertEqual(posted.map(\.argument) as? [String], ["Uploading front driver's license photo"])

        // When the user keeps a rejected front on the error screen and the back is necessary
        navigationController.pushViewController(UIViewController(), animated: false)
        waitForAnnouncement()
        sheetController.collectedData = try XCTUnwrap(VerificationPageDataUpdateMock.default.collectedData)
        navigationController.popViewController(animated: false)
        waitForAnnouncement()

        // Then VoiceOver goes to the new row for the back
        XCTAssertEqual(try focusedElement().accessibilityLabel, "Select back driver's license photo")
    }

    func testPhoneCodeFocusesProgressAndError() throws {
        // Given
        let view = PhoneOtpView(otpLength: 6, body: "", errorString: "Wrong code")
        show(view)

        // When the code is sent
        view.configure(with: .SubmittingOTP("123456"))

        // Then
        XCTAssertEqual(try focusedElement().accessibilityLabel, "Loading")

        // When the code is wrong
        view.configure(with: .ErrorOTP)

        // Then
        XCTAssertEqual((try focusedElement() as? UILabel)?.text, "Wrong code")
    }
}

private extension VoiceOverTest {
    func show(_ viewController: UIViewController) {
        window.rootViewController = viewController
        window.makeKeyAndVisible()
    }

    func show(_ view: UIView) {
        let viewController = UIViewController()
        viewController.view = view
        show(viewController)
    }

    func waitForAnnouncement() {
        RunLoop.main.run(until: Date() + 0.6)
    }

    func configure(_ view: SelfieScanningView, with statusText: SelfieScanningView.ViewModel.StatusText) {
        view.configure(
            with: .init(
                state: .videoPreview(
                    MockTestCameraSession(),
                    showFlashAnimation: false,
                    statusText: statusText,
                    captureGuideHighlight: .none
                ),
                instructionalText: ""
            ),
            sheetController: nil
        )
    }

    /// The first accessible element in the view that got the focus last.
    func focusedElement() throws -> UIView {
        func firstElement(in view: UIView) -> UIView? {
            guard !view.isHidden else { return nil }
            if view is UILabel || view.isAccessibilityElement { return view }
            return view.subviews.lazy.compactMap(firstElement).first
        }
        return try XCTUnwrap(firstElement(in: XCTUnwrap(posted.last?.argument as? UIView)))
    }
}
