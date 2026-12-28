import CoreHaptics
@_spi(InternalOnlyAPI) import StripeCore
import UIKit

// This class is all programmatic UI with a small bit of logic to handle
// the events that ScanBaseViewController expects subclasses to implement.
// Our goal is to have a fully featured Card Scan implementation with a
// minimal UI that people can customize fully. You can use this directly or
// you can subclass and customize it. If you'd like to use an off-the-shelf
// design as well, we suggest using the `ScanViewController`, which uses
// mature and well tested UI design patterns.
//
// The default UI looks something like this, with most of the constraints
// shown:
//
// ------------------------------------
// |   |                          |   |
// |-Cancel                     Torch-|
// |                                  |
// |                                  |
// |                                  |
// |                                  |
// |                                  |
// |------------Scan Card-------------|
// |                |                 |
// |  ------------------------------  |
// | |                              | |
// | |                              | |
// | |                              | |
// | |--4242    4242   4242   4242--| |
// | ||           05/23             | |
// | ||-Sam King                    | |
// | |     |                        | |
// |  ------------------------------  |
// | |              |               | |
// | |              |               | |
// | |   Enable camera permissions  | |
// | |              |               | |
// | |              |               | |
// | |---To scan your card you...---| |
// |                                  |
// |                                  |
// |                                  |
// ------------------------------------
//
// For the UI we separate out the key components into three parts:
// - Five `*String` variables that we use to set the copy
// - For each component or group of components we have:
//   - `setup*Ui` functions for setting the visual look and feel
//   - `setup*Constraints for setting up autolayout
// - We have top level `setupUiComponents` and `setupConstraints` functions that do
//   a small bit of setup and call the appropriate setup functions for each
//   components
//
// And to customize the UI you can either override any of these functions or you
// can access components directly to adjust. Also, you're welcome to copy and paste
// this code and customize it to fit your needs -- we're fine with whatever makes
// the most sense for your app.

protocol SimpleScanDelegate: AnyObject {
    func userDidCancelSimple(_ scanViewController: SimpleScanViewController)
    func userDidScanCardSimple(
        _ scanViewController: SimpleScanViewController,
        creditCard: CreditCard
    )
}

class SimpleScanViewController: ScanBaseViewController {

    // used by ScanBase
    var previewView: PreviewView = PreviewView()
    var blurView: BlurView = BlurView()
    var roiView: UIView = UIView()
    var cornerView: CornerView?

    // our UI components
    var descriptionText = UILabel()
    var privacyLinkText = UITextView()
    var privacyLinkTextHeightConstraint: NSLayoutConstraint?

    var closeButton: UIButton = {
        var button = UIButton(type: .system)
        button.setTitleColor(.white, for: .normal)
        button.tintColor = .white
        button.setTitle(SimpleScanViewController.closeButtonString, for: .normal)
        return button
    }()

    var torchButton: UIButton = {
        var button = UIButton(type: .system)
        button.setTitleColor(.white, for: .normal)
        button.tintColor = .white
        button.setTitle(SimpleScanViewController.torchButtonString, for: .normal)
        return button
    }()

    private var debugView: UIImageView?
    var enableCameraPermissionsButton = UIButton(type: .system)
    var enableCameraPermissionsText = UILabel()

    // Dynamic card details
    var numberText = UILabel()
    var expiryText = UILabel()
    var nameText = UILabel()
    var expiryLayoutView = UIView()

    // String
    static var descriptionString = String.Localized.scan_card_title_capitalization
    static var enableCameraPermissionString = String.Localized.enable_camera_access
    static var enableCameraPermissionsDescriptionString = String.Localized.update_phone_settings
    static var closeButtonString = String.Localized.close
    static var torchButtonString = String.Localized.torch
    static var privacyLinkString = String.Localized.scanCardExpectedPrivacyLinkText()

    /// Uses the updated scanner design. Set before the view loads.
    var useUpdatedDesign: Bool = false

    // Updated design UI components
    private let cornerBracketsView = CardScanCornerBracketsView()
    private var hasDetectedCardNumber = false
    private let cardDetectedHaptics = CardDetectedHaptics()
    private let bottomGradientView = CardScanGradientView()
    private let instructionsTitleText = UILabel()
    private let instructionsBodyText = UILabel()
    private lazy var instructionsStackView: UIStackView = {
        let stackView = UIStackView(arrangedSubviews: [instructionsTitleText, instructionsBodyText])
        stackView.axis = .vertical
        stackView.spacing = 8
        return stackView
    }()

    weak var delegate: SimpleScanDelegate?
    var scanPerformancePriority: ScanPerformance = .fast
    var maxErrorCorrectionDuration: Double = 4.0

    // MARK: Inits
    override init() {
        super.init()
        if UIDevice.current.userInterfaceIdiom == .pad {
            // For the iPad you can use the full screen style but you have to select "requires full screen" in
            // the Info.plist to lock it in portrait mode. For iPads, we recommend using a formSheet, which
            // handles all orientations correctly.
            self.modalPresentationStyle = .formSheet
        } else {
            self.modalPresentationStyle = .fullScreen
        }
    }

    required init?(
        coder: NSCoder
    ) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        setupUiComponents()
        setupConstraints()

        setupOnViewDidLoad(
            regionOfInterestLabel: roiView,
            blurView: blurView,
            previewView: previewView,
            cornerView: cornerView,
            debugImageView: debugView,
            torchLevel: 1.0
        )
        if useUpdatedDesign {
            // The corner brackets replace the solid border around the region of interest.
            roiView.layer.borderWidth = 0
        }

        setUpMainLoop(errorCorrectionDuration: maxErrorCorrectionDuration)

        startCameraPreview()
    }

    //  Removing targets manually since we are allowing custom buttons which retains button reference ->
    //  ARC doesn't automatically decrement its reference count ->
    //  Targets gets added on every setUpUi call.
    //
    //  Figure out a better way of allow custom buttons programmatically instead of whole UI buttons.
    override func viewDidDisappear(_ animated: Bool) {
        closeButton.removeTarget(self, action: #selector(cancelButtonPress), for: .touchUpInside)
        torchButton.removeTarget(self, action: #selector(torchButtonPress), for: .touchUpInside)
    }

    func setUpMainLoop(errorCorrectionDuration: Double) {
        if scanPerformancePriority == .accurate {
            let mainLoop = self.mainLoop as? OcrMainLoop
            mainLoop?.errorCorrection = ErrorCorrection(
                stateMachine: OcrAccurateMainLoopStateMachine(
                    maxErrorCorrection: maxErrorCorrectionDuration
                )
            )
        }
    }

    // MARK: - Visual and UI event setup for UI components
    func setupUiComponents() {
        if useUpdatedDesign {
            setupIconButtons()
        }

        view.backgroundColor = useUpdatedDesign ? .black : .white
        regionOfInterestCornerRadius = 15.0

        let children: [UIView] = [
            previewView, blurView, roiView, descriptionText, closeButton, torchButton, numberText,
            expiryText, nameText, expiryLayoutView, enableCameraPermissionsButton,
            enableCameraPermissionsText, privacyLinkText,
        ]
        for child in children {
            self.view.addSubview(child)
        }
        if useUpdatedDesign {
            // Keep the gradient above the camera feed but below everything else.
            view.insertSubview(bottomGradientView, aboveSubview: blurView)
            view.insertSubview(cornerBracketsView, aboveSubview: roiView)
            view.addSubview(instructionsStackView)
        }

        setupPreviewViewUi()
        setupBlurViewUi()
        setupRoiViewUi()
        setupCloseButtonUi()
        setupTorchButtonUi()
        setupDescriptionTextUi()
        setupCardDetailsUi()
        setupDenyUi()
        setupPrivacyLinkTextUi()
        if useUpdatedDesign {
            setupInstructionsTextUi()
        }

        if showDebugImageView {
            setupDebugViewUi()
        }
    }

    func setupPreviewViewUi() {
        if useUpdatedDesign {
            // Stay dark until the camera starts, then fade the feed in.
            previewView.alpha = 0
        }
    }

    override func onFirstCameraFrame() {
        super.onFirstCameraFrame()
        guard useUpdatedDesign else {
            return
        }
        // Get the haptics ready so they play without delay when the card number is recognized.
        cardDetectedHaptics.prepare()
        guard !hasDetectedCardNumber else {
            return
        }
        UIView.animate(withDuration: 0.6, delay: 0, options: [.curveEaseOut]) {
            self.previewView.alpha = 1
        }
    }

    func setupBlurViewUi() {
        guard !useUpdatedDesign else {
            // Show the camera feed around the card frame without darkening it.
            blurView.backgroundColor = .clear
            return
        }
        blurView.backgroundColor = #colorLiteral(
            red: 0.2411109507,
            green: 0.271378696,
            blue: 0.3280351758,
            alpha: 0.7020547945
        )
    }

    func setupRoiViewUi() {
        roiView.layer.borderColor = UIColor.white.cgColor
    }

    func setupCloseButtonUi() {
        closeButton.addTarget(self, action: #selector(cancelButtonPress), for: .touchUpInside)
    }

    func setupTorchButtonUi() {
        torchButton.addTarget(self, action: #selector(torchButtonPress), for: .touchUpInside)
    }

    private func setupIconButtons() {
        closeButton = makeIconButton(
            fallback: UIButton(type: .close),
            systemImageName: "xmark",
            accessibilityLabel: SimpleScanViewController.closeButtonString
        )
        torchButton = makeIconButton(
            fallback: UIButton(type: .system),
            systemImageName: nil,
            accessibilityLabel: SimpleScanViewController.torchButtonString
        )
        updateTorchButtonIcon()
    }

    private func makeIconButton(
        fallback: UIButton,
        systemImageName: String?,
        accessibilityLabel: String
    ) -> UIButton {
        var button = fallback
        // These checks are needed because `.glass()` is only available on iOS (not visionOS)
        // when compiling with Xcode 26 or later.
        #if compiler(>=6.2)
            #if !os(visionOS)
                if #available(iOS 26.0, *) {
                    var configuration = UIButton.Configuration.glass()
                    configuration.image = systemImageName.flatMap { UIImage(systemName: $0) }
                    button = UIButton(configuration: configuration)
                    let size: CGFloat = 44
                    NSLayoutConstraint.activate([
                        button.widthAnchor.constraint(equalToConstant: size),
                        button.heightAnchor.constraint(equalToConstant: size),
                    ])
                }
            #endif
        #endif
        // The scanner always shows a dark camera feed, so use the variants that stand out on it.
        button.overrideUserInterfaceStyle = .dark
        button.tintColor = .white
        button.accessibilityLabel = accessibilityLabel
        return button
    }

    /// Shows the action the torch button performs: turning the torch on when it's off, and off when it's on.
    private func updateTorchButtonIcon() {
        guard useUpdatedDesign else {
            return
        }
        let image = UIImage(systemName: isTorchOn() ? "bolt.slash.fill" : "bolt.fill")
        if #available(iOS 15.0, *), torchButton.configuration != nil {
            torchButton.configuration?.image = image
        } else {
            torchButton.setImage(image, for: .normal)
        }
    }

    override func toggleTorch() {
        super.toggleTorch()
        updateTorchButtonIcon()
    }

    func setupDescriptionTextUi() {
        descriptionText.text = SimpleScanViewController.descriptionString
        descriptionText.textColor = .white
        descriptionText.textAlignment = .center
        descriptionText.font = descriptionText.font.withSize(30)
        descriptionText.isHidden = useUpdatedDesign
    }

    func setupCardDetailsUi() {
        numberText.isHidden = true
        numberText.textColor = .white
        numberText.textAlignment = useUpdatedDesign ? .left : .center
        numberText.font = numberText.font.withSize(48)
        numberText.adjustsFontSizeToFitWidth = true
        numberText.minimumScaleFactor = 0.2

        expiryText.isHidden = true
        expiryText.textColor = .white
        expiryText.textAlignment = useUpdatedDesign ? .left : .center
        expiryText.font = expiryText.font.withSize(20)

        nameText.isHidden = true
        nameText.textColor = .white
        nameText.font = expiryText.font.withSize(20)
    }

    func setupDenyUi() {
        let text = SimpleScanViewController.enableCameraPermissionString
        let attributedString = NSMutableAttributedString(string: text)
        attributedString.addAttribute(
            NSAttributedString.Key.underlineColor,
            value: UIColor.white,
            range: NSRange(location: 0, length: text.count)
        )
        attributedString.addAttribute(
            NSAttributedString.Key.foregroundColor,
            value: UIColor.white,
            range: NSRange(location: 0, length: text.count)
        )
        attributedString.addAttribute(
            NSAttributedString.Key.underlineStyle,
            value: NSUnderlineStyle.single.rawValue,
            range: NSRange(location: 0, length: text.count)
        )
        let font =
            enableCameraPermissionsButton.titleLabel?.font.withSize(20)
            ?? UIFont.systemFont(ofSize: 20.0)
        attributedString.addAttribute(
            NSAttributedString.Key.font,
            value: font,
            range: NSRange(location: 0, length: text.count)
        )
        enableCameraPermissionsButton.setAttributedTitle(attributedString, for: .normal)
        enableCameraPermissionsButton.isHidden = true

        enableCameraPermissionsButton.addTarget(
            self,
            action: #selector(enableCameraPermissionsPress),
            for: .touchUpInside
        )

        enableCameraPermissionsText.text =
            SimpleScanViewController.enableCameraPermissionsDescriptionString
        enableCameraPermissionsText.textColor = .white
        enableCameraPermissionsText.textAlignment = .center
        enableCameraPermissionsText.font = enableCameraPermissionsText.font.withSize(17)
        enableCameraPermissionsText.numberOfLines = 3
        enableCameraPermissionsText.isHidden = true
    }

    func setupPrivacyLinkTextUi() {
        if let attributedString = SimpleScanViewController.privacyLinkString {
            privacyLinkText.attributedText = attributedString
        }

        privacyLinkText.textColor = .white
        privacyLinkText.textAlignment = .center
        privacyLinkText.font = descriptionText.font.withSize(14)
        privacyLinkText.isEditable = false
        privacyLinkText.dataDetectorTypes = .link
        privacyLinkText.isScrollEnabled = false
        privacyLinkText.backgroundColor = .clear
        privacyLinkText.linkTextAttributes = [
            .foregroundColor: UIColor.white
        ]
        privacyLinkText.accessibilityIdentifier = "Privacy Link Text"
        privacyLinkText.clipsToBounds = true
        privacyLinkText.isHidden = useUpdatedDesign
    }

    private func setupInstructionsTextUi() {
        instructionsTitleText.text = String.Localized.move_card_into_view
        instructionsTitleText.textColor = .white
        instructionsTitleText.textAlignment = .center
        instructionsTitleText.numberOfLines = 0
        instructionsTitleText.font = UIFontMetrics(forTextStyle: .title2).scaledFont(
            for: .systemFont(ofSize: 22, weight: .semibold)
        )
        instructionsTitleText.adjustsFontForContentSizeCategory = true

        instructionsBodyText.text = String.Localized.scan_card_instructions
        instructionsBodyText.textColor = UIColor.white.withAlphaComponent(0.7)
        instructionsBodyText.textAlignment = .center
        instructionsBodyText.numberOfLines = 0
        instructionsBodyText.font = UIFontMetrics(forTextStyle: .body).scaledFont(
            for: .systemFont(ofSize: 16)
        )
        instructionsBodyText.adjustsFontForContentSizeCategory = true
    }

    func setupDebugViewUi() {
        debugView = UIImageView()
        guard let debugView = debugView else { return }
        self.view.addSubview(debugView)
    }

    // MARK: - Autolayout constraints
    func setupConstraints() {
        let children: [UIView] = [
            previewView, blurView, roiView, descriptionText, closeButton, torchButton, numberText,
            expiryText, nameText, expiryLayoutView, enableCameraPermissionsButton,
            enableCameraPermissionsText, privacyLinkText,
        ]
        for child in children {
            child.translatesAutoresizingMaskIntoConstraints = false
        }

        setupPreviewViewConstraints()
        setupBlurViewConstraints()
        setupRoiViewConstraints()
        setupCloseButtonConstraints()
        setupTorchButtonConstraints()
        setupDescriptionTextConstraints()
        setupCardDetailsConstraints()
        setupDenyConstraints()
        setupPrivacyLinkTextConstraints()
        if useUpdatedDesign {
            setupLinkStyleConstraints()
        }

        if showDebugImageView {
            setupDebugViewConstraints()
        }
    }

    private func setupLinkStyleConstraints() {
        for child in [cornerBracketsView, bottomGradientView, instructionsStackView] {
            child.translatesAutoresizingMaskIntoConstraints = false
        }

        let bracketsOutset: CGFloat = 12
        let instructionsLayoutGuide = UILayoutGuide()
        view.addLayoutGuide(instructionsLayoutGuide)
        let instructionsCenterYConstraint = instructionsStackView.centerYAnchor.constraint(
            equalTo: instructionsLayoutGuide.centerYAnchor
        )
        instructionsCenterYConstraint.priority = .defaultHigh

        NSLayoutConstraint.activate([
            // Frame the card with brackets just outside the region of interest.
            cornerBracketsView.leadingAnchor.constraint(
                equalTo: roiView.leadingAnchor,
                constant: -bracketsOutset
            ),
            cornerBracketsView.trailingAnchor.constraint(
                equalTo: roiView.trailingAnchor,
                constant: bracketsOutset
            ),
            cornerBracketsView.topAnchor.constraint(
                equalTo: roiView.topAnchor,
                constant: -bracketsOutset
            ),
            cornerBracketsView.bottomAnchor.constraint(
                equalTo: roiView.bottomAnchor,
                constant: bracketsOutset
            ),

            // Fade the camera feed to black below the card frame.
            bottomGradientView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            bottomGradientView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bottomGradientView.topAnchor.constraint(equalTo: roiView.centerYAnchor),
            bottomGradientView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            // Center the instructions in the space below the card frame.
            instructionsLayoutGuide.topAnchor.constraint(equalTo: cornerBracketsView.bottomAnchor),
            instructionsLayoutGuide.bottomAnchor.constraint(
                equalTo: view.safeAreaLayoutGuide.bottomAnchor
            ),
            instructionsStackView.leadingAnchor.constraint(
                equalTo: view.leadingAnchor,
                constant: 32
            ),
            instructionsStackView.trailingAnchor.constraint(
                equalTo: view.trailingAnchor,
                constant: -32
            ),
            instructionsStackView.topAnchor.constraint(
                greaterThanOrEqualTo: instructionsLayoutGuide.topAnchor,
                constant: 16
            ),
            instructionsStackView.bottomAnchor.constraint(
                lessThanOrEqualTo: instructionsLayoutGuide.bottomAnchor,
                constant: -16
            ),
            instructionsCenterYConstraint,
        ])
    }

    func setupPreviewViewConstraints() {
        // make it full screen
        previewView.setAnchorsEqual(to: self.view)
    }

    func setupBlurViewConstraints() {
        blurView.setAnchorsEqual(to: self.previewView)
    }

    func setupRoiViewConstraints() {
        // In the updated design, leave room for the brackets drawn around the region of interest.
        let horizontalInset: CGFloat = useUpdatedDesign ? 32 : 16
        roiView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: horizontalInset)
            .isActive = true
        roiView.trailingAnchor.constraint(
            equalTo: view.trailingAnchor,
            constant: -horizontalInset
        ).isActive = true
        roiView.heightAnchor.constraint(equalTo: roiView.widthAnchor, multiplier: 1.0 / 1.586)
            .isActive = true
        if useUpdatedDesign {
            // Place the card near the top, below the buttons, to leave room for the instructions.
            roiView.topAnchor.constraint(equalTo: closeButton.bottomAnchor, constant: 32).isActive =
                true
        } else {
            roiView.centerYAnchor.constraint(equalTo: view.centerYAnchor).isActive = true
        }
    }

    func setupCloseButtonConstraints() {
        let margins = view.layoutMarginsGuide
        closeButton.topAnchor.constraint(equalTo: margins.topAnchor, constant: 16.0).isActive = true
        closeButton.leadingAnchor.constraint(equalTo: margins.leadingAnchor).isActive = true
    }

    func setupTorchButtonConstraints() {
        let margins = view.layoutMarginsGuide
        torchButton.topAnchor.constraint(equalTo: margins.topAnchor, constant: 16.0).isActive = true
        torchButton.trailingAnchor.constraint(equalTo: margins.trailingAnchor).isActive = true
    }

    func setupDescriptionTextConstraints() {
        descriptionText.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 32).isActive =
            true
        descriptionText.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -32)
            .isActive = true
        descriptionText.bottomAnchor.constraint(equalTo: roiView.topAnchor, constant: -16).isActive =
            true
    }

    func setupCardDetailsConstraints() {
        numberText.leadingAnchor.constraint(equalTo: roiView.leadingAnchor, constant: 32).isActive =
            true
        numberText.trailingAnchor.constraint(equalTo: roiView.trailingAnchor, constant: -32)
            .isActive = true
        numberText.centerYAnchor.constraint(equalTo: roiView.centerYAnchor).isActive = true

        nameText.leadingAnchor.constraint(equalTo: numberText.leadingAnchor).isActive = true
        nameText.bottomAnchor.constraint(equalTo: roiView.bottomAnchor, constant: -16).isActive =
            true

        expiryLayoutView.topAnchor.constraint(equalTo: numberText.bottomAnchor).isActive = true
        expiryLayoutView.bottomAnchor.constraint(equalTo: nameText.topAnchor).isActive = true
        expiryLayoutView.leadingAnchor.constraint(equalTo: numberText.leadingAnchor).isActive = true
        expiryLayoutView.trailingAnchor.constraint(equalTo: numberText.trailingAnchor).isActive =
            true

        expiryText.leadingAnchor.constraint(equalTo: expiryLayoutView.leadingAnchor).isActive = true
        expiryText.trailingAnchor.constraint(equalTo: expiryLayoutView.trailingAnchor).isActive =
            true
        expiryText.centerYAnchor.constraint(equalTo: expiryLayoutView.centerYAnchor).isActive = true
    }

    func setupDenyConstraints() {
        NSLayoutConstraint.activate([
            enableCameraPermissionsButton.topAnchor.constraint(
                equalTo: privacyLinkText.bottomAnchor,
                constant: 32
            ),
            enableCameraPermissionsButton.centerXAnchor.constraint(equalTo: roiView.centerXAnchor),

            enableCameraPermissionsText.topAnchor.constraint(
                equalTo: enableCameraPermissionsButton.bottomAnchor,
                constant: 32
            ),
            enableCameraPermissionsText.leadingAnchor.constraint(equalTo: roiView.leadingAnchor),
            enableCameraPermissionsText.trailingAnchor.constraint(equalTo: roiView.trailingAnchor),
        ])
    }

    func setupPrivacyLinkTextConstraints() {
        NSLayoutConstraint.activate([
            privacyLinkText.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 32),
            privacyLinkText.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -32),
            privacyLinkText.topAnchor.constraint(equalTo: roiView.bottomAnchor, constant: 16),
        ])

        privacyLinkTextHeightConstraint = privacyLinkText.heightAnchor.constraint(
            equalToConstant: 0
        )
        if useUpdatedDesign {
            privacyLinkTextHeightConstraint?.isActive = true
        }
    }

    func setupDebugViewConstraints() {
        guard let debugView = debugView else { return }
        debugView.translatesAutoresizingMaskIntoConstraints = false

        debugView.leadingAnchor.constraint(equalTo: view.leadingAnchor).isActive = true
        debugView.bottomAnchor.constraint(equalTo: view.bottomAnchor).isActive = true
        debugView.widthAnchor.constraint(equalToConstant: 240).isActive = true
        debugView.heightAnchor.constraint(equalTo: debugView.widthAnchor, multiplier: 1.0).isActive =
            true
    }

    // MARK: - Override some ScanBase functions
    override func onScannedCard(
        number: String,
        expiryYear: String?,
        expiryMonth: String?,
        scannedImage: UIImage?
    ) {
        let card = CreditCard(number: number)
        card.expiryMonth = expiryMonth
        card.expiryYear = expiryYear
        // Name detection has too many false positives, so the updated design doesn't use it.
        card.name = useUpdatedDesign ? nil : predictedName
        card.image = scannedImage

        delegate?.userDidScanCardSimple(self, creditCard: card)
    }

    func showScannedCardDetails(prediction: CreditCardOcrPrediction) {
        guard let number = prediction.number else {
            return
        }

        if useUpdatedDesign && !hasDetectedCardNumber {
            hasDetectedCardNumber = true
            cardDetectedHaptics.play()
            cornerBracketsView.showCardDetected()
            // Hide the camera feed so the detected card details stand out. Scanning continues while
            // the feed is hidden.
            UIView.animate(withDuration: 0.4, delay: 0, options: [.beginFromCurrentState]) {
                self.previewView.alpha = 0
            }
        }

        numberText.text = CreditCardUtils.format(number: number)
        if numberText.isHidden {
            if useUpdatedDesign {
                animateIn(
                    numberText,
                    fromDetectedBoxes: prediction.numberBoxes,
                    in: prediction
                )
            } else {
                numberText.fadeIn()
            }
        }

        if let expiry = prediction.expiryForDisplay {
            expiryText.text = expiry
            if expiryText.isHidden {
                if useUpdatedDesign {
                    animateIn(
                        expiryText,
                        fromDetectedBoxes: prediction.expiryBoxes,
                        in: prediction
                    )
                } else {
                    expiryText.fadeIn()
                }
            }
        }

        if !useUpdatedDesign, let name = prediction.name {
            nameText.text = name
            if nameText.isHidden {
                nameText.fadeIn()
            }
        }
    }

    /// Moves `label` from where its text was detected on the card to its final position, matching the
    /// detected size and tilt. Falls back to fading in when the detected location is unknown.
    private func animateIn(
        _ label: UILabel,
        fromDetectedBoxes boxes: [CGRect]?,
        in prediction: CreditCardOcrPrediction
    ) {
        let imageSize = CGSize(width: prediction.image.width, height: prediction.image.height)
        guard let boxes, !boxes.isEmpty, imageSize.width > 0, imageSize.height > 0 else {
            label.fadeIn()
            return
        }

        // The boxes are in the coordinates of the cropped image, which covers the region of interest.
        let roiFrame = roiView.frame
        let scale = roiFrame.width / imageSize.width
        func convertToView(_ rect: CGRect) -> CGRect {
            return CGRect(
                x: roiFrame.midX + (rect.minX - imageSize.width / 2) * scale,
                y: roiFrame.midY + (rect.minY - imageSize.height / 2) * scale,
                width: rect.width * scale,
                height: rect.height * scale
            )
        }
        let detectedBoxes = boxes.map(convertToView)
        let detectedFrame = detectedBoxes.dropFirst().reduce(detectedBoxes[0]) { $0.union($1) }

        view.layoutIfNeeded()
        let finalFrame = label.convert(label.bounds, to: view)
        // The label may be wider than its text, so compare against the width of the text itself.
        let finalTextWidth = min(label.intrinsicContentSize.width, finalFrame.width)
        guard finalTextWidth > 0, detectedFrame.width > 0 else {
            label.fadeIn()
            return
        }

        // Where the text sits inside the label, depending on its alignment.
        let finalTextMidX: CGFloat
        switch label.textAlignment {
        case .left:
            finalTextMidX = finalFrame.minX + finalTextWidth / 2
        case .right:
            finalTextMidX = finalFrame.maxX - finalTextWidth / 2
        default:
            finalTextMidX = finalFrame.midX
        }

        // Transforms apply around the label's center, so account for the text being off-center
        // when moving the text's center onto the detected text's center.
        let startScale = detectedFrame.width / finalTextWidth
        let rotationAndScale = CGAffineTransform(
            rotationAngle: SimpleScanViewController.tiltAngle(of: detectedBoxes)
        )
        .scaledBy(x: startScale, y: startScale)
        let textOffset = CGPoint(x: finalTextMidX - finalFrame.midX, y: 0)
            .applying(rotationAndScale)
        let startTransform = rotationAndScale.concatenating(
            CGAffineTransform(
                translationX: detectedFrame.midX - finalFrame.midX - textOffset.x,
                y: detectedFrame.midY - finalFrame.midY - textOffset.y
            )
        )

        label.transform = startTransform
        label.alpha = 0
        label.isHidden = false
        UIView.animate(withDuration: 0.15) {
            label.alpha = 1
        }
        UIView.animate(
            withDuration: 0.7,
            delay: 0,
            usingSpringWithDamping: 0.8,
            initialSpringVelocity: 0,
            options: [.curveEaseOut]
        ) {
            label.transform = .identity
        }
    }

    /// Estimates how much a line of text is tilted from the centers of its boxes, e.g. the digit groups
    /// of a card number. Returns 0 when there aren't enough boxes to tell.
    static func tiltAngle(of boxes: [CGRect]) -> CGFloat {
        guard boxes.count >= 2 else {
            return 0
        }
        let centers = boxes.map { CGPoint(x: $0.midX, y: $0.midY) }
        let meanX = centers.map(\.x).reduce(0, +) / CGFloat(centers.count)
        let meanY = centers.map(\.y).reduce(0, +) / CGFloat(centers.count)
        let covariance = centers.map { ($0.x - meanX) * ($0.y - meanY) }.reduce(0, +)
        let varianceX = centers.map { ($0.x - meanX) * ($0.x - meanX) }.reduce(0, +)
        guard varianceX > 0 else {
            return 0
        }
        // Ignore implausible angles, e.g. from a misdetected box.
        let maxAngle = CGFloat.pi / 6
        return max(-maxAngle, min(maxAngle, atan(covariance / varianceX)))
    }

    override func prediction(
        prediction: CreditCardOcrPrediction,
        imageData: ScannedCardImageData,
        state: MainLoopState
    ) {
        super.prediction(prediction: prediction, imageData: imageData, state: state)

        showScannedCardDetails(prediction: prediction)
    }

    override func onCameraPermissionDenied(showedPrompt: Bool) {
        descriptionText.isHidden = true
        torchButton.isHidden = true
        // Make room for the camera permission instructions.
        instructionsStackView.isHidden = true

        enableCameraPermissionsButton.isHidden = false
        enableCameraPermissionsText.isHidden = false
        privacyLinkTextHeightConstraint?.isActive = true
    }

    // MARK: - UI event handlers
    @objc func cancelButtonPress() {
        delegate?.userDidCancelSimple(self)
        self.cancelScan()
    }

    @objc func torchButtonPress() {
        toggleTorch()
    }

    /// Warning: if the user navigates to settings and updates the setting, it'll suspend your app.
    @objc func enableCameraPermissionsPress() {
        guard let settingsUrl = URL(string: UIApplication.openSettingsURLString),
            UIApplication.shared.canOpenURL(settingsUrl)
        else {
            return
        }

        UIApplication.shared.open(settingsUrl)
    }
}

extension UIView {
    func setAnchorsEqual(to otherView: UIView) {
        self.topAnchor.constraint(equalTo: otherView.topAnchor).isActive = true
        self.leadingAnchor.constraint(equalTo: otherView.leadingAnchor).isActive = true
        self.trailingAnchor.constraint(equalTo: otherView.trailingAnchor).isActive = true
        self.bottomAnchor.constraint(equalTo: otherView.bottomAnchor).isActive = true
    }
}

/// Draws rounded brackets at the four corners of its bounds to frame the card.
class CardScanCornerBracketsView: UIView {
    private let shapeLayer = CAShapeLayer()
    private var isShowingCardDetected = false

    var cornerRadius: CGFloat = 24 {
        didSet { setNeedsLayout() }
    }
    var armLength: CGFloat = 40 {
        didSet { setNeedsLayout() }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        shapeLayer.fillColor = UIColor.clear.cgColor
        shapeLayer.strokeColor = UIColor.white.withAlphaComponent(0.5).cgColor
        shapeLayer.lineWidth = 6
        shapeLayer.lineCap = .round
        layer.addSublayer(shapeLayer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Fades out the brackets while pulling them in toward the card.
    func showCardDetected() {
        guard !isShowingCardDetected else {
            return
        }
        isShowingCardDetected = true

        let duration = 0.4
        let opacityAnimation = CABasicAnimation(keyPath: "opacity")
        opacityAnimation.fromValue = shapeLayer.opacity
        opacityAnimation.toValue = 0
        opacityAnimation.duration = duration
        opacityAnimation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        shapeLayer.opacity = 0
        shapeLayer.add(opacityAnimation, forKey: "opacity")

        guard bounds.width > 0, bounds.height > 0 else {
            return
        }
        let inset: CGFloat = 6
        UIView.animate(withDuration: duration, delay: 0, options: [.curveEaseOut]) {
            self.transform = CGAffineTransform(
                scaleX: (self.bounds.width - 2 * inset) / self.bounds.width,
                y: (self.bounds.height - 2 * inset) / self.bounds.height
            )
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        shapeLayer.frame = bounds
        shapeLayer.path = makePath().cgPath
    }

    private func makePath() -> UIBezierPath {
        // Inset by half the line width so the stroke stays inside the bounds.
        let rect = bounds.insetBy(dx: shapeLayer.lineWidth / 2, dy: shapeLayer.lineWidth / 2)
        let radius = min(cornerRadius, rect.width / 2, rect.height / 2)
        let arm = max(armLength, radius)
        let path = UIBezierPath()

        // Top left
        path.move(to: CGPoint(x: rect.minX, y: rect.minY + arm))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + radius))
        path.addArc(
            withCenter: CGPoint(x: rect.minX + radius, y: rect.minY + radius),
            radius: radius,
            startAngle: .pi,
            endAngle: .pi * 1.5,
            clockwise: true
        )
        path.addLine(to: CGPoint(x: rect.minX + arm, y: rect.minY))

        // Top right
        path.move(to: CGPoint(x: rect.maxX - arm, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - radius, y: rect.minY))
        path.addArc(
            withCenter: CGPoint(x: rect.maxX - radius, y: rect.minY + radius),
            radius: radius,
            startAngle: .pi * 1.5,
            endAngle: 0,
            clockwise: true
        )
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + arm))

        // Bottom right
        path.move(to: CGPoint(x: rect.maxX, y: rect.maxY - arm))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - radius))
        path.addArc(
            withCenter: CGPoint(x: rect.maxX - radius, y: rect.maxY - radius),
            radius: radius,
            startAngle: 0,
            endAngle: .pi * 0.5,
            clockwise: true
        )
        path.addLine(to: CGPoint(x: rect.maxX - arm, y: rect.maxY))

        // Bottom left
        path.move(to: CGPoint(x: rect.minX + arm, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX + radius, y: rect.maxY))
        path.addArc(
            withCenter: CGPoint(x: rect.minX + radius, y: rect.maxY - radius),
            radius: radius,
            startAngle: .pi * 0.5,
            endAngle: .pi,
            clockwise: true
        )
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - arm))

        return path
    }
}

/// Fades from transparent at the top to black at the bottom.
class CardScanGradientView: UIView {
    override class var layerClass: AnyClass {
        return CAGradientLayer.self
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        guard let gradientLayer = layer as? CAGradientLayer else { return }
        gradientLayer.colors = [UIColor.clear.cgColor, UIColor.black.cgColor, UIColor.black.cgColor]
        gradientLayer.locations = [0, 0.55, 1]
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

/// Plays a tap followed by a fading rumble when a card is detected. Falls back to the standard success
/// haptic on devices that don't support custom haptics.
class CardDetectedHaptics {
    private let duration: TimeInterval = 1.0
    private let fallbackGenerator = UINotificationFeedbackGenerator()
    private lazy var engine: CHHapticEngine? = {
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else {
            return nil
        }
        let engine = try? CHHapticEngine()
        // Stop the engine when nothing is playing to save power.
        engine?.isAutoShutdownEnabled = true
        return engine
    }()

    /// Gets the haptics ready so they play without delay.
    func prepare() {
        if let engine {
            try? engine.start()
        } else {
            fallbackGenerator.prepare()
        }
    }

    func play() {
        guard let engine, let player = try? engine.makePlayer(with: makePattern()) else {
            fallbackGenerator.notificationOccurred(.success)
            return
        }
        do {
            try engine.start()
            try player.start(atTime: CHHapticTimeImmediate)
        } catch {
            fallbackGenerator.notificationOccurred(.success)
        }
    }

    private func makePattern() throws -> CHHapticPattern {
        let tap = CHHapticEvent(
            eventType: .hapticTransient,
            parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: 1),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.6),
            ],
            relativeTime: 0
        )
        let rumble = CHHapticEvent(
            eventType: .hapticContinuous,
            parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.7),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.3),
            ],
            relativeTime: 0,
            duration: duration
        )
        // Fade the rumble out over its duration.
        let fadeOut = CHHapticParameterCurve(
            parameterID: .hapticIntensityControl,
            controlPoints: [
                CHHapticParameterCurve.ControlPoint(relativeTime: 0, value: 1),
                CHHapticParameterCurve.ControlPoint(relativeTime: duration, value: 0),
            ],
            relativeTime: 0
        )
        return try CHHapticPattern(events: [tap, rumble], parameterCurves: [fadeOut])
    }
}
