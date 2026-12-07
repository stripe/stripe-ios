//
//  NetworkedIdentityFlowViewController.swift
//  StripeIdentity
//

@_spi(InternalOnlyAPI) import StripeCore
@_spi(InternalOnlyAPI) import StripeUICore
import UIKit

@MainActor
protocol NetworkedIdentityFlowViewControllerDelegate: AnyObject {
    func networkedIdentityFlowViewControllerDidCancel(
        _ viewController: NetworkedIdentityFlowViewController
    )

    func networkedIdentityFlowViewController(
        _ viewController: NetworkedIdentityFlowViewController,
        didRequestFullCapture reason: NetworkedIdentityFallbackReason
    )

    func networkedIdentityFlowViewController(
        _ viewController: NetworkedIdentityFlowViewController,
        didCompleteWith result: Result<StripeAPI.VerificationPageData, Error>
    )
}

/// Presents the contract-backed portion of Networked Identity without deciding how it enters
/// or exits the VerificationSheet flow.
@MainActor
final class NetworkedIdentityFlowViewController: UIViewController {
    struct Content {
        struct Email {
            let title: String
            let body: String
            let reauthenticationTitle: String
            let reauthenticationBody: String
            let continueButtonText: String
        }

        struct OTP {
            let title: String
            let sendingBody: (String) -> String
            let body: (String) -> String
            let invalidCodeMessage: String
            var resendButtonText: String = String.Localized.resend_code
        }

        struct Documents {
            let title: String
            let body: String
            let loadingTitle: String
            let loadingBody: String
            let label: NetworkedIdentityDocumentSelectionView.LabelProvider
            let accessibilityLabel: NetworkedIdentityDocumentSelectionView.AccessibilityLabelProvider
            var continueButtonText: String = String.Localized.continue
        }

        let email: Email
        let otp: OTP
        let documents: Documents
        let manualCaptureButtonText: String
        let cancelButtonText: String
    }

    enum VisibleStep: Equatable {
        case email
        case otp
        case documents
    }

    private enum AccessibilityScreen: Equatable {
        case email
        case otpSending
        case otp
        case documentLoading
        case documents
        case attachmentPending
        case skipPending
    }

    private let coordinator: NetworkedIdentityCoordinator
    private let content: Content
    private let postAccessibilityNotification: @MainActor (UIAccessibility.Notification, Any?) -> Void
    private let flowView = IdentityFlowView()
    private var displayedPhoneNumber: String?
    private var displayedOTPBody: String?
    private var hasFinished = false
    private var previousInteractivePopGestureEnabled: Bool?
    private var announcedAccessibilityScreen: AccessibilityScreen?
    private var pendingAccessibilityScreen: AccessibilityScreen?
    private weak var pendingAccessibilityFocusView: UIView?
    private var hasAnnouncedCurrentOTPError = false
    private var shouldUseProvidedEmailOnAppearance = false

    weak var delegate: NetworkedIdentityFlowViewControllerDelegate?

    let emailView: NetworkedIdentityEmailView
    let documentSelectionView = NetworkedIdentityDocumentSelectionView()
    private(set) var phoneOtpView: PhoneOtpView?
    private(set) var visibleStep: VisibleStep?

    init(
        coordinator: NetworkedIdentityCoordinator,
        content: Content = .networkedIdentity,
        providedEmailAddress: String? = nil,
        postAccessibilityNotification: @escaping @MainActor (UIAccessibility.Notification, Any?) -> Void = {
            UIAccessibility.post(notification: $0, argument: $1)
        }
    ) {
        self.coordinator = coordinator
        self.content = content
        self.postAccessibilityNotification = postAccessibilityNotification
        emailView = NetworkedIdentityEmailView(bodyText: content.email.body)
        super.init(nibName: nil, bundle: nil)

        if let providedEmailAddress {
            let trimmedEmailAddress = providedEmailAddress.trimmingCharacters(in: .whitespacesAndNewlines)
            emailView.emailElement.setText(trimmedEmailAddress)
            // Input sanitization must not silently change which account we look up.
            shouldUseProvidedEmailOnAppearance = emailView.emailAddress == trimmedEmailAddress
                && emailView.hasValidEmailAddress
        }

        coordinator.delegate = self
        emailView.delegate = self
        documentSelectionView.delegate = self
        navigationItem.hidesBackButton = true

        // #TODO - Networked Identity: Replace this local canonical Link asset only if the final
        // mobile handoff supplies a Networked Identity-specific brand lockup.
        let logoView = UIImageView(image: Image.linkLogo.makeImage())
        logoView.contentMode = .scaleAspectFit
        logoView.isAccessibilityElement = true
        logoView.accessibilityLabel = "Link"
        logoView.accessibilityTraits = .header
        logoView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            logoView.widthAnchor.constraint(equalToConstant: 72),
            logoView.heightAnchor.constraint(equalToConstant: 24),
        ])
        navigationItem.leftBarButtonItem = UIBarButtonItem(customView: logoView)
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            barButtonSystemItem: .close,
            target: self,
            action: #selector(didTapCancel)
        )
        navigationItem.rightBarButtonItem?.accessibilityLabel = content.cancelButtonText
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        Task { @MainActor [coordinator] in
            coordinator.abandon()
        }
        NotificationCenter.default.removeObserver(self)
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        view = flowView
        view.backgroundColor = .systemBackground
        flowView.tintColor = .label
        observeKeyboardNotifications()
        render(coordinator.state)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)

        // #TODO - Networked Identity: Confirm this provisional email-screen behavior with design.
        // A valid supplied email starts lookup once; reauthentication remains an explicit action.
        if shouldUseProvidedEmailOnAppearance {
            shouldUseProvidedEmailOnAppearance = false
            if coordinator.state == .collectEmail {
                submitEmail()
            }
        }

        postPendingAccessibilityScreenChangeIfNeeded()
        if coordinator.state == .awaitingOTP,
           coordinator.lastOTPError == .invalidCode {
            announceInvalidOTPErrorIfNeeded()
        }
        if coordinator.state == .collectEmail || coordinator.state == .reauthenticationRequired {
            emailView.beginEditing()
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)

        guard let interactivePopGestureRecognizer = navigationController?.interactivePopGestureRecognizer else {
            return
        }
        previousInteractivePopGestureEnabled = interactivePopGestureRecognizer.isEnabled
        interactivePopGestureRecognizer.isEnabled = false
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)

        if let previousInteractivePopGestureEnabled {
            navigationController?.interactivePopGestureRecognizer?.isEnabled =
                previousInteractivePopGestureEnabled
            self.previousInteractivePopGestureEnabled = nil
        }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)

        if isBeingDismissed
            || isMovingFromParent
            || navigationController?.isBeingDismissed == true {
            coordinator.abandon()
        }
    }

    func chooseManualCapture() {
        coordinator.chooseManualCapture()
    }

    func cancel() {
        coordinator.cancel()
    }
}

extension NetworkedIdentityFlowViewController.Content {
    /// Provisional content from the current standardized Link login reference.
    ///
    /// #TODO - Networked Identity: Split the save and reuse copy, localize the Networked
    /// Identity-specific strings, and replace provisional content when the final mobile copy is approved.
    static var networkedIdentity: Self {
        let documentLabel: NetworkedIdentityDocumentSelectionView.LabelProvider = { document in
            let type: String
            switch document.documentType {
            case .drivingLicense:
                type = "Driver's license"
            case .passport:
                type = "Passport"
            case .idCard:
                type = "Identity card"
            case .unparsable:
                type = "Identity document"
            }
            guard let documentNumber = document.redactedDocumentNumber,
                  !documentNumber.isEmpty else {
                return type
            }
            return "\(type) \(documentNumber)"
        }

        return .init(
            email: .init(
                title: "Continue with Link",
                body: "Sign in to use a saved ID.",
                reauthenticationTitle: "Continue with Link",
                reauthenticationBody: "Sign in again to continue.",
                continueButtonText: "Continue"
            ),
            otp: .init(
                title: String.Localized.confirm_its_you,
                sendingBody: {
                    String(format: String.Localized.enter_code_sent_to, $0)
                },
                body: {
                    String(format: String.Localized.enter_code_sent_to, $0)
                },
                invalidCodeMessage: STPLocalizedString(
                    "The verification code you entered is incorrect.",
                    "Error message shown when the user enters an incorrect verification code."
                )
            ),
            documents: .init(
                title: "Choose a saved ID",
                body: "Select an ID to continue.",
                loadingTitle: "Finding your saved IDs",
                loadingBody: "This should only take a moment.",
                label: documentLabel,
                accessibilityLabel: { document, isSelected in
                    let label = documentLabel(document)
                    return isSelected ? "\(label), selected" : label
                }
            ),
            manualCaptureButtonText: "Manually verify identity",
            cancelButtonText: String.Localized.close
        )
    }
}

// MARK: - Rendering

private extension NetworkedIdentityFlowViewController {
    func render(_ state: NetworkedIdentityState) {
        switch state {
        case .otpStartPending, .awaitingOTP, .otpConfirmPending:
            break
        default:
            clearOTPView()
        }

        switch state {
        case .collectEmail, .lookupPending, .reauthenticationRequired:
            renderEmail(state: state)
        case .otpStartPending, .awaitingOTP, .otpConfirmPending:
            renderOTP(state: state)
        case .documentsPending:
            renderDocumentLoading()
        case .selectDocument, .selectedDocument:
            renderDocuments()
        case .attachmentPending, .skipPending:
            renderActionPending()
        case .completed:
            // Completion delivers the server requirements to the host, not verification success.
            // The host may still be submitting; don't leave an enabled close action on this
            // terminal screen while it waits to be replaced by the ordinary Identity flow.
            navigationItem.rightBarButtonItem?.isEnabled = false
        case .fullCaptureFallback:
            // The coordinator's dedicated fallback callback carries the reason.
            break
        case .cancelled:
            finishCancellationIfNeeded()
        }
    }

    func renderEmail(state: NetworkedIdentityState) {
        visibleStep = .email
        let isReauthentication = state == .reauthenticationRequired
        let isLoading = state == .lookupPending
        let title = isReauthentication
            ? content.email.reauthenticationTitle
            : content.email.title
        let body = isReauthentication
            ? content.email.reauthenticationBody
            : content.email.body

        emailView.configure(bodyText: body, isEnabled: !isLoading)
        configureFlow(
            with: .init(
                headerViewModel: plainHeader(title: title),
                contentView: emailView,
                buttons: [
                    .init(
                        text: content.email.continueButtonText,
                        state: isLoading
                            ? .loading
                            : (emailView.hasValidEmailAddress ? .enabled : .disabled),
                        configuration: .networkedIdentityPrimary(),
                        didTap: { [weak self] in
                            self?.submitEmail()
                        }
                    ),
                    manualCaptureButton(),
                ]
            )
        )
        announceScreenChangeIfNeeded(.email, focusView: emailView.emailElement.view)
        if isReauthentication, view.window != nil {
            emailView.beginEditing()
        }
    }

    func renderOTP(state: NetworkedIdentityState) {
        visibleStep = .otp
        let showsInvalidCodeError = state == .awaitingOTP
            && coordinator.lastOTPError == .invalidCode
        if !showsInvalidCodeError {
            hasAnnouncedCurrentOTPError = false
        }
        let phoneNumber = coordinator.redactedFormattedPhoneNumber ?? ""
        let body = state == .otpStartPending
            ? content.otp.sendingBody(phoneNumber)
            : content.otp.body(phoneNumber)
        if state == .otpStartPending
            || phoneOtpView == nil
            || phoneNumber != displayedPhoneNumber
            || body != displayedOTPBody {
            clearOTPView()
            displayedPhoneNumber = phoneNumber
            displayedOTPBody = body
            let phoneOtpView = PhoneOtpView(
                otpLength: 6,
                body: body,
                errorString: content.otp.invalidCodeMessage,
                style: .networkedIdentity
            )
            phoneOtpView.delegate = self
            self.phoneOtpView = phoneOtpView
        }

        guard let phoneOtpView else {
            return
        }
        switch state {
        case .awaitingOTP where showsInvalidCodeError:
            phoneOtpView.configure(with: .ErrorOTP)
        case .awaitingOTP:
            phoneOtpView.configure(with: .InputtingOTP)
        case .otpStartPending, .otpConfirmPending:
            phoneOtpView.configure(with: .SubmittingOTP(""))
        default:
            return
        }

        configureFlow(
            with: .init(
                headerViewModel: plainHeader(title: content.otp.title),
                contentView: phoneOtpView,
                buttons: [
                    .init(
                        text: content.otp.resendButtonText,
                        state: state == .awaitingOTP ? .enabled : .disabled,
                        isPrimary: false,
                        configuration: .networkedIdentitySecondary(),
                        didTap: { [weak self] in
                            self?.coordinator.resendOTP()
                        }
                    ),
                    manualCaptureButton(configuration: .networkedIdentityPlain()),
                ]
            )
        )
        // #TODO - Networked Identity: Add alternate-channel controls when their API contracts
        // are available. Resend follows the existing Link SMS API.
        announceScreenChangeIfNeeded(
            state == .otpStartPending ? .otpSending : .otp,
            focusView: phoneOtpView
        )
        if showsInvalidCodeError {
            announceInvalidOTPErrorIfNeeded()
        }
    }

    func renderDocuments() {
        visibleStep = .documents
        documentSelectionView.configure(
            bodyText: content.documents.body,
            documents: coordinator.availableDocuments,
            selectedDocumentID: coordinator.selectedDocument?.id,
            labelProvider: content.documents.label,
            accessibilityLabelProvider: content.documents.accessibilityLabel
        )
        var buttons: [IdentityFlowView.ViewModel.Button] = []
        if coordinator.supportsDocumentAttachment {
            buttons.append(
                .init(
                    text: content.documents.continueButtonText,
                    state: coordinator.selectedDocument == nil ? .disabled : .enabled,
                    configuration: .networkedIdentityPrimary(),
                    didTap: { [weak self] in
                        self?.coordinator.continueWithSelectedDocument()
                    }
                )
            )
        }
        buttons.append(manualCaptureButton())
        configureFlow(
            with: .init(
                headerViewModel: plainHeader(
                    title: content.documents.title,
                    topInset: NetworkedIdentityUI.compactHeaderTopInset
                ),
                contentView: documentSelectionView,
                buttons: buttons
            )
        )
        announceScreenChangeIfNeeded(
            .documents,
            focusView: documentSelectionView.accessibilityFocusView
        )

        // The preceding Identity welcome screen discloses sharing document/selfie data.
        // Explicit Continue mints and redeems the selected document's one-time capability.
        // #TODO - Networked Identity: Replace the provisional list treatment when a final
        // multi-document mobile frame is approved.
    }

    func renderActionPending() {
        visibleStep = .documents
        let title = coordinator.state == .skipPending
            ? STPLocalizedString("Continuing without Link", "Loading title when skipping Link identity reuse")
            : STPLocalizedString("Reusing your identity document", "Loading title when attaching a saved identity document")
        documentSelectionView.configureLoading(bodyText: "", accessibilityLabel: title)
        configureFlow(
            with: .init(
                headerViewModel: plainHeader(title: title),
                contentView: documentSelectionView,
                buttons: []
            )
        )
        announceScreenChangeIfNeeded(
            coordinator.state == .skipPending ? .skipPending : .attachmentPending,
            focusView: documentSelectionView.accessibilityFocusView
        )
    }

    func renderDocumentLoading() {
        visibleStep = .documents
        documentSelectionView.configureLoading(bodyText: content.documents.loadingBody)
        configureFlow(
            with: .init(
                headerViewModel: plainHeader(title: content.documents.loadingTitle),
                contentView: documentSelectionView,
                buttons: [manualCaptureButton()]
            )
        )
        announceScreenChangeIfNeeded(
            .documentLoading,
            focusView: documentSelectionView.accessibilityFocusView
        )
    }

    func plainHeader(
        title: String,
        topInset: CGFloat = NetworkedIdentityUI.centeredHeaderTopInset
    ) -> HeaderView.ViewModel {
        .init(
            backgroundColor: .systemBackground,
            headerType: .plain,
            titleText: title,
            titleFont: NetworkedIdentityUI.titleFont,
            titleTextColor: .label,
            titleTextAlignment: .center,
            topInset: topInset
        )
    }

    func manualCaptureButton(
        configuration: Button.Configuration = .networkedIdentitySecondary()
    ) -> IdentityFlowView.ViewModel.Button {
        .init(
            text: content.manualCaptureButtonText,
            isPrimary: false,
            configuration: configuration,
            didTap: { [weak self] in
                self?.chooseManualCapture()
            }
        )
    }

    func configureFlow(with viewModel: IdentityFlowView.ViewModel) {
        do {
            try flowView.configure(with: viewModel)
        } catch {
            stpAssertionFailure("Networked Identity flow configuration failed: \(error)")
        }
    }

    private func announceScreenChangeIfNeeded(
        _ screen: AccessibilityScreen,
        focusView: UIView
    ) {
        guard announcedAccessibilityScreen != screen else {
            pendingAccessibilityScreen = nil
            pendingAccessibilityFocusView = nil
            return
        }
        pendingAccessibilityScreen = screen
        pendingAccessibilityFocusView = focusView
        postPendingAccessibilityScreenChangeIfNeeded()
    }

    private func postPendingAccessibilityScreenChangeIfNeeded() {
        guard view.window != nil,
              let pendingAccessibilityScreen,
              announcedAccessibilityScreen != pendingAccessibilityScreen else {
            return
        }
        let focusView = pendingAccessibilityFocusView
        announcedAccessibilityScreen = pendingAccessibilityScreen
        self.pendingAccessibilityScreen = nil
        pendingAccessibilityFocusView = nil
        postAccessibilityNotification(.screenChanged, focusView)
    }

    private func announceInvalidOTPErrorIfNeeded() {
        guard !hasAnnouncedCurrentOTPError, view.window != nil else {
            return
        }
        hasAnnouncedCurrentOTPError = true
        postAccessibilityNotification(.announcement, content.otp.invalidCodeMessage)
    }

    func clearOTPView() {
        phoneOtpView?.clear()
        phoneOtpView?.delegate = nil
        phoneOtpView = nil
        displayedPhoneNumber = nil
        displayedOTPBody = nil
        hasAnnouncedCurrentOTPError = false
    }

    func submitEmail() {
        guard emailView.hasValidEmailAddress else {
            emailView.emailElement.showValidationErrors()
            return
        }
        coordinator.start(emailAddress: emailView.emailAddress)
    }
}

// MARK: - Coordinator delegate

extension NetworkedIdentityFlowViewController: NetworkedIdentityCoordinatorDelegate {
    func networkedIdentityCoordinator(
        _ coordinator: NetworkedIdentityCoordinator,
        didCompleteWith result: Result<StripeAPI.VerificationPageData, Error>
    ) {
        guard !hasFinished else { return }
        hasFinished = true
        delegate?.networkedIdentityFlowViewController(self, didCompleteWith: result)
    }

    func networkedIdentityCoordinator(
        _ coordinator: NetworkedIdentityCoordinator,
        didTransitionTo state: NetworkedIdentityState
    ) {
        guard isViewLoaded else {
            return
        }
        render(state)
    }

    func networkedIdentityCoordinatorDidRequestFullCaptureFallback(
        _ coordinator: NetworkedIdentityCoordinator
    ) {
        guard !hasFinished, let reason = coordinator.fallbackReason else {
            return
        }
        hasFinished = true
        delegate?.networkedIdentityFlowViewController(self, didRequestFullCapture: reason)
    }
}

// MARK: - Screen delegates

extension NetworkedIdentityFlowViewController: @MainActor NetworkedIdentityEmailViewDelegate {
    func networkedIdentityEmailViewDidUpdate(_ view: NetworkedIdentityEmailView) {
        guard coordinator.state == .collectEmail || coordinator.state == .reauthenticationRequired else {
            return
        }
        renderEmail(state: coordinator.state)
    }

    func networkedIdentityEmailViewDidSubmit(_ view: NetworkedIdentityEmailView) {
        submitEmail()
    }
}

extension NetworkedIdentityFlowViewController: @MainActor PhoneOtpViewDelegate {
    func didInputFullOtp(newOtp: String) {
        coordinator.submitOTP(newOtp)
    }

    func viewStateDidUpdate() {
        // PhoneOtpView reports its own rendering changes; no surrounding UI changes are needed.
    }
}

extension NetworkedIdentityFlowViewController: @MainActor NetworkedIdentityDocumentSelectionViewDelegate {
    func networkedIdentityDocumentSelectionView(
        _ view: NetworkedIdentityDocumentSelectionView,
        didSelect document: NetworkedIdentityDocument
    ) {
        coordinator.selectDocument(document)
    }
}

// MARK: - Completion and keyboard handling

private extension NetworkedIdentityFlowViewController {
    @objc func didTapCancel() {
        cancel()
    }

    func finishCancellationIfNeeded() {
        guard !hasFinished else {
            return
        }
        hasFinished = true
        delegate?.networkedIdentityFlowViewControllerDidCancel(self)
    }

    func observeKeyboardNotifications() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(keyboardWillChange),
            name: UIResponder.keyboardWillHideNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(keyboardWillChange),
            name: UIResponder.keyboardWillChangeFrameNotification,
            object: nil
        )
    }

    @objc func keyboardWillChange(notification: Notification) {
        guard let keyboardValue = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey]
            as? NSValue else {
            return
        }
        flowView.adjustScrollViewForKeyboard(
            keyboardValue.cgRectValue,
            isKeyboardHidden: notification.name == UIResponder.keyboardWillHideNotification
        )
    }
}
