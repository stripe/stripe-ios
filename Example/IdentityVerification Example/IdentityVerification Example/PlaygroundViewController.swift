//
//  PlaygroundViewController.swift
//  IdentityVerification Example
//
//  Created by Mel Ludowise on 3/3/21.
//

@_spi(InternalOnlyAPI) import StripeIdentity
@_spi(InternalOnlyAPI) import StripeUICore
import UIKit

class PlaygroundViewController: UIViewController {

    // Constants
    // View and fork the backend code here: https://codesandbox.io/p/devbox/dsx4vq
    let baseURL = "https://stripe-mobile-identity-verification-playground.stripedemos.com"
    let verifyEndpoint = "/verification-sessions"
    let testVerifyEndpoint = "/test/verification-sessions"
    let reuseEndpoint = "/reuse-verification-session"
    private var is3DFaceCaptureEnabled: Bool {
        return faceCaptureEnabledSwitch.isOn
    }

    // Outlets
    @IBOutlet private weak var nativeOrWebSelector: UISegmentedControl!
    @IBOutlet private weak var newOrReuseSelector: UISegmentedControl!
    @IBOutlet private weak var testModeContainerView: UIStackView!
    @IBOutlet private weak var testModeSwitch: UISwitch!
    @IBOutlet private weak var verificationTypeSelector: UISegmentedControl!
    @IBOutlet private weak var drivingLicenseSwitch: UISwitch!
    @IBOutlet private weak var passportSwitch: UISwitch!
    @IBOutlet private weak var idCardSwitch: UISwitch!
    @IBOutlet private weak var requireIDNumberSwitch: UISwitch!
    @IBOutlet private weak var requireAddressSwitch: UISwitch!
    @IBOutlet private weak var requireLiveCaptureSwitch: UISwitch!
    @IBOutlet private weak var requireSelfieSwitch: UISwitch!
    @IBOutlet private weak var verificationTypeContainerView: UIStackView!
    @IBOutlet private weak var documentOptionsContainerView: UIStackView!
    @IBOutlet private weak var nativeComponentsOptionsContainerView: UIStackView!
    @IBOutlet private weak var reuseVerificationIDContainerView: UIStackView!
    @IBOutlet private weak var reuseVerificationSessionIDInput: UITextField!

    @IBOutlet weak var phoneOptionsContainerView: UIStackView!
    @IBOutlet private weak var verifyButton: UIButton!
    @IBOutlet private weak var activityIndicator: UIActivityIndicatorView!

    @IBOutlet weak var otpCheckSelector: UISegmentedControl!
    @IBOutlet weak var requirePhoneNumberSwitch: UISwitch!

    @IBOutlet weak var otpCheckContainerView: UIStackView!
    @IBOutlet weak var phoneOtpContainerView: UIStackView!

    @IBOutlet weak var fallbackToDocumentSwitch: UISwitch!
    private let faceCaptureEnabledSwitch = UISwitch()
    private let faceCaptureEnabledContainerView = UIStackView()

    private let phoneElement: PhoneNumberElement

    private let phoneView: UIView

    private let networkedIdentityView = NetworkedIdentityPlaygroundView()
    private let scrollView = UIScrollView()

    enum InvocationType: CaseIterable {
        case native
        case web
        case link
    }

    enum CreationMethod: CaseIterable {
        case new
        case reuse
    }

    enum VerificationType: String, CaseIterable {
        case document = "document"
        case idNumber = "id_number"
        case address = "address"
        case phone = "phone"
    }

    enum DocumentAllowedType: String {
        case drivingLicense = "driving_license"
        case passport
        case idCard = "id_card"
    }

    enum OtpCheckType: String, CaseIterable {
        case attempt = "attempt"
        case none = "none"
        case required = "required"
    }

    var otpCheckType: OtpCheckType {
        return OtpCheckType.allCases[otpCheckSelector.selectedSegmentIndex]
    }

    var noOtpCheckSegmentIndex: Int {
        return OtpCheckType.allCases.firstIndex(of: .none)!
    }

    /// Use native SDK or web redirect
    var invocationType: InvocationType {
        return InvocationType.allCases[nativeOrWebSelector.selectedSegmentIndex]
    }

    /// Create new verification or reuse existing one
    var creationMethod: CreationMethod {
        return CreationMethod.allCases[newOrReuseSelector.selectedSegmentIndex]
    }

    /// VerificationType specified in the UI toggle
    var verificationType: VerificationType {
        return VerificationType.allCases[verificationTypeSelector.selectedSegmentIndex]
    }

    private var requireMatchingSelfie: Bool {
        guard requireSelfieSwitch.isOn else {
            return false
        }

        switch verificationType {
        case .document:
            return true
        case .phone:
            return fallbackToDocumentSwitch.isOn
        case .idNumber, .address:
            return false
        }
    }

    /// List of allowed document types based on UI toggles
    var documentAllowedTypes: [DocumentAllowedType] {
        var result: [DocumentAllowedType] = []
        if drivingLicenseSwitch.isOn {
            result.append(.drivingLicense)
        }
        if passportSwitch.isOn {
            result.append(.passport)
        }
        if idCardSwitch.isOn {
            result.append(.idCard)
        }
        return result
    }

    var verificationSheet: IdentityVerificationSheet?

    required init?(coder aDecoder: NSCoder) {
        phoneElement = PhoneNumberElement()
        phoneView = phoneElement.view
        super.init(coder: aDecoder)

    }

    override func viewDidLoad() {
        super.viewDidLoad()

        embedContentInScrollView()
        nativeOrWebSelector.isEnabled = true

        mockDocumentCameraForSimulator()

        phoneView.isHidden = true
        phoneOtpContainerView.addArrangedSubview(phoneView)

        nativeComponentsOptionsContainerView.addArrangedSubview(networkedIdentityView)

        activityIndicator.hidesWhenStopped = true
        verifyButton.addTarget(self, action: #selector(didTapVerifyButton), for: .touchUpInside)
        // TODO(ccen) enable phoneOtpContainerView when backend adds support to PII
        phoneOtpContainerView.isHidden = true
        add3DFaceCaptureSwitch()
        requireSelfieSwitch.isOn = true
        newOrReuseSelector.isHidden = true
        reuseVerificationIDContainerView.isHidden = true
        reuseVerificationSessionIDInput.isHidden = true
        didChangeVerificationType(self)
    }

    /// The storyboard pins the options stack to the top only, so it overflows small screens. Moving it into a
    /// scroll view keeps every option reachable.
    private func embedContentInScrollView() {
        guard let content = view.subviews.first(where: { $0 is UIStackView }) else { return }
        content.removeFromSuperview()
        scrollView.keyboardDismissMode = .interactive
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        content.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scrollView)
        scrollView.addSubview(content)
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            content.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            content.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -16),
            content.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor, constant: 4),
            content.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor, constant: -4),
            content.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor, constant: -8),
        ])
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(keyboardWillChangeFrame),
            name: UIResponder.keyboardWillChangeFrameNotification,
            object: nil
        )
    }

    /// Keeps the focused field, and the buttons right below it, above the keyboard.
    @objc private func keyboardWillChangeFrame(_ notification: Notification) {
        guard let keyboardFrame = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else {
            return
        }
        let overlap = max(0, scrollView.convert(scrollView.bounds, to: nil).maxY - keyboardFrame.minY)
        scrollView.contentInset.bottom = overlap
        scrollView.verticalScrollIndicatorInsets.bottom = overlap
        guard overlap > 0, let field = scrollView.firstResponderDescendant else { return }
        scrollView.scrollRectToVisible(field.convert(field.bounds, to: scrollView).insetBy(dx: 0, dy: -60), animated: true)
    }

    @objc
    func didTapVerifyButton() {
        requestVerificationSession()
    }

    @IBAction func fallbackToDocumentValueChanged(_ uiSwitch: UISwitch) {
        documentOptionsContainerView.isHidden = !uiSwitch.isOn
    }

    @IBAction func requireOtpSwitchValueChanged(_ uiSwitch: UISwitch) {
        phoneView.isHidden = !uiSwitch.isOn
    }

    private func add3DFaceCaptureSwitch() {
        guard
            faceCaptureEnabledContainerView.superview == nil,
            let playgroundStackView = verificationTypeContainerView.superview as? UIStackView
        else {
            return
        }

        let label = UILabel()
        label.text = "3D face capture enabled"
        label.font = .systemFont(ofSize: 17)
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        faceCaptureEnabledSwitch.isOn = true
        faceCaptureEnabledSwitch.setContentHuggingPriority(.required, for: .horizontal)

        faceCaptureEnabledContainerView.axis = .horizontal
        faceCaptureEnabledContainerView.alignment = .center
        faceCaptureEnabledContainerView.spacing = 8
        faceCaptureEnabledContainerView.translatesAutoresizingMaskIntoConstraints = false
        faceCaptureEnabledContainerView.addArrangedSubview(label)
        faceCaptureEnabledContainerView.addArrangedSubview(faceCaptureEnabledSwitch)

        let insertionIndex = playgroundStackView.arrangedSubviews.firstIndex(of: verificationTypeContainerView)
            .map { $0 + 1 }
            ?? playgroundStackView.arrangedSubviews.count
        playgroundStackView.insertArrangedSubview(faceCaptureEnabledContainerView, at: insertionIndex)
    }

    func requestVerificationSession() {
        // Disable the button while we make the request
        updateButtonState(isLoading: true)
        var endpoint: String
        var requestDict: [String: Any]

        if creationMethod == .reuse {
            endpoint = reuseEndpoint

            requestDict = [
                "verification_session": reuseVerificationSessionIDInput.text ?? ""
            ]
        } else {
            // Make request to our verification endpoint
            endpoint = testModeSwitch.isOn ? testVerifyEndpoint : verifyEndpoint

            // Forwarding VerificationSession options from the client to the server
            // for demo purposes. In production, these are typically set by the
            // server depending on the desired behavior.
            requestDict = [
                "type": verificationType.rawValue
            ]
            if requireMatchingSelfie {
                requestDict["3d_face_capture_enabled"] = is3DFaceCaptureEnabled
            }

            var options: [String: Any] = [:]

            switch verificationType {
            case .document:
                options = [
                    "document": [
                        "allowed_types": documentAllowedTypes.map { $0.rawValue },
                        "require_id_number": requireIDNumberSwitch.isOn,
                        "require_live_capture": requireLiveCaptureSwitch.isOn,
                        "require_matching_selfie": requireMatchingSelfie,
                        "require_address": requireAddressSwitch.isOn,
                    ],
                ]
                if requirePhoneNumberSwitch.isOn {
                    options["phone"] = [
                        "require_verification": true,
                    ]
                    requestDict["provided_details"] = [
                        "phone": phoneElement.phoneNumber?.string(as: .e164),
                    ]
                }
            case .idNumber:
                if requirePhoneNumberSwitch.isOn {
                    options["phone"] = [
                        "require_verification": true,
                    ]
                    requestDict["provided_details"] = [
                        "phone": phoneElement.phoneNumber?.string(as: .e164),
                    ]
                }
            case .address:
                // no-op
                break
            case .phone:
                options["phone_otp"] = [
                    "check": otpCheckType.rawValue,
                ]
                if fallbackToDocumentSwitch.isOn {
                    options["document"] = [
                        "allowed_types": documentAllowedTypes.map { $0.rawValue },
                        "require_id_number": requireIDNumberSwitch.isOn,
                        "require_live_capture": requireLiveCaptureSwitch.isOn,
                        "require_matching_selfie": requireMatchingSelfie,
                        "require_address": requireAddressSwitch.isOn,
                    ]
                    options["phone_records"] = [
                        "fallback": "document",
                    ]
                }
            }
            requestDict["options"] = options
            if let email = networkedIdentityView.providedEmail {
                var providedDetails = requestDict["provided_details"] as? [String: Any] ?? [:]
                providedDetails["email"] = email
                requestDict["provided_details"] = providedDetails
            }
        }

        performRequest(to: endpoint, requestDict: requestDict) { [weak self] responseJson in
            guard let self = self else {
                return
            }

            if self.creationMethod == .new,
                self.invocationType == .native,
                responseJson["ephemeral_key_secret"] == nil
            {
                guard let verificationSessionId = responseJson["id"] else {
                    self.updateButtonState(isLoading: false)
                    assertionFailure("Did not receive a valid id.")
                    return
                }

                self.performRequest(
                    to: self.reuseEndpoint,
                    requestDict: [
                        "verification_session": verificationSessionId,
                    ]
                ) { [weak self] responseJson in
                    self?.updateButtonState(isLoading: false)
                    self?.startVerificationFlow(responseJson: responseJson)
                }
            } else {
                self.updateButtonState(isLoading: false)
                self.startVerificationFlow(responseJson: responseJson)
            }
        }
    }

    func performRequest(
        to endpoint: String,
        requestDict: [String: Any],
        completion: @escaping ([String: String]) -> Void
    ) {
        let requestJson: Data
        do {
            requestJson = try JSONSerialization.data(withJSONObject: requestDict, options: [])
        } catch {
            updateButtonState(isLoading: false)
            print(error)
            return
        }

        let url = URL(string: baseURL + endpoint)!
        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = "POST"
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-type")
        urlRequest.httpBody = requestJson

        let task = URLSession.shared.dataTask(with: urlRequest) { [weak self] data, _, error in
            DispatchQueue.main.async { [weak self] in
                guard let self = self else {
                    return
                }

                guard error == nil else {
                    self.updateButtonState(isLoading: false)
                    print(error as Any)
                    return
                }

                guard
                    let data = data,
                    let responseJson = try? JSONDecoder().decode([String: String].self, from: data)
                else {
                    self.updateButtonState(isLoading: false)
                    if let data = data,
                        let responseString = String(data: data, encoding: .utf8)
                    {
                        print(responseString)
                    }
                    return
                }

                if let errorMessage = responseJson["error"] {
                    self.updateButtonState(isLoading: false)
                    print(errorMessage)
                    return
                }

                completion(responseJson)
            }
        }
        task.resume()
    }

    func startVerificationFlow(responseJson: [String: String]) {
        if invocationType == .link {
            displayAlert("Verification Link", responseJson["url"]!)
        } else {
            let shouldUseNativeComponents = invocationType == .native

            if !shouldUseNativeComponents {
                setupVerificationSheetWebUI(responseJson: responseJson)
            } else {
                setupVerificationSheetNativeUI(responseJson: responseJson)
            }

            let verificationSessionId = responseJson["id"]

            self.verificationSheet?.present(
                from: self,
                completion: { [weak self] result in
                    switch result {
                    case .flowCompleted:
                        self?.displayAlert("Completed!", verificationSessionId)
                    case .flowCanceled:
                        self?.displayAlert("Canceled!", verificationSessionId)
                    case .flowFailed(let error):
                        self?.displayAlert("Failed!", verificationSessionId)
                        print(error)
                    }
                }
            )
        }
    }

    func setupVerificationSheetNativeUI(responseJson: [String: String]) {
        guard let verificationSessionId = responseJson["id"] else {
            assertionFailure("Did not receive a valid id.")
            return
        }
        guard let ephemeralKeySecret = responseJson["ephemeral_key_secret"] else {
            assertionFailure("Did not receive a valid ephemeral key secret.")
            return
        }
        var configuration = IdentityVerificationSheet.Configuration(
            brandLogo: UIImage(named: "BrandLogo")!,
            brandColor: UIColor(named: "BrandColor")
        )
        configuration.networkedIdentity = networkedIdentityView.networkedIdentityOptions
        self.verificationSheet = IdentityVerificationSheet(
            verificationSessionId: verificationSessionId,
            ephemeralKeySecret: ephemeralKeySecret,
            configuration: configuration
        )
    }

    func setupVerificationSheetWebUI(responseJson: [String: String]) {
        guard let clientSecret = responseJson["client_secret"] else {
            assertionFailure("Did not receive a valid client secret.")
            return
        }
        self.verificationSheet = IdentityVerificationSheet(
            verificationSessionClientSecret: clientSecret
        )
    }

    func updateButtonState(isLoading: Bool) {
        // Re-enable button
        verifyButton.isEnabled = !isLoading
        if isLoading {
            activityIndicator.startAnimating()
        } else {
            activityIndicator.stopAnimating()
        }
    }

    func displayAlert(_ message: String, _ debugString: String?) {
        let alertController = UIAlertController(title: "", message: message, preferredStyle: .alert)
        if let debugString = debugString {
            alertController.addTextField { textField in
                textField.text = debugString
                textField.delegate = self

                // Prevent keyboard from displaying
                textField.inputView = UIView()
            }
        }
        let OKAction = UIAlertAction(title: "OK", style: .default) { (_) in
            alertController.dismiss(animated: true) {
                self.dismiss(animated: true, completion: nil)
            }
        }
        alertController.addAction(OKAction)
        present(alertController, animated: true, completion: nil)
    }

    func mockDocumentCameraForSimulator() {
        #if targetEnvironment(simulator)
        if let frontImage = UIImage(named: "front_drivers_license.jpg"),
            let backImage = UIImage(named: "back_drivers_license.jpg")
        {
            IdentityVerificationSheet.simulatorDocumentCameraImages = [frontImage, backImage]
        }
        if let selfieImage = UIImage(named: "selfie.jpg") {
            IdentityVerificationSheet.simulatorSelfieCameraImages = [selfieImage]
        }
        #endif
    }

    @IBAction func didChangeVerificationType(_ sender: Any) {
        switch verificationType {
        case .document:
            documentOptionsContainerView.isHidden = false
            phoneOptionsContainerView.isHidden = true
            phoneOptionsContainerView.arrangedSubviews.first?.isHidden = false
            requirePhoneNumberSwitch.isOn = false
            phoneView.isHidden = true
            otpCheckSelector.selectedSegmentIndex = noOtpCheckSegmentIndex
            fallbackToDocumentSwitch.isOn = false
            otpCheckContainerView.isHidden = true

            phoneElement.clearPhoneNumber()
        case .idNumber:
            documentOptionsContainerView.isHidden = true
            phoneOptionsContainerView.isHidden = true
            phoneOptionsContainerView.arrangedSubviews.first?.isHidden = false
            requirePhoneNumberSwitch.isOn = false
            phoneView.isHidden = true
            otpCheckSelector.selectedSegmentIndex = noOtpCheckSegmentIndex
            fallbackToDocumentSwitch.isOn = false
            otpCheckContainerView.isHidden = true
            phoneElement.clearPhoneNumber()
        case .address:
            documentOptionsContainerView.isHidden = true
            phoneOptionsContainerView.isHidden = true
            phoneOptionsContainerView.arrangedSubviews.first?.isHidden = false
            requirePhoneNumberSwitch.isOn = false
            phoneView.isHidden = true
            otpCheckSelector.selectedSegmentIndex = noOtpCheckSegmentIndex
            fallbackToDocumentSwitch.isOn = false
            otpCheckContainerView.isHidden = true
            phoneElement.clearPhoneNumber()
        case .phone:
            documentOptionsContainerView.isHidden = true
            phoneOptionsContainerView.isHidden = false
            phoneOptionsContainerView.arrangedSubviews.first?.isHidden = false
            requirePhoneNumberSwitch.isOn = false
            phoneView.isHidden = true
            otpCheckSelector.selectedSegmentIndex = noOtpCheckSegmentIndex
            fallbackToDocumentSwitch.isOn = false
            otpCheckContainerView.isHidden = false
            phoneElement.clearPhoneNumber()
        }
    }

    @IBAction func didChangeNativeOrWeb(_ sender: Any) {
        switch invocationType {
        case .native:
            nativeComponentsOptionsContainerView.isHidden = false
        case .web:
            nativeComponentsOptionsContainerView.isHidden = true
        case .link:
            nativeComponentsOptionsContainerView.isHidden = true
        }
    }

    // MARK: - New or Reuse Handlers
    @IBAction func didChangeNewOrReuse(_ sender: Any) {
        switch creationMethod {
        case .new:
            testModeContainerView.isHidden = false
            verificationTypeContainerView.isHidden = false
            reuseVerificationIDContainerView.isHidden = true
            didChangeVerificationType(sender)
        case .reuse:
            testModeContainerView.isHidden = true
            verificationTypeContainerView.isHidden = true
            documentOptionsContainerView.isHidden = true
            phoneOptionsContainerView.isHidden = true
            phoneOptionsContainerView.arrangedSubviews.first?.isHidden = false
            requirePhoneNumberSwitch.isOn = false
            phoneView.isHidden = true
            otpCheckSelector.selectedSegmentIndex = noOtpCheckSegmentIndex
            fallbackToDocumentSwitch.isOn = false
            otpCheckContainerView.isHidden = true
            phoneElement.clearPhoneNumber()
            reuseVerificationIDContainerView.isHidden = false
        }
    }

    // MARK: – Customize Branding

    var originalTintColor: UIColor?
    let originalLabelFont = UILabel.appearance().font
    let originalLabelColor = UILabel.appearance().textColor
    let originalNavBarAppearance = UINavigationBar.appearance().standardAppearance

    @IBAction func didToggleCustomColorsFonts(_ uiSwitch: UISwitch) {
        if uiSwitch.isOn {
            enableCustomColorsFonts()
        } else {
            disableCustomColorsFonts()
        }
        applyUIAppearance()
    }

    func enableCustomColorsFonts() {
        originalTintColor = view.window?.tintColor

        let standardNavBarAppearance = UINavigationBarAppearance()
        UINavigationBar.appearance().standardAppearance = standardNavBarAppearance

        // Brand color can either be set using the window's tintColor
        // or by configuring AccentColor in the app's Assets file
        view.window?.tintColor = UIColor(named: "BrandColor")

        if let customFont = UIFont(name: "Futura", size: 17) {
            // Default font can be set on the UILabel's appearance
            UILabel.appearance().font = customFont

            // Navigation bar font can be set using `UINavigationBarAppearance`
            let barButtonAppearance = UIBarButtonItemAppearance(style: .plain)
            barButtonAppearance.normal.titleTextAttributes[.font] = customFont

            standardNavBarAppearance.buttonAppearance = barButtonAppearance
            standardNavBarAppearance.titleTextAttributes[.font] = customFont
        }

        // Default text color can be set on UILabel's appearance
        UILabel.appearance().textColor = UIColor { traitCollection in
            switch traitCollection.userInterfaceStyle {
            case .dark:
                return UIColor(red: 0.80, green: 0.80, blue: 0.85, alpha: 1)

            default:
                return UIColor(red: 0.24, green: 0.26, blue: 0.34, alpha: 1)
            }
        }

        // Customize back button arrow
        standardNavBarAppearance.setBackIndicatorImage(
            UIImage(named: "BackArrow"),
            transitionMaskImage: UIImage(named: "BackArrow")
        )
    }

    func disableCustomColorsFonts() {
        view.window?.tintColor = originalTintColor
        UILabel.appearance().font = originalLabelFont
        UILabel.appearance().textColor = originalLabelColor
        UINavigationBar.appearance().standardAppearance = originalNavBarAppearance
        UINavigationBar.appearance().backIndicatorImage = nil
    }

    func applyUIAppearance() {
        // Changes to UIAppearance are only applied when the view is added to the window hierarchy
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
            .forEach { window in
                window.subviews.forEach { view in
                    view.removeFromSuperview()
                    window.addSubview(view)
                }
            }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        // Reset custom colors if the view gets popped
        guard presentedViewController == nil else {
            return
        }
        disableCustomColorsFonts()
    }
}

// MARK: - Alert TextField Delegate

extension PlaygroundViewController: UITextFieldDelegate {
    func textField(_ textField: UITextField, shouldChangeCharactersIn range: NSRange, replacementString string: String)
        -> Bool
    {
        return false
    }

    func textFieldDidChangeSelection(_ textField: UITextField) {
        textField.selectAll(nil)
    }
}

private extension UIView {
    var firstResponderDescendant: UIView? {
        if isFirstResponder { return self }
        for subview in subviews {
            if let responder = subview.firstResponderDescendant { return responder }
        }
        return nil
    }
}
