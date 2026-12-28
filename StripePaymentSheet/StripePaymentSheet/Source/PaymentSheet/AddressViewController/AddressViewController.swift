//
//  AddressViewController.swift
//  StripePaymentSheet
//
//  Created by Yuki Tokuhiro on 5/24/22.
//  Copyright © 2022 Stripe, Inc. All rights reserved.
//

import Foundation
@_spi(InternalOnlyAPI) import StripeCore
@_spi(InternalOnlyAPI) import StripeUICore
import UIKit

/// A delegate for `AddressViewController`
@MainActor @preconcurrency
public protocol AddressViewControllerDelegate: AnyObject {
    /// Called when the customer finishes entering their address or dismisses the view controller. Your implementation should dismiss the view controller.
    /// - Parameter address: A valid address or nil if the address information is incomplete or invalid.
    func addressViewControllerDidFinish(_ addressViewController: AddressViewController, with address: AddressViewController.AddressDetails?)
}

/// A view controller that collects a name and an address, with full localization and autocomplete.
/// - Note: It uses `navigationItem` and can push a view controller, so it must be shown inside a `UINavigationController`.
/// - Seealso: https://stripe.com/docs/elements/address-element?platform=ios
@objc(STPAddressViewController)
public class AddressViewController: UIViewController {
    // MARK: - Public properties
    /// Configuration containing e.g. appearance styling properties, default values, etc.
    public let configuration: Configuration
    /// Whether to use the Stripe autocomplete endpoints for address autocomplete instead of Apple MapKit.
    /// This is decided internally by the SDK (e.g. from the elements session) and defaults to `true` when there's no session to consult (e.g. the standalone Address Element).
    let useAutocompleteEndpoints: Bool
    /// A valid address or nil.
    private var addressDetails: AddressDetails? {
        return addressSection?.completeAddressDetails(
            nameField: configuration.nameField,
            defaultName: configuration.defaultValues.name,
            isCheckboxSelected: checkboxElement?.checkboxButton.isSelected
        )
    }
    /// The delegate, notified when the customer completes or cancels.
    public weak var delegate: AddressViewControllerDelegate?
    private var selectedAutoCompleteResult: PaymentSheet.Address?
    private var didLogAddressShow = false
    private var addressShowStart: Date = Date()

    /// The address as of the last open or save. Returned to the delegate when the customer
    /// cancels (taps 'X' with no changes, or discards changes) so we never hand back
    /// edited-but-abandoned data.
    private var initialAddressDetails: AddressDetails?
    /// A snapshot of the form's raw values as of the last open or save, used to detect unsaved changes.
    private var initialFormSnapshot: AddressSectionElement.AddressDetails?
    /// The autocomplete result associated with the address as of the last open or save.
    private var initialSelectedAutoCompleteResult: PaymentSheet.Address?
    /// The phone field's country as of the last open or save.
    private var initialPhoneCountryCode: String?
    /// The additional-fields checkbox state as of the last open or save.
    private var initialCheckboxSelected: Bool?

    /// Whether the customer has changed any form value since the sheet was presented.
    var hasChanges: Bool {
        guard let addressSection = addressSection else { return false }
        if addressSection.addressDetails != initialFormSnapshot { return true }
        if addressSection.phone?.selectedCountryCode != initialPhoneCountryCode { return true }
        if checkboxElement?.checkboxButton.isSelected != initialCheckboxSelected { return true }
        return false
    }

    // MARK: - Internal properties

    /// Delegate provided by the integration entry point (legacy Address Element or Checkout Sessions Shipping Address Element) that handles address saving and analytics
    @MainActor
    protocol IntegrationDelegate: AnyObject {
        /// Handles the address form being shown.
        func didShow()
        /// Handles cancellation without saving the address.
        func didCancel()
        /// Handles completion with the customer's collected address details.
        func save(addressDetails: AddressDetails) async throws
    }

    weak var integrationDelegate: IntegrationDelegate?
    let addressSpecProvider: AddressSpecProvider
    private var latestError: Error? {
        didSet {
            errorLabel.text = latestError?.localizedDescription
            errorLabel.isHidden = latestError == nil
        }
    }
    /// Whether the keyboard is showing. Used to tell a first focus (handled by the keyboard frame change) from moving between fields.
    private var isKeyboardShown = false
    lazy var scrollViewBottomConstraint: NSLayoutConstraint = {
        return scrollView.frameLayoutGuide.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor)
    }()

    // MARK: - Views
    lazy var button: ConfirmButton = {
        let button = ConfirmButton(
            status: (addressSection?.validationState.isValid ?? false) ? .enabled : .disabled,
            callToAction: .custom(title: configuration.buttonTitle),
            appearance: configuration.appearance
        ) { [weak self] in
            self?.didContinue()
        }
        return button
    }()
    private lazy var headerLabel: UILabel = {
        let header = PaymentSheetUI.makeHeaderLabel(appearance: configuration.appearance)
        header.text = configuration.title
        header.isHidden = configuration.useNavigationBarTitle
        return header
    }()
    lazy var scrollView: UIScrollView = {
        let scrollView = UIScrollView()
        #if !os(visionOS)
        scrollView.keyboardDismissMode = .onDrag
        #endif
        return scrollView
    }()
    lazy var errorLabel: UILabel = {
        let label = ElementsUI.makeErrorLabel(theme: configuration.appearance.asElementsTheme)
        label.isHidden = true
        return label
    }()

    // MARK: - Elements
    lazy var formElement: FormElement = {
        var customSpacing: [(Element, CGFloat)] = []

        // Add padding under the shipping equals billing checkbox if it exists
        if let shippingCheckbox = shippingEqualsBillingCheckbox {
            // Default spacing is a bit too tight for what we want, scale the appearance value a bit
            customSpacing.append((shippingCheckbox, configuration.appearance.sectionSpacing * 1.6))
        }

        let formElement = FormElement(
            elements: [shippingEqualsBillingCheckbox, addressSection, checkboxElement],
            theme: configuration.appearance.asElementsTheme,
            customSpacing: customSpacing
        )
        formElement.delegate = self
        return formElement
    }()
    var addressSection: AddressSectionElement?
    lazy var checkboxElement: CheckboxElement? = {
        guard let checkboxLabel = configuration.additionalFields.checkboxLabel  else { return nil }
        let element = CheckboxElement(
            theme: configuration.appearance.asElementsTheme,
            label: checkboxLabel,
            isSelectedByDefault: configuration.defaultValues.isCheckboxSelected ?? false,
            didToggle: nil
        )

        return element
    }()

    /// Returns the shipping address if it is compatible with allowed countries, otherwise returns the billing address if compatible.
    private var compatibleDefaultValues: AddressViewController.Configuration.DefaultAddressDetails? {
        // Try shipping address (defaultValues) first
        if !configuration.defaultValues.address.isEmpty {
            if isAddressCompatible(configuration.defaultValues) {
                return configuration.defaultValues
            }
        } else if configuration.defaultValues.name?.isEmpty == false {
            return configuration.defaultValues
        }

        // Fall back to billing address
        if let billingAddress = configuration.billingAddress {
            if isAddressCompatible(billingAddress) {
                return billingAddress
            }
        }

        return nil
    }

    /// Checks if an address is compatible with the allowed countries configuration.
    private func isAddressCompatible(_ addressDetails: AddressViewController.Configuration.DefaultAddressDetails) -> Bool {
        // No default address provided, early exit
        guard !addressDetails.address.isEmpty else { return false }

        return addressDetails.isCountryAllowed(configuration.allowedCountries)
    }

    private lazy var shippingEqualsBillingCheckbox: CheckboxElement? = {
        // Show checkbox when billing address is provided and is compatible with allowed countries
        guard let billingAddress = configuration.billingAddress else { return nil }

        // Check if billing address is compatible with allowed countries
        let isCompatible: Bool = {
            // No blocked countries, allow all billing addresses
            guard !configuration.allowedCountries.isEmpty else { return true }

            // Billing address has no country specified, allow it
            guard let billingCountry = billingAddress.address.country else { return true }

            // Only show checkbox for billing addresses with allowed countries
            return configuration.allowedCountries.contains(billingCountry)
        }()

        guard isCompatible else { return nil }

        // Only show checkbox if billing address has at least line1
        guard billingAddress.address.line1?.nonEmpty != nil else { return nil }

        // Default to checked if shipping address (defaultValues) is empty
        let isSelectedByDefault = configuration.defaultValues.address.isEmpty

        return CheckboxElement(
            theme: configuration.appearance.asElementsTheme,
            label: String.Localized.use_billing_address_for_shipping,
            isSelectedByDefault: isSelectedByDefault,
            didToggle: { [weak self] isSelected in
                self?.handleShippingEqualsBillingToggle(isSelected: isSelected)
            }
        )
    }()

    fileprivate lazy var closeButton: UIButton = {
        let button = SheetNavigationButton.makeCloseButton(appearance: configuration.appearance)
        button.addTarget(self, action: #selector(didTapCloseButton), for: .touchUpInside)
        return button
    }()

    private lazy var activityIndicator = UIActivityIndicatorView(style: .medium)

    private var hasLoadedSpecs = false

    // MARK: - Initializers
    /// Initializes an `AddressViewController`.
    /// - Note: Make sure you put this in a `UINavigationController` before presenting or pushing it.
    /// - Parameter configuration: The configuration for this `AddressViewController` e.g., to style the appearance.
    /// - Parameter delegate: This is called after the customer completes entering their address or cancels the sheet.
    public convenience init(
        configuration: Configuration,
        delegate: AddressViewControllerDelegate
    ) {
        self.init(
            addressSpecProvider: .shared,
            configuration: configuration,
            delegate: delegate,
            integrationDelegate: nil
        )
    }

    init(
        addressSpecProvider: AddressSpecProvider,
        configuration: Configuration,
        delegate: AddressViewControllerDelegate,
        integrationDelegate: IntegrationDelegate? = nil,
        useAutocompleteEndpoints: Bool = true
    ) {
        self.addressSpecProvider = addressSpecProvider
        self.configuration = configuration
        self.delegate = delegate
        self.useAutocompleteEndpoints = useAutocompleteEndpoints
        super.init(nibName: nil, bundle: nil)
        navigationItem.leftBarButtonItem = UIBarButtonItem(customView: closeButton)
        if configuration.useNavigationBarTitle {
            title = configuration.title
        }

        // Set the integration delegate if provided. Otherwise use the default legacy one
        self.integrationDelegate = integrationDelegate ?? self
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - Overrides
    override public func viewDidLoad() {
        super.viewDidLoad()
        STPAnalyticsClient.sharedClient.addClass(toProductUsageIfNecessary: AddressViewController.self)

        view.backgroundColor = configuration.appearance.colors.background
        // Tapping on the background view should dismiss the keyboard
        let hideKeyboardGesture = UITapGestureRecognizer(target: self, action: #selector(didTapBackground))
        hideKeyboardGesture.cancelsTouchesInView = false
        hideKeyboardGesture.delegate = self
        view.addGestureRecognizer(hideKeyboardGesture)

        activityIndicator.color = configuration.appearance.colors.background.contrastingColor
        [activityIndicator].forEach {
            view.addSubview($0)
            $0.translatesAutoresizingMaskIntoConstraints = false
        }
        NSLayoutConstraint.activate([
            activityIndicator.centerXAnchor.constraint(
                equalTo: view.safeAreaLayoutGuide.centerXAnchor),
            activityIndicator.centerYAnchor.constraint(
                equalTo: view.safeAreaLayoutGuide.centerYAnchor),
        ])

        loadSpecsIfNeeded()
        registerForKeyboardNotifications()
    }

    override public func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(true)
        integrationDelegate?.didShow()
        // Ensure we receive dismissal callbacks even when presented modally inside a UINavigationController
        navigationController?.presentationController?.delegate = self
        addressSection?.beginEditing()
    }
}

// MARK: - Keyboard handling
extension AddressViewController {
    private func registerForKeyboardNotifications() {
        NotificationCenter.default.addObserver(self, selector: #selector(adjustForKeyboard), name: UIResponder.keyboardWillHideNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(adjustForKeyboard), name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
        // Moving between fields while the keyboard is already up doesn't change the keyboard frame, so observe focus changes too.
        NotificationCenter.default.addObserver(self, selector: #selector(textFieldDidBeginEditing), name: UITextField.textDidBeginEditingNotification, object: nil)
    }

    @objc private func textFieldDidBeginEditing(notification: Notification) {
        guard isKeyboardShown, let textField = notification.object as? UITextField, textField.isDescendant(of: view) else {
            return
        }
        scrollFocusedFieldIntoView()
    }

    /// Scrolls the focused field above the keyboard. If it is the last editable field, also scrolls the button into view when both fit.
    private func scrollFocusedFieldIntoView() {
        guard let firstResponder = view.firstResponder() else {
            return
        }
        PrimaryActionReveal.scroll(
            scrollView,
            toReveal: firstResponder,
            primaryActionView: button,
            in: scrollView,
            padding: PaymentSheetUI.defaultPadding,
            obscuredBottomHeight: PrimaryActionReveal.obscuredBottomHeight(for: firstResponder)
        )
    }

    @objc private func adjustForKeyboard(notification: Notification) {
        guard
            let keyboardScreenEndFrame = (notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue
        else {
            return
        }

        let keyboardViewEndFrame = view.convert(keyboardScreenEndFrame, from: view.window)
        var keyboardInViewHeight = view.safeAreaLayoutGuide.layoutFrame.intersection(keyboardViewEndFrame).height
        isKeyboardShown = notification.name != UIResponder.keyboardWillHideNotification
        if notification.name == UIResponder.keyboardWillHideNotification {
            scrollViewBottomConstraint.constant = 0
            scrollView.contentInset.bottom = 0
        } else {
            #if !os(visionOS)
            if #available(iOS 26.0, visionOS 26.0, *), let inputAccessoryView = self.view.firstResponder()?.inputAccessoryView {
                // On iOS 26, the input accessory view is transparent, so we don't want shift the content above it.
               keyboardInViewHeight -= inputAccessoryView.frame.height
            }
            #endif
            scrollViewBottomConstraint.constant = -keyboardInViewHeight
        }

        // Animate the scrollView above the keyboard
        view.setNeedsLayout()
        UIView.animateAlongsideKeyboard(notification) {
            self.view.layoutIfNeeded()
            if self.isKeyboardShown {
                self.scrollFocusedFieldIntoView()
            }
        }
    }
}

// MARK: - Internal methods
extension AddressViewController {

    func initialAddressDetails() async -> AddressDetails? {
        await addressSpecProvider.loadAddressSpecs()
        loadViewIfNeeded()
        return addressDetails
    }

    func didContinue() {
        Task { @MainActor in
            guard let addressDetails else {
                stpAssertionFailure("AddressViewController attempted to continue with an invalid address.")
                return
            }
            setLoading(true)
            do {
                try await self.integrationDelegate?.save(addressDetails: addressDetails)
                // Re-baseline change tracking only after the save succeeds. If it fails, the
                // customer can still retry or discard the unsaved values.
                captureInitialSnapshot()
                delegate?.addressViewControllerDidFinish(self, with: addressDetails)
                selectedAutoCompleteResult = nil
            } catch {
                self.latestError = error
            }
            setLoading(false)
        }
    }

    private func setLoading(_ isLoading: Bool) {
        if isLoading {
            view.endEditing(true)
            latestError = nil
        }

        let isUserInteractionEnabled = !isLoading
        sendEventToSubviews(
            isUserInteractionEnabled ? .shouldEnableUserInteraction : .shouldDisableUserInteraction,
            from: view
        )
        view.isUserInteractionEnabled = isUserInteractionEnabled
        navigationController?.navigationBar.isUserInteractionEnabled = isUserInteractionEnabled
        closeButton.isEnabled = isUserInteractionEnabled

        let buttonStatus: ConfirmButton.Status
        if isLoading {
            buttonStatus = .processing
        } else {
            buttonStatus = addressSection?.validationState.isValid == true ? .enabled : .disabled
        }
        button.update(status: buttonStatus, animated: true)
    }

    @objc func didTapBackground() {
        view.endEditing(false)
    }

    @objc func presentAutocomplete() {
        assert(navigationController != nil)
        let keyboardShowing = view.firstResponder() != nil
        let autoCompleteViewController = AutoCompleteViewController(configuration: configuration, initialLine1Text: addressSection?.line1?.text, selectedCountry: addressSection?.selectedCountryCode ?? "", addressSpecProvider: addressSpecProvider, keyboardAlreadyShowing: keyboardShowing, useAutocompleteEndpoints: useAutocompleteEndpoints)
        autoCompleteViewController.delegate = self
        navigationController?.pushViewController(autoCompleteViewController, animated: true)
    }

    @objc func didTapCloseButton() {
        // Tapping 'X' is a cancel: if the customer changed nothing, dismiss and return the
        // as-presented address; otherwise confirm before discarding their changes.
        if hasChanges {
            presentDiscardChangesAlert()
        } else {
            integrationDelegate?.didCancel()
            delegate?.addressViewControllerDidFinish(self, with: initialAddressDetails)
        }
    }

    private func presentDiscardChangesAlert() {
        let alertController = UIAlertController(
            title: String.Localized.discard_changes_title,
            message: String.Localized.discard_changes_message,
            preferredStyle: .alert
        )
        alertController.addAction(UIAlertAction(title: String.Localized.keep_editing, style: .cancel))
        alertController.addAction(
            UIAlertAction(title: String.Localized.discard_changes, style: .destructive) { [weak self] _ in
                self?.discardChanges()
            }
        )
        present(alertController, animated: true)
    }

    func discardChanges() {
        // Revert the form to its as-opened state so a reused instance doesn't keep the discarded
        // edits, then finish with the as-opened address (never the edited-but-abandoned values).
        resetFormToInitialSnapshot()
        integrationDelegate?.didCancel()
        delegate?.addressViewControllerDidFinish(self, with: initialAddressDetails)
    }

    private func resetFormToInitialSnapshot() {
        guard let initialFormSnapshot else { return }
        // clear-then-populate (as in handleShippingEqualsBillingToggle) restores the as-opened
        // values AND clears fields like phone that populate alone would leave stale when the
        // baseline had none. setAddress rebuilds every address subfield, so line1/city/state/
        // postal/line2 revert too, and the (always-present) snapshot country is reselected.
        clearAddressSection()
        populateAddressSection(with: initialFormSnapshot)
        if let phoneCountryCode = initialPhoneCountryCode {
            addressSection?.phone?.setSelectedCountryCode(phoneCountryCode)
        }
        // Additional-fields checkbox — set after repopulation (CheckboxElement.isSelected has no
        // side effects, so this won't retrigger form population).
        checkboxElement?.isSelected = initialCheckboxSelected ?? false
        // Drop autocomplete analytics captured during the discarded edits.
        selectedAutoCompleteResult = initialSelectedAutoCompleteResult
    }

    func handleShippingEqualsBillingToggle(isSelected: Bool) {
        if isSelected {
            // Populate with billing address when checked
            if let billingAddress = configuration.billingAddress, isAddressCompatible(billingAddress) {
                populateAddressSection(with: .init(from: billingAddress))
            }
        } else {
            // Always clear when unchecked first
            clearAddressSection()

            // Then optionally populate with shipping address (defaultValues) if they exist and are different from billing
            if !configuration.defaultValues.address.isEmpty && isAddressCompatible(configuration.defaultValues) {
                // Only populate with default values if they're different from billing address
                if let billingAddress = configuration.billingAddress,
                   configuration.defaultValues.address != billingAddress.address {
                    populateAddressSection(with: .init(from: configuration.defaultValues))
                }
            }
        }
    }

    private func populateAddressSection(with addressDetails: AddressSectionElement.AddressDetails) {
        guard let addressSection = addressSection else { return }

        addressSection.setAddress(addressDetails.address)

        // Populate name and phone if available
        addressSection.name?.setText(addressDetails.name ?? "")
        if let phone = addressDetails.phone {
            // Check if phone number is in E.164 format and parse it properly
            if let parsedPhone = PhoneNumber.fromE164(phone) {
                // Use parsed country code and local number for E.164 format
                addressSection.phone?.setSelectedCountryCode(parsedPhone.countryCode, shouldUpdateDefaultNumber: false)
                addressSection.phone?.setPhoneNumber(parsedPhone.number)
            } else {
                // Fall back to original logic for non-E.164 numbers
                addressSection.phone?.setPhoneNumber(phone)
                if let phoneCountry = addressDetails.address.country {
                    addressSection.phone?.setSelectedCountryCode(phoneCountry, shouldUpdateDefaultNumber: false)
                }
            }
        }
    }

    private func clearAddressSection() {
        guard let addressSection = addressSection else { return }

        // Clear all fields
        addressSection.setAddress(.init())
        addressSection.name?.setText("")
        addressSection.phone?.clearPhoneNumber()

        // Reset to default country if needed (first in allowed countries or US)
        let defaultCountryCode = configuration.allowedCountries.first ?? "US"
        if let defaultCountryIndex = addressSection.countryCodes.firstIndex(where: { $0 == defaultCountryCode }) {
            addressSection.country.select(index: defaultCountryIndex)
        }
    }
}

// MARK: - Private methods
extension AddressViewController {
    private func makeDefaultAddressSection() -> AddressSectionElement? {
        guard hasLoadedSpecs else { return nil }

        let defaultValues = compatibleDefaultValues ?? .init()

        return AddressSectionElement(
            countries: configuration.allowedCountries.isEmpty ? nil : configuration.allowedCountries,
            addressSpecProvider: addressSpecProvider,
            defaults: .init(from: defaultValues),
            defaultFieldsToCollect: .all,
            countriesSupportingAutocomplete: configuration.autocompleteCountries,
            additionalFields: .init(from: configuration.additionalFields, nameField: configuration.nameField),
            theme: configuration.appearance.asElementsTheme,
            presentAutoComplete: { [weak self] in
                self?.presentAutocomplete()
            }
        )
    }

    private func captureInitialSnapshot() {
        // The baseline for change detection: the form as of the last open or save. Also the
        // value returned to the delegate if the customer cancels, so we never hand back
        // edited-but-abandoned data.
        self.initialAddressDetails = addressDetails
        self.initialFormSnapshot = addressSection?.addressDetails
        self.initialSelectedAutoCompleteResult = selectedAutoCompleteResult
        self.initialPhoneCountryCode = addressSection?.phone?.selectedCountryCode
        self.initialCheckboxSelected = checkboxElement?.checkboxButton.isSelected
    }

    private func loadUI() {
        self.addressSection = makeDefaultAddressSection()
        captureInitialSnapshot()

        let stackView = UIStackView(arrangedSubviews: [headerLabel, formElement.view, errorLabel])
        stackView.directionalLayoutMargins = configuration.appearance.topFormInsets
        stackView.isLayoutMarginsRelativeArrangement = true
        stackView.spacing = PaymentSheetUI.defaultPadding
        stackView.axis = .vertical

        [scrollView, stackView, button].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
        }
        view.addSubview(scrollView)
        scrollView.addSubview(stackView)
        scrollView.addSubview(button)

        NSLayoutConstraint.activate([
            scrollViewBottomConstraint,
            scrollView.frameLayoutGuide.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scrollView.frameLayoutGuide.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            scrollView.frameLayoutGuide.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            scrollView.frameLayoutGuide.widthAnchor.constraint(equalTo: scrollView.contentLayoutGuide.widthAnchor),

            stackView.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            stackView.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
            stackView.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
            stackView.bottomAnchor.constraint(equalTo: button.topAnchor, constant: -PaymentSheetUI.defaultPadding),

            button.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor, constant: configuration.appearance.formInsets.leading),
            button.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor, constant: -configuration.appearance.formInsets.trailing),
            button.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -configuration.appearance.formInsets.bottom),
        ])
    }

    private func loadSpecsIfNeeded() {
        if addressSpecProvider.countries.isEmpty {
            activityIndicator.startAnimating()

            // Load address specs
            self.addressSpecProvider.loadAddressSpecs {
                DispatchQueue.main.async {
                    self.hasLoadedSpecs = true
                    self.activityIndicator.stopAnimating()
                    self.loadUI()
                }
            }
        } else {
            self.hasLoadedSpecs = true
            self.loadUI()
        }
    }

    var addressShowAnalyticData: AddressAnalyticData {
        return AddressAnalyticData(
            addressCountryCode: addressSection?.selectedCountryCode.nonEmpty
                ?? configuration.defaultValues.address.country?.nonEmpty
                ?? "",
            autoCompleteResultedSelected: nil,
            editDistance: nil
        )
    }

    var currentAddressAnalyticData: AddressAnalyticData {
        return makeAddressAnalyticData(address: addressDetails?.address)
    }

    func addressAnalyticData(for addressDetails: AddressDetails) -> AddressAnalyticData {
        return makeAddressAnalyticData(address: addressDetails.address)
    }

    private func makeAddressAnalyticData(address: AddressDetails.Address?) -> AddressAnalyticData {
        var editDistance: Int?
        if let address, let autoCompleteAddress = selectedAutoCompleteResult {
            editDistance = PaymentSheet.Address(from: address).editDistance(from: autoCompleteAddress)
        }

        return AddressAnalyticData(
            addressCountryCode: address?.country.nonEmpty
                ?? addressSection?.selectedCountryCode.nonEmpty
                ?? configuration.defaultValues.address.country?.nonEmpty
                ?? "",
            autoCompleteResultedSelected: selectedAutoCompleteResult != nil,
            editDistance: editDistance
        )
    }
}

// MARK: - IntegrationDelegate
// Default implementation that logs completion and forwards address details to the merchant delegate
extension AddressViewController: AddressViewController.IntegrationDelegate {

    func didShow() {
        guard !didLogAddressShow else { return }
        STPAnalyticsClient.sharedClient.logAddressShow(defaultCountryCode: addressSection?.selectedCountryCode ?? "", apiClient: configuration.apiClient)
        didLogAddressShow = true
        addressShowStart = Date()
    }

    func didCancel() {
    }

    func save(addressDetails: AddressDetails) async throws {
        logAddressCompleted()
    }

    private func logAddressCompleted() {
        let analyticData = currentAddressAnalyticData
        let msToComplete = Date().timeIntervalSince(addressShowStart)
        STPAnalyticsClient.sharedClient.logAddressCompleted(
            addressCountyCode: analyticData.addressCountryCode,
            autoCompleteResultedSelected: analyticData.autoCompleteResultedSelected ?? false,
            editDistance: analyticData.editDistance,
            msToComplete: msToComplete,
            apiClient: configuration.apiClient
        )
    }
}

extension AddressViewController.IntegrationDelegate {
    func didShow() {}
    func didCancel() {}
}

// MARK: - ElementDelegate
 @_spi(InternalOnlyAPI) extension AddressViewController: ElementDelegate {
     @_spi(InternalOnlyAPI) public func didUpdate(element: Element) {
         guard let addressSection = addressSection else { assertionFailure(); return }
         self.latestError = nil // clear error on new input
         let enabled = addressSection.validationState.isValid
         button.update(status: enabled ? .enabled : .disabled, animated: true)

         // Automatically update the "shipping equals billing" checkbox based on current form state
         updateShippingEqualsBillingCheckboxState()
     }

     @_spi(InternalOnlyAPI) public func continueToNextField(element: Element) {
        // no-op
    }
}

// MARK: AutoCompleteViewControllerDelegate

extension AddressViewController: AutoCompleteViewControllerDelegate {
    func didSelectManualEntry(_ line1: String) {
        guard let addressSection = addressSection else { assertionFailure(); return }
        navigationController?.popViewController(animated: true)
        addressSection.beginManualEntry(with: line1)
    }

    func didSelectAddress(_ address: PaymentSheet.Address?) {
        guard let addressSection = addressSection else { assertionFailure(); return }
        navigationController?.popViewController(animated: true)
        guard let address = address else {
            return
        }

        let autocompleteCountryIndex = addressSection.countryCodes.firstIndex(where: { $0 == address.country })

        if let country = address.country, autocompleteCountryIndex == nil {
            // Merchant doesn't support shipping to selected country
            let errorMsg = String.Localized.does_not_support_shipping_to(countryCode: country)
            latestError = NSError(domain: "", code: 0, userInfo: [NSLocalizedDescriptionKey: errorMsg])
            return
        }

        addressSection.setAddress(address.addressSectionAddress)

        // Read back from the element so field processing (e.g. postal code truncation) is reflected
        let normalized = addressSection.addressDetails.address
        self.selectedAutoCompleteResult = PaymentSheet.Address(
            city: normalized.city, country: normalized.country, line1: normalized.line1,
            line2: normalized.line2, postalCode: normalized.postalCode, state: normalized.state
        )
    }
}

// MARK: - UIGestureRecognizerDelegate
extension AddressViewController: UIGestureRecognizerDelegate {
    public func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        return !(touch.view is UIControl) // Without this, the UIControl (e.g. button) doesn't get the touch
    }
}

// MARK: - PaymentSheet <-> AddressSectionElement Helpers
extension AddressSectionElement {
    /// The address entered in this section, or nil until it's valid.
    /// - Parameters:
    ///   - nameField: Whether the section has a name field. A hidden name is `defaultName`.
    ///   - defaultName: The name to return when the name field is hidden.
    ///   - isCheckboxSelected: The state of the host's custom checkbox, if it has one.
    func completeAddressDetails(
        nameField: AddressViewController.Configuration.NameField,
        defaultName: String?,
        isCheckboxSelected: Bool?
    ) -> AddressViewController.AddressDetails? {
        guard case .valid = validationState,
              let line1 = line1?.text.nonEmpty
        else {
            return nil
        }
        let address = AddressViewController.AddressDetails.Address(
            city: city?.text.nonEmpty,
            country: selectedCountryCode,
            line1: line1,
            line2: line2?.text.nonEmpty,
            postalCode: postalCode?.text.nonEmpty,
            state: state?.rawData.nonEmpty
        )
        let name: String?
        switch nameField {
        case .auto:
            name = self.name?.text.nonEmpty
        case .never:
            // The customer can't edit a hidden name, so the result keeps the default one.
            name = defaultName
        }
        return .init(
            address: address,
            name: name,
            phone: phone?.phoneNumber?.string(as: .e164).nonEmpty,
            isCheckboxSelected: isCheckboxSelected
        )
    }
}

extension AddressSectionElement.AddressDetails {
    init(from addressDetails: AddressViewController.Configuration.DefaultAddressDetails) {
        self.init(
            name: addressDetails.name,
            phone: addressDetails.phone,
            address: .init(
                city: addressDetails.address.city,
                country: addressDetails.address.country,
                line1: addressDetails.address.line1,
                line2: addressDetails.address.line2,
                postalCode: addressDetails.address.postalCode,
                state: addressDetails.address.state
            )
        )
    }
}

extension AddressSectionElement.AdditionalFields {
    init(
        from additionalFields: AddressViewController.Configuration.AdditionalFields,
        nameField: AddressViewController.Configuration.NameField
    ) {
        func config(from fieldConfiguration: AddressViewController.Configuration.AdditionalFields.FieldConfiguration) -> FieldConfiguration {
            switch fieldConfiguration {
            case .hidden:
                return .disabled
            case .optional:
                return .enabled(isOptional: true)
            case .required:
                return .enabled(isOptional: false)
            }
        }

        let name: FieldConfiguration
        switch nameField {
        case .auto:
            name = config(from: .required)
        case .never:
            name = .disabled
        }
        self.init(
            name: name,
            phone: config(from: additionalFields.phone)
        )
    }
}

@_spi(InternalOnlyAPI) extension AddressViewController: STPAnalyticsProtocol {
    @_spi(InternalOnlyAPI) public static var stp_analyticsIdentifier = "PaymentSheet.AddressController"
}

extension AddressViewController {
    /// Updates the checkbox state based on whether the current form matches the billing address
    private func updateShippingEqualsBillingCheckboxState() {
        guard let checkbox = shippingEqualsBillingCheckbox,
              let currentAddressSection = addressSection,
              let billingAddress = configuration.billingAddress else { return }

        // Create a temporary AddressSection with the billing address to get normalized data
        let billingAddressSection = AddressSectionElement(
            countries: configuration.allowedCountries.isEmpty ? nil : configuration.allowedCountries,
            addressSpecProvider: addressSpecProvider,
            defaults: .init(from: billingAddress),
            defaultFieldsToCollect: .all,
            additionalFields: .init(from: configuration.additionalFields, nameField: configuration.nameField),
            theme: configuration.appearance.asElementsTheme,
            presentAutoComplete: { /* no-op for comparison */ }
        )

        let currentAddressDetails = currentAddressSection.addressDetails
        let normalizedBillingAddressDetails = billingAddressSection.addressDetails

        // Check the checkbox if current form matches normalized billing address, uncheck otherwise
        checkbox.isSelected = (currentAddressDetails == normalizedBillingAddressDetails)
    }
}

extension PaymentSheet.Address {
    var addressSectionAddress: AddressSectionElement.AddressDetails.Address {
        return .init(
            city: city,
            country: country,
            line1: line1,
            line2: line2,
            postalCode: postalCode,
            state: state
        )
    }

    var isEmpty: Bool {
        return self == .init()
    }
}

// MARK: - UIAdaptivePresentationControllerDelegate
extension AddressViewController: UIAdaptivePresentationControllerDelegate {

    public func presentationControllerWillDismiss(_ presentationController: UIPresentationController) {
        // no-op. This isn't actually reachable since we always return false for ShouldDismiss,
        //  but we don't want to make public API changes by removing this function.
    }

    public func presentationControllerShouldDismiss(_ presentationController: UIPresentationController) -> Bool {
        // Disallow swipe-to-dismiss so an accidental gesture can't discard entered address data.
        // Customers exit via the 'X' button (which confirms if there are unsaved changes) or Continue.
        return false
    }
}
