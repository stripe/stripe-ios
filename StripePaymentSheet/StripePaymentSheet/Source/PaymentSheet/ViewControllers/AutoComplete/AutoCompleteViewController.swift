//
//  AutoCompleteViewController.swift
//  StripePaymentSheet
//
//  Created by Nick Porter on 6/7/22.
//  Copyright © 2022 Stripe, Inc. All rights reserved.
//

import Foundation
import MapKit
@_spi(InternalOnlyAPI) import StripeCore
@_spi(InternalOnlyAPI) import StripeUICore
import UIKit

protocol AutoCompleteViewControllerDelegate: AnyObject {

    /// Called when the user has selected an address from the auto complete suggestions
    /// - Parameter address: The address selected from the search results
    func didSelectAddress(_ address: PaymentSheet.Address?)
    func didSelectManualEntry(_ line1: String)
}

@objc(STP_Internal_AutoCompleteViewController)
class AutoCompleteViewController: UIViewController {
    let configuration: AddressViewController.Configuration
    private let checkoutSessionID: String?
    let initialLine1Text: String?
    let addressSpecProvider: AddressSpecProvider
    /// Vertical offset for the view controller content. Negative values move content up, positive values move content down.
    let verticalOffset: CGFloat
    /// Whether the keyboard was already visible when this view controller was presented.
    let keyboardAlreadyShowing: Bool
    let useAutocompleteEndpoints: Bool
    /// Session token for grouping autocomplete and place details calls.
    let sessionToken: String = UUID().uuidString

    private let minimumQueryLength: Int = 3
    private let indendationWidth: CGFloat = 5
    lazy var addressSearchCompleter: MKLocalSearchCompleter = {
       let searchCompleter = MKLocalSearchCompleter()
        searchCompleter.delegate = self
        searchCompleter.resultTypes = .address
        return searchCompleter
    }()

    private var fetchTask: Task<Void, Never>?
    var searchMapKit: (MKLocalSearch.Request) async throws -> [MKMapItem] = { request in
        try await MKLocalSearch(request: request).start().mapItems
    }
    private var debounceTask: Task<Void, Never>?
    private var lastFetchedQuery: String = ""
    var currentSource: String?
    private var autocompleteStartTime: Date = Date()
    private var mapKitQueryStartTime: Date = Date()

    weak var delegate: AutoCompleteViewControllerDelegate?

    private let cellReuseIdentifier = "autoCompleteCell"
    var results: [AddressSearchResult] = [] {
        didSet {
            separatorView.isHidden = results.isEmpty
            tableView.reloadData()
            updateEmptyState()
            let showGoogleAttribution = !results.isEmpty && currentSource?.lowercased() == "google"
            tableView.tableFooterView = showGoogleAttribution ? googleAttributionFooterView : nil
            latestError = nil // reset latest error whenever we get new results
        }
    }
    private var latestError: Error? {
        didSet {
            errorLabel.text = latestError?.localizedDescription
            errorLabel.isHidden = latestError == nil
        }
    }
    private var theme: ElementsAppearance {
        // This screen has no `SheetImplementationResolver`, so it reads the device signal to match the
        // native sheet's fields and colours, focus ring included.
        guard SheetImplementationResolver.prefersNativeSheetStyling else { return configuration.appearance.asElementsTheme }
        return configuration.appearance.restyledForNativeSheet.asElementsTheme
    }

    // MARK: - Views
    lazy var formView: UIView = {
        return formElement.view
    }()
    lazy var formStackView: UIStackView = {
        let stackView = UIStackView(arrangedSubviews: [formView])
        stackView.directionalLayoutMargins = configuration.appearance.topFormInsets
        stackView.isLayoutMarginsRelativeArrangement = true
        stackView.axis = .vertical

        return stackView
    }()
    lazy var tableView: UITableView = {
        let tableView = UITableView()
        tableView.delegate = self
        tableView.dataSource = self
        #if !os(visionOS)
        tableView.keyboardDismissMode = .onDrag
        #endif
        tableView.backgroundColor = configuration.appearance.addressScreenBackground
        tableView.separatorColor = configuration.appearance.colors.componentDivider
        tableView.tableFooterView = UIView()
        return tableView
    }()
    /// Fills the blank list before the customer types, on the native sheet, where the list area is large.
    private lazy var emptyStateView: UIView = {
        let icon = UIImageView(image: Image.icon_map_pin_house.makeImage(template: true))
        // Decorative, so it can sit lighter than the text, but still clears 3:1 as a graphic.
        icon.tintColor = .systemGray
        icon.contentMode = .scaleAspectFit
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: 24),
            icon.heightAnchor.constraint(equalToConstant: 24),
        ])

        let label = UILabel()
        label.text = Self.emptyStateText
        label.font = theme.fonts.footnote
        label.textColor = PaymentSheet.Appearance.NativeSheet.secondaryText
        label.textAlignment = .center
        label.numberOfLines = 0
        label.adjustsFontForContentSizeCategory = true
        // Keeps a single word from sitting alone on the second line.
        label.lineBreakStrategy = .pushOut

        let stack = UIStackView(arrangedSubviews: [icon, label])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 10
        stack.isAccessibilityElement = true
        stack.accessibilityLabel = Self.emptyStateText

        let container = UIView()
        container.addSubview(stack)
        stack.translatesAutoresizingMaskIntoConstraints = false
        // A narrow measure keeps the hint off the sheet's edges on the folded iPhone Duo.
        let preferredWidth = stack.widthAnchor.constraint(equalToConstant: 280)
        preferredWidth.priority = .defaultHigh
        // Below required, so the list's zero width before its first layout doesn't break the card's margins.
        let minimumMargin = stack.leadingAnchor.constraint(greaterThanOrEqualTo: container.leadingAnchor, constant: 24)
        minimumMargin.priority = .required - 1
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            // Just under the field, where the suggestions will appear, rather than floating mid-list.
            stack.topAnchor.constraint(equalTo: container.topAnchor, constant: 4),
            minimumMargin,
            preferredWidth,
        ])
        return container
    }()

    private func updateEmptyState() {
        let showsEmptyState = SheetImplementationResolver.prefersNativeSheetStyling
            && results.isEmpty
            && autoCompleteLine.text.isEmpty
        tableView.backgroundView = showsEmptyState ? emptyStateView : nil
    }

    lazy var manualEntryButton: UIButton = {
        let button = UIButton.makeManualEntryButton(appearance: configuration.appearance)
        if SheetImplementationResolver.prefersNativeSheetStyling {
            // System blue is 2.7:1 on the native sheet's grey; this blue keeps the link at 4.5:1.
            button.tintColor = PaymentSheet.Appearance.NativeSheet.accessiblePrimary
        }
        button.addTarget(self, action: #selector(manualEntryButtonTapped), for: .touchUpInside)
        return button
    }()
    lazy var separatorView: UIView = {
       let view = UIView()
        view.backgroundColor = configuration.appearance.colors.componentDivider
        view.isHidden = true
        return view
    }()
    lazy var errorLabel: UILabel = {
        let label = ElementsUI.makeErrorLabel(theme: theme)
        label.isHidden = true
        return label
    }()
    lazy var googleAttributionFooterView: UIView = {
        let image = Image.google_maps_mark.makeImage()
        let imageView = UIImageView(image: image)
        imageView.contentMode = .scaleAspectFit
        imageView.translatesAutoresizingMaskIntoConstraints = false

        let container = UIView()
        container.addSubview(imageView)

        var constraints = [
            imageView.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: tableView.layoutMargins.left + indendationWidth),
            imageView.heightAnchor.constraint(equalToConstant: UIFont.preferredFont(forTextStyle: .footnote).lineHeight < 16 ? 16 : UIFont.preferredFont(forTextStyle: .footnote).lineHeight),
            imageView.widthAnchor.constraint(equalTo: imageView.heightAnchor, multiplier: image.size.width / image.size.height),
            imageView.topAnchor.constraint(equalTo: container.topAnchor, constant: tableView.layoutMargins.top < 10 ? 10 : tableView.layoutMargins.top),
        ]
        NSLayoutConstraint.activate(constraints)
        return container
    }()

    // MARK: - Elements
    lazy var autoCompleteLine: TextFieldElement = {
        let autoCompleteLine = TextFieldElement.Address.makeAutoCompleteLine(defaultValue: initialLine1Text, theme: theme)
        autoCompleteLine.delegate = self
        return autoCompleteLine
    }()
    lazy var lineSection: SectionElement = {
        return SectionElement(elements: [autoCompleteLine], theme: theme)
    }()
    lazy var formElement: FormElement = {
        let form = FormElement(elements: [lineSection], theme: theme)
        form.delegate = self
        return form
    }()

    /// The country code selected in the address form's country dropdown, used to narrow autocomplete results.
    let selectedCountry: String

    // MARK: - Initializers
    required init(
        configuration: AddressViewController.Configuration,
        initialLine1Text: String?,
        selectedCountry: String,
        addressSpecProvider: AddressSpecProvider = .shared,
        verticalOffset: CGFloat = 0,
        keyboardAlreadyShowing: Bool = false,
        useAutocompleteEndpoints: Bool = true,
        checkoutSessionID: String? = nil
    ) {
        self.configuration = configuration
        self.checkoutSessionID = checkoutSessionID
        self.initialLine1Text = initialLine1Text
        self.selectedCountry = selectedCountry
        self.addressSpecProvider = addressSpecProvider
        self.verticalOffset = verticalOffset
        self.keyboardAlreadyShowing = keyboardAlreadyShowing
        self.useAutocompleteEndpoints = useAutocompleteEndpoints
        super.init(nibName: nil, bundle: nil)
        // The screen names itself, for the hosts that give it a navigation bar: the Address Element pushes
        // it, and the Customer Sheet and the inline address form wrap it in one. PaymentSheet's card form
        // presents it bare and shows no title yet (see `PaymentMethodFormViewController.presentAutocomplete`).
        title = Self.navigationTitle
        navigationItem.largeTitleDisplayMode = .never
        if let initialLine1Text = initialLine1Text, !initialLine1Text.isEmpty {
            if useAutocompleteEndpoints {
                fetchAPIResults(query: initialLine1Text)
            } else {
                mapKitQueryStartTime = Date()
                self.addressSearchCompleter.queryFragment = initialLine1Text
            }
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - Overrides
    var stackViewBottomConstraint: NSLayoutConstraint!
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = configuration.appearance.addressScreenBackground
        updateEmptyState()

        let buttonContainer = UIView()
        buttonContainer.addAndPinSubview(manualEntryButton, insets: NSDirectionalEdgeInsets(top: 0, leading: configuration.appearance.formInsets.leading, bottom: 8, trailing: configuration.appearance.formInsets.trailing))
        buttonContainer.addSubview(manualEntryButton)
        manualEntryButton.translatesAutoresizingMaskIntoConstraints = false

        let stackView = UIStackView(arrangedSubviews: [formStackView, errorLabel, separatorView, tableView])
        stackView.spacing = PaymentSheetUI.defaultPadding
        stackView.axis = .vertical
        stackView.setCustomSpacing(24, after: formStackView) // hardcoded from figma value
        stackView.setCustomSpacing(0, after: separatorView)
        stackView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stackView)
        view.addSubview(buttonContainer)

        buttonContainer.translatesAutoresizingMaskIntoConstraints = false

        stackViewBottomConstraint = stackView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor)
        NSLayoutConstraint.activate([
            stackViewBottomConstraint,

            stackView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: verticalOffset),
            stackView.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            stackView.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            separatorView.heightAnchor.constraint(equalToConstant: 0.33),

            buttonContainer.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            buttonContainer.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            buttonContainer.bottomAnchor.constraint(equalTo: stackView.bottomAnchor),

            manualEntryButton.heightAnchor.constraint(equalToConstant: manualEntryButton.frame.size.height),
        ])

        // Set up proper content inset for table view after layout
        view.layoutIfNeeded()
        updateTableViewInsets()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateTableViewInsets()
    }

    private func updateTableViewInsets() {
        // Add bottom content inset to tableview to account for floating button
        let buttonHeight = manualEntryButton.frame.height + 16
        tableView.contentInset.bottom = buttonHeight
        tableView.verticalScrollIndicatorInsets.bottom = buttonHeight
    }

    private func registerForKeyboardNotifications() {
        NotificationCenter.default.removeObserver(self)
        NotificationCenter.default.addObserver(self, selector: #selector(adjustForKeyboard), name: UIResponder.keyboardWillHideNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(adjustForKeyboard), name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
    }

    @objc private func adjustForKeyboard(notification: Notification) {
        guard
            let keyboardScreenEndFrame = (notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue
        else {
            return
        }

        view.layoutIfNeeded() // Ensures the view is laid out before animating
        let keyboardViewEndFrame = view.convert(keyboardScreenEndFrame, from: view.window)
        let keyboardInViewHeight = view.safeAreaLayoutGuide.layoutFrame.intersection(keyboardViewEndFrame).height
        if notification.name == UIResponder.keyboardWillHideNotification {
            stackViewBottomConstraint.constant = 0
        } else {
            stackViewBottomConstraint.constant = -keyboardInViewHeight
        }

        // Animate the container above the keyboard
        view.setNeedsLayout()
        UIView.animateAlongsideKeyboard(notification) {
            self.view.layoutIfNeeded()
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        registerForKeyboardNotifications()
        autocompleteStartTime = Date()
        STPAnalyticsClient.sharedClient.logAddressAutocompleteStart(addressCountryCode: selectedCountry, sessionToken: sessionToken, checkoutSessionID: checkoutSessionID, apiClient: configuration.apiClient)

        if let transitionCoordinator, !keyboardAlreadyShowing {
            transitionCoordinator.animate(alongsideTransition: nil) { _ in
                self.autoCompleteLine.beginEditing()
            }
        } else {
            autoCompleteLine.beginEditing()
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: Private functions

    /// Sets source and results together so `results.didSet` always sees the correct source.
    private func setResults(_ newResults: [AddressSearchResult], source: String?, requestLatency: TimeInterval? = nil) {
        currentSource = source
        results = newResults
        if let source {
            STPAnalyticsClient.sharedClient.logAddressAutocompleteSuggestions(
                addressCountryCode: selectedCountry,
                resultCount: newResults.count,
                sessionToken: sessionToken,
                source: source,
                sessionElapsed: elapsedTimeSinceAutocompleteStart,
                fetchDuration: requestLatency,
                checkoutSessionID: checkoutSessionID,
                apiClient: configuration.apiClient
            )
        }
    }

    private var elapsedTimeSinceAutocompleteStart: TimeInterval {
        return Date().timeIntervalSince(autocompleteStartTime)
    }

    @objc private func manualEntryButtonTapped() {
        // Populate address with partial for line 1
        delegate?.didSelectManualEntry(autoCompleteLine.text)
    }
}

// MARK: ElementDelegate
extension AutoCompleteViewController: ElementDelegate {
    func didUpdate(element: Element) {
        let query = autoCompleteLine.text
        updateEmptyState()
        if useAutocompleteEndpoints {
            guard query != lastFetchedQuery else { return }
            lastFetchedQuery = query
            guard query.count >= minimumQueryLength else {
                debounceTask?.cancel()
                fetchTask?.cancel()
                setResults([], source: nil)
                return
            }
            debounceTask?.cancel()
            debounceTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 100_000_000)
                guard !Task.isCancelled else { return }
                fetchAPIResults(query: query)
            }
        } else if !query.isEmpty {
            mapKitQueryStartTime = Date()
            addressSearchCompleter.queryFragment = query
        }
    }

    func continueToNextField(element: Element) {
        // no-op
    }

    private func fetchAPIResults(query: String) {
        fetchTask?.cancel()
        fetchTask = Task { @MainActor in
            do {
                let countryCodes = selectedCountry.isEmpty ? nil : [selectedCountry]
                let requestStart = Date()
                let response = try await configuration.apiClient.getAddressSuggestions(
                    searchText: query,
                    countryCodes: countryCodes,
                    sessionToken: sessionToken
                )
                guard !Task.isCancelled else { return }
                let latency = Date().timeIntervalSince(requestStart)
                self.setResults(response.suggestions, source: response.source, requestLatency: latency)
            } catch {
                guard !Task.isCancelled else { return }
                STPAnalyticsClient.sharedClient.logAddressAutocompleteError(
                    addressCountryCode: selectedCountry,
                    error: error,
                    sessionToken: self.sessionToken,
                    sessionElapsed: self.elapsedTimeSinceAutocompleteStart,
                    checkoutSessionID: self.checkoutSessionID,
                    apiClient: self.configuration.apiClient
                )
                // Fall back to MapKit on API failure
                self.mapKitQueryStartTime = Date()
                self.addressSearchCompleter.queryFragment = query
            }
        }
    }
}

// MARK: MKLocalSearchCompleterDelegate
extension AutoCompleteViewController: MKLocalSearchCompleterDelegate {
    func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        let latency = Date().timeIntervalSince(mapKitQueryStartTime)
        setResults(completer.results, source: "apple", requestLatency: latency)
    }

    func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        let nsError = error as NSError

        // Making a query with an empty string causes a server error and doesn't update search results
        if completer.queryFragment.isEmpty && nsError.code == MKError.serverFailure.rawValue {
            setResults([], source: "apple")
            return
        }

        self.latestError = error
    }
}

// MARK: - Strings
extension AutoCompleteViewController {
    static var navigationTitle: String {
        STPLocalizedString(
            "Find an address",
            "Title of a screen where the customer searches for their billing or shipping address and selects it from a list of suggestions"
        )
    }

    static var emptyStateText: String {
        STPLocalizedString(
            "Start typing to see address suggestions.",
            "Hint shown in the empty list on the address search screen before the customer types; suggestions fill the list as they type"
        )
    }
}

// MARK: TableView
extension AutoCompleteViewController: UITableViewDelegate, UITableViewDataSource {
    func numberOfSections(in tableView: UITableView) -> Int {
        return 1
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return results.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: cellReuseIdentifier) ??
             UITableViewCell(style: .subtitle, reuseIdentifier: cellReuseIdentifier)
        cell.backgroundColor = configuration.appearance.addressScreenBackground

        let result = results[indexPath.row]
        cell.textLabel?.attributedText = result.title.highlightSearchString(highlightRanges: result.titleHighlightRanges,
                                                                            textStyle: .subheadline,
                                                                            appearance: configuration.appearance,
                                                                             isSubtitle: false)

        cell.detailTextLabel?.attributedText = result.subtitle.highlightSearchString(highlightRanges: result.subtitleHighlightRanges,
                                                                            textStyle: .footnote,
                                                                            appearance: configuration.appearance,
                                                                            isSubtitle: true)
        cell.indentationWidth = indendationWidth // hardcoded value to align with searchbar textfield

        cell.contentView.directionalLayoutMargins = .insets(
            leading: configuration.appearance.formInsets.leading - indendationWidth, // adjust for the indentation
            trailing: configuration.appearance.formInsets.trailing)
        cell.contentView.preservesSuperviewLayoutMargins = false

        return cell
    }

    func tableView(_ tableView: UITableView, heightForRowAt indexPath: IndexPath) -> CGFloat {
        return 64
    }

    func tableView(_ tableView: UITableView, indentationLevelForRowAt indexPath: IndexPath) -> Int {
        return 1
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        debounceTask?.cancel()
        fetchTask?.cancel()

        let result = results[indexPath.row]
        let typedText = autoCompleteLine.text
        let queryLength = typedText.count
        let source = currentSource ?? ""

        if let suggestion = result as? AddressSuggestion {
            // If the suggestion returned with a full address, complete with that address
            if let address = suggestion.address {
                STPAnalyticsClient.sharedClient.logAddressAutocompleteSelected(
                    addressCountryCode: selectedCountry,
                    queryLength: queryLength,
                    sessionToken: sessionToken,
                    source: source,
                    sessionElapsed: elapsedTimeSinceAutocompleteStart,
                    placeId: suggestion.placeId,
                    fetchDuration: nil,
                    checkoutSessionID: checkoutSessionID,
                    apiClient: configuration.apiClient
                )
                delegate?.didSelectAddress(address)
            } else { // If the suggestion did not return with a full address, it must have a place id and source to fetch the address details
                guard let placeId = suggestion.placeId, let currentSource else {
                    delegate?.didSelectAddress(nil)
                    return
                }
                fetchTask = Task { @MainActor [weak self] in
                    guard let self else { return }
                    do {
                        let requestStart = Date()
                        let details = try await configuration.apiClient.getAddressDetails(
                            placeId: placeId,
                            source: currentSource,
                            displayTitle: suggestion.title,
                            sessionToken: sessionToken
                        )
                        guard !Task.isCancelled else { return }
                        let latency = Date().timeIntervalSince(requestStart)
                        STPAnalyticsClient.sharedClient.logAddressAutocompleteSelected(
                            addressCountryCode: selectedCountry,
                            queryLength: queryLength,
                            sessionToken: sessionToken,
                            source: source,
                            sessionElapsed: elapsedTimeSinceAutocompleteStart,
                            placeId: placeId,
                            fetchDuration: latency,
                            checkoutSessionID: checkoutSessionID,
                            apiClient: configuration.apiClient
                        )
                        delegate?.didSelectAddress(details.address)
                    } catch {
                        guard !Task.isCancelled else { return }
                        STPAnalyticsClient.sharedClient.logAddressAutocompleteError(
                            addressCountryCode: selectedCountry,
                            error: error,
                            sessionToken: sessionToken,
                            sessionElapsed: elapsedTimeSinceAutocompleteStart,
                            checkoutSessionID: checkoutSessionID,
                            apiClient: configuration.apiClient
                        )
                        let request = MKLocalSearch.Request()
                        request.naturalLanguageQuery = [suggestion.title, suggestion.subtitle]
                            .filter { !$0.isEmpty }.joined(separator: ", ")
                        request.resultTypes = .address
                        let mapKitRequestStart = Date()
                        let mapItems = try? await searchMapKit(request)
                        guard !Task.isCancelled else { return }
                        let mapKitLatency = Date().timeIntervalSince(mapKitRequestStart)
                        #if !os(visionOS)
                        let fallbackAddress = mapItems?.first?.placemark.asAddress
                        #else
                        let fallbackAddress: PaymentSheet.Address? = nil
                        #endif
                        if fallbackAddress != nil {
                            // The address now came from MapKit, not `source`'s original API-based lookup.
                            self.currentSource = "apple"
                            STPAnalyticsClient.sharedClient.logAddressAutocompleteSelected(
                                addressCountryCode: selectedCountry,
                                queryLength: queryLength,
                                sessionToken: sessionToken,
                                source: "apple",
                                sessionElapsed: elapsedTimeSinceAutocompleteStart,
                                placeId: placeId,
                                fetchDuration: mapKitLatency,
                                checkoutSessionID: checkoutSessionID,
                                apiClient: configuration.apiClient
                            )
                        }
                        delegate?.didSelectAddress(fallbackAddress)
                    }
                }
            }
        } else {
            result.asAddress { [weak self] address in
                DispatchQueue.main.async {
                    guard let self else { return }
                    STPAnalyticsClient.sharedClient.logAddressAutocompleteSelected(
                        addressCountryCode: self.selectedCountry,
                        queryLength: queryLength,
                        sessionToken: self.sessionToken,
                        source: source,
                        sessionElapsed: self.elapsedTimeSinceAutocompleteStart,
                        placeId: nil,
                        fetchDuration: nil,
                        checkoutSessionID: self.checkoutSessionID,
                        apiClient: self.configuration.apiClient
                    )
                    self.delegate?.didSelectAddress(address)
                }
            }
        }
    }

}
