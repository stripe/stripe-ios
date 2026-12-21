//
//  ConnectComponentWebViewController.swift
//  StripeConnect
//
//  Created by Mel Ludowise on 4/30/24.
//

@_spi(InternalOnlyAPI) import StripeCore
import StripeFinancialConnections
import UIKit
import WebKit

class ConnectComponentWebViewController: ConnectWebViewController {
    private enum SensitiveDeliveryError: Int, CustomNSError {
        case refused
        case deliveryFailed

        static let errorDomain = "StripeConnect.SensitiveDeliveryError"
    }

    var onDismiss: (() -> Void)?

    /// Called with an inline component's content height, in points
    var didChangeContentHeight: ((CGFloat) -> Void)?

    /// Shows the windows an inline component opens as native sheets. Nil for other components.
    private(set) var inlineSheets: InlineSheetCoordinator?
    private weak var enclosingScrollPan: UIPanGestureRecognizer?

    /// The embedded component manager that will be used for requests.
    let componentManager: EmbeddedComponentManager

    /// The content controller that registers JS -> Swift message handlers
    private let contentController = WKUserContentController()

    /// Represents the current locale that should get sent to the webview
    private let webLocale: Locale

    private let componentBaseURL: URL

    private(set) lazy var messageSourcePolicy = STPWebMessageSourcePolicy(
        expectedSource: webView,
        allowedOriginURLs: [componentBaseURL]
    )

    /// The current notification center instance
    private let notificationCenter: NotificationCenter

    /// Manages authenticated web views
    private let authenticatedWebViewManager: AuthenticatedWebViewManager

    /// Presents the FinancialConnectionsSheet
    private let financialConnectionsPresenter: FinancialConnectionsPresenter

    private lazy var setterMessageHandler: OnSetterFunctionCalledMessageHandler = .init(
        sourcePolicy: messageSourcePolicy,
        analyticsClient: analyticsClient
    )

    private var didFailLoadWithError: (Error) -> Void

    private var pageLoaded: Bool = false

    let activityIndicator: ConnectActivityIndicator = {
        let activityIndicator = ConnectActivityIndicator()
        activityIndicator.hidesWhenStopped = true
        activityIndicator.translatesAutoresizingMaskIntoConstraints = false
        return activityIndicator
    }()

    var errorScreen: WebViewErrorScreen?

    let componentType: ComponentType

    let bundleIdProvider: () -> String?

    // If applicable, these are supplied via fetchInitProps which happens after construction
    // but before the component is created and actually able to call them
    private var supplementalFunctions: SupplementalFunctions?

    init<InitProps: Encodable>(
        componentManager: EmbeddedComponentManager,
        componentType: ComponentType,
        loadContent: Bool,
        analyticsClientFactory: ComponentAnalyticsClientFactory,
        fetchInitProps: @escaping () -> InitProps,
        didFailLoadWithError: @escaping (Error) -> Void,
        // Should only be overridden for tests
        notificationCenter: NotificationCenter = NotificationCenter.default,
        webLocale: Locale = Locale.autoupdatingCurrent,
        authenticatedWebViewManager: AuthenticatedWebViewManager = .init(),
        financialConnectionsPresenter: FinancialConnectionsPresenter = .init(),
        bundleIdProvider: @escaping () -> String? = Bundle.stp_applicationBundleId
    ) {
        self.componentManager = componentManager
        self.componentBaseURL = componentManager.baseURL
        self.notificationCenter = notificationCenter
        self.webLocale = webLocale
        self.authenticatedWebViewManager = authenticatedWebViewManager
        self.didFailLoadWithError = didFailLoadWithError
        self.financialConnectionsPresenter = financialConnectionsPresenter
        self.componentType = componentType
        self.bundleIdProvider = bundleIdProvider

        let config = WKWebViewConfiguration()

        // Allows for custom JS message handlers for JS -> Swift communication
        config.userContentController = contentController
        contentController.addUserScript(WKUserScript(
            source: Self.sensitiveDeliveryDispatcherScript,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        ))

        // Allows the identity verification flow to display the camera feed
        // embedded in the web view instead of full screen. Also works for
        // embedded YouTube videos.
        config.allowsInlineMediaPlayback = true
        if componentType.isInline {
            // Connect.js opens sheets after async work, which loses the user gesture.
            config.preferences.javaScriptCanOpenWindowsAutomatically = true
        }
        let allowedHosts = (StripeConnectConstants.allowedHosts + [self.componentManager.baseURL.host]).compactMap({ $0 })
        let analyticsClient = analyticsClientFactory(.init(
            params: ConnectJSURLParams(component: componentType, apiClient: componentManager.apiClient, publicKeyOverride: componentManager.publicKeyOverride)))
        super.init(
            configuration: config,
            analyticsClient: analyticsClient,
            allowedHosts: allowedHosts
        )

        if componentType.isInline {
            inlineSheets = InlineSheetCoordinator(
                host: self,
                componentWebView: webView,
                componentURL: componentManager.baseURL,
                backgroundColor: componentManager.appearance.colors.background ?? .white,
                sendSheetClosed: { [weak self] sheetId in
                    self?.sendMessage(SheetClosedSender(payload: .init(sheetId: sheetId)))
                },
                sendSheetCloseRequested: { [weak self] sheetId in
                    self?.sendMessage(SheetCloseRequestedSender(payload: .init(sheetId: sheetId)))
                },
                openWindow: { [weak self] configuration, navigationAction in
                    guard let self else { return nil }
                    // Today's link handling, so windows a sheet opens never become sheets.
                    return openWindow(configuration: configuration,
                                      navigationAction: navigationAction,
                                      from: InlineSheetCoordinator.topmostPresenter(from: self))
                }
            )
            // The app's screen scrolls instead of the component.
            webView.scrollView.isScrollEnabled = false
            webView.scrollView.contentInsetAdjustmentBehavior = .never
        }

        // Setup views
        webView.addSubview(activityIndicator)
        NSLayoutConstraint.activate([
            activityIndicator.centerXAnchor.constraint(equalTo: webView.centerXAnchor),
            activityIndicator.topAnchor.constraint(equalTo: webView.safeAreaLayoutGuide.topAnchor, constant: 50),
        ])

        // Colors
        updateColors(appearance: componentManager.appearance)

        // Register observers
        componentManager.registerChild(self)
        addMessageHandlers(fetchInitProps: fetchInitProps)
        addNotificationObservers()

        // Log created event
        analyticsClient.log(event: ComponentCreatedEvent())

        // Load the web page
        if loadContent {
            // Inline components show Connect.js's loading UI at the height it reports.
            if !componentType.isInline {
                activityIndicator.startAnimating()
            }
            do {
                let url = try ConnectJSURLParams(component: componentType, apiClient: componentManager.apiClient, publicKeyOverride: componentManager.publicKeyOverride).url(baseURL: componentManager.baseURL)
                analyticsClient.loadStart = .now
                webView.load(.init(url: url))
            } catch {
                showAlertAndLog(error: error)
            }
        }
    }

    /// Convenience init for empty init props
    convenience init(componentManager: EmbeddedComponentManager,
                     componentType: ComponentType,
                     loadContent: Bool,
                     analyticsClientFactory: ComponentAnalyticsClientFactory,
                     didFailLoadWithError: @escaping (Error) -> Void,
                     // Should only be overridden for tests
                     notificationCenter: NotificationCenter = NotificationCenter.default,
                     webLocale: Locale = Locale.autoupdatingCurrent,
                     authenticatedWebViewManager: AuthenticatedWebViewManager = .init(),
                     financialConnectionsPresenter: FinancialConnectionsPresenter = .init(),
                     bundleIdProvider: @escaping () -> String? = Bundle.stp_applicationBundleId
    ) {
        self.init(componentManager: componentManager,
                  componentType: componentType,
                  loadContent: loadContent,
                  analyticsClientFactory: analyticsClientFactory,
                  fetchInitProps: VoidPayload.init,
                  didFailLoadWithError: didFailLoadWithError,
                  notificationCenter: notificationCenter,
                  webLocale: webLocale,
                  authenticatedWebViewManager: authenticatedWebViewManager,
                  financialConnectionsPresenter: financialConnectionsPresenter,
                  bundleIdProvider: bundleIdProvider)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - UIViewController

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        DispatchQueue.main.async {
            self.updateAppearance(appearance: self.componentManager.appearance)
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        analyticsClient.logComponentViewed(viewedAt: .now)
        if componentType.isInline {
            observeEnclosingScrollView()
        }
    }

    // MARK: - ConnectWebViewController

    override func webViewDidFinishNavigation(to url: URL?) {
        super.webViewDidFinishNavigation(to: url)

        guard let url,
              url.absoluteStringRemovingParams == componentManager.baseURL.absoluteString else {
            analyticsClient.log(event: UnexpectedNavigationEvent(metadata: .init(url: url)))
            return
        }
        analyticsClient.logComponentWebPageLoaded(loadEnd: .now)
    }

    override func webViewDidFailNavigation(withError error: any Error) {
        super.webViewDidFailNavigation(withError: error)

        showErrorScreenIfNeeded()

        didFailLoad(error: error)
        analyticsClient.log(event: PageLoadErrorEvent(metadata: .init(
            error: error,
            url: webView.url
        )))
    }

    override func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        // If the component web page fails to load with an HTTP error, send a
        // load failure to event
        if let response = navigationResponse.response as? HTTPURLResponse,
           response.url?.absoluteStringRemovingParams == componentManager.baseURL.absoluteString,
           response.hasErrorStatus {
            let error = HTTPStatusError(errorCode: response.statusCode)
            didFailLoad(error: error)
            analyticsClient.log(event: PageLoadErrorEvent(metadata: .init(
                error: error,
                url: response.url
            )))
        }

        return await super.webView(webView, decidePolicyFor: navigationResponse)
    }

    override func webView(_ webView: WKWebView,
                          createWebViewWith configuration: WKWebViewConfiguration,
                          for navigationAction: WKNavigationAction,
                          windowFeatures: WKWindowFeatures) -> WKWebView? {
        // Windows that ask to be sheets never fall back to popups, even when they're refused.
        if let inlineSheets,
           navigationAction.targetFrame == nil,
           let url = navigationAction.request.url,
           InlineContract.isSheetRequest(url) {
            return inlineSheets.openSheet(from: webView, configuration: configuration, navigationAction: navigationAction)
        }
        return super.webView(webView, createWebViewWith: configuration, for: navigationAction, windowFeatures: windowFeatures)
    }

    struct ComponentProcessDidTerminateError: Error, AnalyticLoggableErrorV2 {
        let component: ComponentType

        func analyticLoggableSerializeForLogging() -> [String: Any] {
            ["component": component.rawValue]
        }
    }

    override func webViewDidCommitNavigation() {
        super.webViewDidCommitNavigation()
        // Sheets belong to the document that opened them.
        inlineSheets?.dismissAll()
    }

    override func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        inlineSheets?.dismissAll()
        super.webViewWebContentProcessDidTerminate(webView)
        analyticsClient.logClientError(ComponentProcessDidTerminateError(component: componentType))
    }

    // If the component fails to load entirely we show a native error screen
    // if the component has loaded then it's the component's responsibility to display the error.
    func showErrorScreenIfNeeded() {
        // An inline component is only as tall as its content, so the app shows its own error.
        guard !pageLoaded, !componentType.isInline else { return }
        let errorScreen = WebViewErrorScreen(title: STPLocalizedString(
            "Something went wrong.",
            "Title for error message when component fails to load"
        ), subtitle: STPLocalizedString(
            "Please check your connection or try again later.",
            "Subtitle for error message when component fails to load indicating there may be an issue with the internet connection."
        ), appearance: componentManager.appearance)
        self.view.addSubview(errorScreen)
        errorScreen.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            errorScreen.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            errorScreen.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            errorScreen.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
        ])
        self.errorScreen = errorScreen
    }
}

// MARK: - Internal

extension ConnectComponentWebViewController {
    /// Convenience method to add `ScriptMessageHandler`
    func addMessageHandler<Payload>(_ messageHandler: ScriptMessageHandler<Payload>,
                                    contentWorld: WKContentWorld = .page) {
        contentController.add(messageHandler, contentWorld: contentWorld, name: messageHandler.name)
    }

    func addMessageHandler(_ handler: OnSetterFunctionCalledMessageHandler.Handler) {
        setterMessageHandler.addHandler(handler: handler)
    }

    /// Convenience method to add `ScriptMessageHandlerWithReply`
    func addMessageHandler<Payload, Response>(_ messageHandler: ScriptMessageHandlerWithReply<Payload, Response>,
                                              contentWorld: WKContentWorld = .page) {
        contentController.addScriptMessageHandler(messageHandler, contentWorld: contentWorld, name: messageHandler.name)
    }

    func sendMessageAsync(_ sender: any MessageSender) async throws {
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            do {
                let message = try sender.javascriptMessage()
                webView.evaluateJavaScript(message, completionHandler: { _, error in
                    if let error = error {
                        continuation.resume(throwing: error)
                    } else {
                        continuation.resume(returning: ())
                    }
                })
            } catch {
                continuation.resume(throwing: error)
            }
        }
    }

    /// Resolves only after delivery or refusal. Unexpected failures retain diagnostic identifiers,
    /// except errors with additional analytics fields, which use a sanitized delivery-failure error.
    func sendSensitiveMessageAsync(_ sender: any MessageSender, documentID: String?) async throws {
        do {
            guard let documentID else { throw SensitiveDeliveryError.refused }
            let payload = try sender.jsonData()
            let payloadObject = try JSONSerialization.jsonObject(with: payload)
            let result: Any = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Any, Error>) in
                webView.callAsyncJavaScript(
                    """
                    if (typeof this.__stripeConnectDeliverSensitiveMessage !== 'function') {
                      return false;
                    }
                    return this.__stripeConnectDeliverSensitiveMessage(callbackName, payload, documentID);
                    """,
                    arguments: ["callbackName": sender.name, "payload": payloadObject, "documentID": documentID],
                    in: nil,
                    in: .page
                ) { result in
                    continuation.resume(with: result)
                }
            }
            guard result as? Bool == true else {
                throw SensitiveDeliveryError.refused
            }
        } catch is AnalyticLoggableErrorV2 {
            // Prevent errors from adding sensitive fields to client_error analytics.
            throw SensitiveDeliveryError.deliveryFailed
        }
    }

    /// Convenience method to send messages to the webview.
    func sendMessage(_ sender: any MessageSender) {
        Task { @MainActor in
            do {
                try await sendMessageAsync(sender)
            } catch {
                analyticsClient.logClientError(error)
            }
        }
    }

    func updateAppearance(appearance: Appearance) {
        sendMessage(UpdateConnectInstanceSender.init(payload: .init(locale: webLocale.toLanguageTag(), appearance: .init(appearance: appearance, traitCollection: traitCollection))))
        updateColors(appearance: appearance)
        errorScreen?.updateAppearance(appearance)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        let dismissedVC = self.navigationController ?? self
        if dismissedVC.isBeingDismissed {
            onDismiss?()
        }
    }

    override func didMove(toParent parent: UIViewController?) {
        super.didMove(toParent: parent)
        self.updateColors(appearance: componentManager.appearance)
    }
}

// MARK: - Enclosing scroll view

extension ConnectComponentWebViewController {
    func observeEnclosingScrollView() {
        var ancestor = view.superview
        while let current = ancestor, !(current is UIScrollView) { ancestor = current.superview }
        let pan = (ancestor as? UIScrollView)?.panGestureRecognizer
        guard pan !== enclosingScrollPan else { return }
        enclosingScrollPan?.removeTarget(self, action: #selector(enclosingScrollViewPanned(_:)))
        pan?.addTarget(self, action: #selector(enclosingScrollViewPanned(_:)))
        enclosingScrollPan = pan
    }

    // An inline web view moves with the finger, so to WebKit a drag that starts on a row looks like a long tap.
    @objc func enclosingScrollViewPanned(_ pan: UIPanGestureRecognizer) {
        guard pan.state == .began else { return }
        Self.cancelTouches(in: webView)
    }

    /// Disabling a gesture recognizer cancels it, which makes WebKit send `touchcancel` to the page.
    static func cancelTouches(in root: UIView) {
        var queue: [UIView] = [root]
        while !queue.isEmpty {
            let view = queue.removeFirst()
            for recognizer in view.gestureRecognizers ?? [] where recognizer.isEnabled {
                recognizer.isEnabled = false
                recognizer.isEnabled = true
            }
            queue.append(contentsOf: view.subviews)
        }
    }
}

// MARK: - Private

private extension ConnectComponentWebViewController {
    /// Registers JS -> Swift message handlers
    func addMessageHandlers<InitProps: Encodable>(
        fetchInitProps: @escaping () -> InitProps
    ) {
        addMessageHandler(ScriptMessageHandlerWithReply<VoidPayload, Bool>(
            name: "connectDocumentAuthority",
            sourcePolicy: messageSourcePolicy,
            requiresMainFrame: true
        ) { _ in
            true
        })
        addMessageHandler(setterMessageHandler)
        addMessageHandler(OnLoaderStartMessageHandler { [analyticsClient, activityIndicator] _ in
            analyticsClient.logComponentLoaded(loadEnd: .now)
            // Keeps the spinner around for 100ms which is just enough on most devices to smooth the transition to the web spinner
            // Any longer, and the spinner begins to conflict with the embedded loading state
            UIView.animate(withDuration: 0.1, animations: {
                activityIndicator.alpha = 0.0
            }, completion: { _ in
                activityIndicator.stopAnimating()
                activityIndicator.alpha = 1.0
            })

        })
        addMessageHandler(FetchInitParamsMessageHandler.init(sourcePolicy: messageSourcePolicy, didReceiveMessage: {[weak self] _ in
            guard let self else {
                stpAssertionFailure("Message received after web view was deallocated")
                // If self no longer exists give default values
                return .init(locale: "", appearance: .init(appearance: .default, traitCollection: .init()))
            }
            return .init(locale: webLocale.toLanguageTag(),
                         appearance: .init(appearance: componentManager.appearance, traitCollection: self.traitCollection),
                         fonts: componentManager.fonts.map({ .init(customFontSource: $0) }))
        }))
        addMessageHandler(FetchAppInfoMessageHandler.init(sourcePolicy: messageSourcePolicy, didReceiveMessage: { [weak self] _ in
            return .init(applicationId: self?.bundleIdProvider() ?? "")
        }))
        addMessageHandler(FetchInitComponentPropsMessageHandler(sourcePolicy: messageSourcePolicy, fetchInitProps) { [weak self] supplementalFunctions in
            self?.supplementalFunctions = supplementalFunctions
        })
        addMessageHandler(OnLoadErrorMessageHandler { [weak self, analyticsClient] value in
            self?.didFailLoad(error: value.error.connectEmbedError(analyticsClient: analyticsClient))
        })
        addMessageHandler(DebugMessageHandler(sourcePolicy: messageSourcePolicy, analyticsClient: analyticsClient))
        addMessageHandler(FetchClientSecretMessageHandler(sourcePolicy: messageSourcePolicy) { [weak self] _ in
            await self?.componentManager.fetchClientSecret()
        })
        addMessageHandler(PageDidLoadMessageHandler(sourcePolicy: messageSourcePolicy, analyticsClient: analyticsClient) { [weak self] payload in
            guard let self else { return }
            self.pageLoaded = true
            errorScreen?.removeFromSuperview()
            errorScreen = nil
            self.analyticsClient.pageViewId = payload.pageViewId
        })
        addMessageHandler(AccountSessionClaimedMessageHandler(sourcePolicy: messageSourcePolicy, analyticsClient: analyticsClient) { [analyticsClient] payload in
            analyticsClient.merchantId = payload.merchantId
            analyticsClient.logAccountSessionClaimed()
        })
        addMessageHandler(OpenAuthenticatedWebViewMessageHandler(sourcePolicy: messageSourcePolicy, analyticsClient: analyticsClient) { [weak self] payload in
            self?.openAuthenticatedWebView(payload)
        })
        addMessageHandler(OpenFinancialConnectionsMessageHandler(sourcePolicy: messageSourcePolicy, analyticsClient: analyticsClient) { [weak self] payload in
            self?.openFinancialConnections(payload)
        })
        addMessageHandler(CloseWebViewMessageHandler(sourcePolicy: messageSourcePolicy, analyticsClient: analyticsClient, didReceiveMessage: { [weak self] _ in
            self?.dismiss(animated: true)
        }))
        self.addMessageHandler(CallSupplementalFunctionMessageHandler(sourcePolicy: messageSourcePolicy, analyticsClient: self.analyticsClient, didReceiveMessage: { [weak self] payload in
            self?.dispatch(payload)
        }))

        guard componentType.isInline else { return }
        addMessageHandler(ComponentHeightChangedMessageHandler(sourcePolicy: messageSourcePolicy, analyticsClient: analyticsClient) { [weak self] payload in
            guard let height = InlineContract.clampedHeight(payload.height) else { return }
            self?.didChangeContentHeight?(height)
        })
        addMessageHandler(SheetChangedMessageHandler(sourcePolicy: messageSourcePolicy, analyticsClient: analyticsClient) { [weak self] payload in
            guard let height = InlineContract.clampedHeight(payload.height) else { return }
            self?.inlineSheets?.sheetDidChange(sheetId: payload.sheetId, height: height, dismissible: payload.dismissible ?? true)
        })
    }

    /// Adds NotificationCenter observers
    func addNotificationObservers() {
        notificationCenter.addObserver(
            forName: NSLocale.currentLocaleDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            sendMessage(UpdateConnectInstanceSender(payload: .init(locale: webLocale.toLanguageTag(), appearance: .init(appearance: componentManager.appearance, traitCollection: traitCollection))))
        }
    }

    func updateColors(appearance: Appearance) {
        let backgroundColor = appearance.colors.background ?? .white
        let font = appearance.typography.font?.withSize(17) ?? UIFont.systemFont(ofSize: 17, weight: .semibold)
        let textColor = appearance.colors.text ?? .black

        // An inline component shows the app's screen around what Connect.js draws, like its rounded corners.
        let viewBackgroundColor = componentType.isInline ? .clear : backgroundColor
        self.view.backgroundColor = viewBackgroundColor
        webView.backgroundColor = viewBackgroundColor
        inlineSheets?.backgroundColor = backgroundColor
        webView.isOpaque = false
        activityIndicator.tintColor = appearance.colors.loadingIndicatorColor

        let navAppearance = UINavigationBarAppearance()
        navAppearance.configureWithOpaqueBackground()
        navAppearance.backgroundColor = backgroundColor
        navAppearance.titleTextAttributes = [
            .foregroundColor: textColor,
            .font: UIFontMetrics(forTextStyle: .largeTitle).scaledFont(for: font),
        ]
        navigationItem.standardAppearance = navAppearance
        navigationItem.scrollEdgeAppearance = navAppearance

        // If the background color is unspecified then we force the appearance to light mode.
        // If a color is specified then we assume that the presenting app has set up dynamic colors
        // in the app or they have overridden the userInterfaceStyle at a higher level in the app.
        navigationController?.navigationBar.overrideUserInterfaceStyle = appearance.colors.background == nil ? .light : .unspecified

        // The buttons should be the same color as the text color
        navigationController?.navigationBar.tintColor = textColor
    }

    func didFailLoad(error: Error) {
        didFailLoadWithError(error)
        activityIndicator.stopAnimating()
    }

    /// Opens the url in the given payload in an ASWebAuthenticationSession and sends the resulting redirect to
    func openAuthenticatedWebView(_ payload: OpenAuthenticatedWebViewMessageHandler.Payload) {
        Task { @MainActor in
            do {
                analyticsClient.logAuthenticatedWebViewOpenedEvent(id: payload.id)

                let returnUrl = try await authenticatedWebViewManager.present(with: payload.url, from: view)

                analyticsClient.logAuthenticatedWebViewEventComplete(id: payload.id, redirected: returnUrl != nil)

                do {
                    try await sendSensitiveMessageAsync(ReturnedFromAuthenticatedWebViewSender(payload: .init(url: returnUrl, id: payload.id)), documentID: payload.documentID)
                } catch {
                    analyticsClient.logClientError(error)
                }
            } catch {
                analyticsClient.logAuthenticatedWebViewEventComplete(id: payload.id, error: error)
            }
        }
    }

    func openFinancialConnections(_ args: OpenFinancialConnectionsMessageHandler.Payload) {
        Task { @MainActor in
            let result = await financialConnectionsPresenter.presentForToken(
                componentManager: componentManager,
                clientSecret: args.clientSecret,
                connectedAccountId: args.connectedAccountId,
                from: self
            )

            do {
                try await sendSensitiveMessageAsync(SetCollectMobileFinancialConnectionsResult.sender(
                    value: result.toSenderValue(id: args.id, analyticsClient: analyticsClient)
                ), documentID: args.documentID)
            } catch {
                analyticsClient.logClientError(error)
            }
        }
    }

    private func dispatch(_ payload: CallSupplementalFunctionMessageHandler.Payload) {
        Task {
            let result: SupplementalFunctionCompletedSender.Payload.Result
            do {
                if let returnValue = try await supplementalFunctions?.call(payload.args) {
                    result = .success(returnValue)
                } else {
                    result = .error("No supplemental function registered for \(payload.functionName)")
                }
            } catch {
                result = .error("Error calling supplemental function")
            }

            do {
                try await sendSensitiveMessageAsync(SupplementalFunctionCompletedSender(payload: .init(
                    functionName: payload.functionName,
                    invocationId: payload.invocationId,
                    result: result
                )), documentID: payload.documentID)
            } catch {
                analyticsClient.logClientError(error)
            }
        }
    }

    // This must remain the first script registered in this controller's private content controller. At document
    // start it captures built-ins before page code runs, and native main-frame source authority decides whether
    // delivery proceeds. Requests carry the initiating document's nonce, so even a replacement document on
    // the trusted origin cannot receive an earlier result. The Document check also protects queued deliveries
    // from following a retargeted WindowProxy.
    static let sensitiveDeliveryDispatcherScript = """
    (() => {
      const global = this;
      const defineProperty = Object.defineProperty;
      const objectCreate = Object.create;
      const reflectApply = Reflect.apply;
      const promiseThen = Promise.prototype.then;
      const PromiseConstructor = Promise;
      const noArguments = objectCreate(null);
      const originalDocument = global.document;
      const objectKeys = Object.keys;
      let documentID = null;
      if (global === global.top) {
        const random = new Uint32Array(4);
        global.crypto.getRandomValues(random);
        documentID = `${random[0]}-${random[1]}-${random[2]}-${random[3]}`;
        defineProperty(global, "__stripeConnectDocumentID", {
          configurable: false, enumerable: false, writable: false, value: documentID
        });
      } else {
        // Same-origin child requests belong to the containing component document.
        try { documentID = global.top.__stripeConnectDocumentID; } catch (_) {}
      }
      // WebKit drops a handler's script object when nothing references it, and its replacement has no wrapper.
      const wrappedHandlers = [];
      defineProperty(global, "__stripeConnectWrappedHandlers", {
        configurable: false, enumerable: false, writable: false, value: wrappedHandlers
      });
      for (const name of ["openAuthenticatedWebView", "openFinancialConnections", "callSupplementalFunction"]) {
        const handler = global.webkit.messageHandlers[name];
        wrappedHandlers.push(handler);
        const postMessage = handler.postMessage;
        defineProperty(handler, "postMessage", {
          configurable: false, enumerable: false, writable: false,
          value: (payload) => {
            const request = objectCreate(null);
            const keys = objectKeys(payload);
            for (let index = 0; index < keys.length; index += 1) {
              const key = keys[index];
              if (key !== "documentID") {
                defineProperty(request, key, { enumerable: true, value: payload[key] });
              }
            }
            defineProperty(request, "documentID", { enumerable: true, value: documentID });
            return reflectApply(postMessage, handler, [request]);
          }
        });
      }
      Object.freeze(wrappedHandlers);
      if (global !== global.top) { return; }
      let authority = null;
      let authoritySettled = false;
      let authorized = false;
      const pendingState = objectCreate(null);
      pendingState.deliveries = objectCreate(null);
      pendingState.count = 0;
      const settle = (value) => {
        authoritySettled = true;
        authorized = value === true;
        const deliveries = pendingState.deliveries;
        const count = pendingState.count;
        pendingState.deliveries = objectCreate(null);
        pendingState.count = 0;
        for (let index = 0; index < count; index += 1) {
          reflectApply(deliveries[index], undefined, noArguments);
        }
      };
      defineProperty(global, "__stripeConnectDeliverSensitiveMessage", {
        configurable: false,
        enumerable: false,
        writable: false,
        value: (callbackName, payload, requestDocumentID) => {
          const deliveryPromise = new PromiseConstructor((resolve) => {
            const callback = global[callbackName];
            if (requestDocumentID !== documentID || typeof callback !== "function" || authority === null) {
              resolve(false);
              return;
            }
            const deliver = () => {
              if (!authoritySettled || !authorized) {
                resolve(false);
                return;
              }
              try {
                if (global.document !== originalDocument) {
                  resolve(false);
                  return;
                }
                reflectApply(callback, global, [payload]);
                resolve(true);
              } catch (_) {
                resolve(false);
              }
            };
            if (authoritySettled) {
              deliver();
              return;
            }
            defineProperty(pendingState.deliveries, pendingState.count, {
              configurable: false,
              enumerable: false,
              writable: false,
              value: deliver
            });
            pendingState.count += 1;
          });
          defineProperty(deliveryPromise, "then", {
            configurable: false,
            enumerable: false,
            writable: false,
            value: (onFulfilled, onRejected) => {
              const handlers = objectCreate(null);
              handlers[0] = onFulfilled;
              handlers[1] = onRejected;
              handlers.length = 2;
              return reflectApply(promiseThen, deliveryPromise, handlers);
            }
          });
          return deliveryPromise;
        }
      });
      try {
        authority = global.webkit.messageHandlers.connectDocumentAuthority.postMessage({});
        reflectApply(promiseThen, authority, [settle, () => { settle(false); }]);
      } catch (_) {
        settle(false);
      }
    })();
    """
}
