//
//  PaymentSheetPresentationTests.swift
//  StripePaymentSheetTests
//
//  Created by George Birch on 8/10/26.
//

@_spi(InternalOnlyAPI) @testable import StripePayments
@_spi(InternalOnlyAPI) @_spi(AppearanceAPIAdditionsPreview) @testable import StripePaymentSheet
@_spi(InternalOnlyAPI) import StripeUICore
import UIKit
import XCTest

#if !os(visionOS)
final class PaymentSheetPresentationTests: XCTestCase {

    @MainActor
    // @iOS26
    func testHorizontalNativeSheetHeaderMatchesOpaqueContentBackground() async throws {
        // Both CI runtimes run the color checks below; the iOS 26 host must enable Liquid Glass.
        XCTAssertEqual(
            LiquidGlassDetector.isEnabledInMerchantApp,
            ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 26,
            "The test host must enable Liquid Glass on iOS 26 and later."
        )
        await AddressSpecProvider.shared.loadAddressSpecs()

        // Given a horizontal picker with an opaque form in a native sheet
        let loadResult = PaymentSheetLoader.LoadResult(
            intent: ._testPaymentIntent(paymentMethodTypes: [.card]),
            elementsSession: ._testValue(paymentMethodTypes: ["card"]),
            savedPaymentMethods: [STPPaymentMethod._testCard(), STPPaymentMethod._testCardAmex()],
            paymentMethodTypes: [.stripe(.card)],
            paymentMethodMessagingPromotionsHelper: ._testValue(),
            paymentMethodOrientation: .horizontal,
            customerProvider: CustomerProvider(customer: nil)
        )
        var configuration = PaymentSheet.Configuration()
        configuration.link = .init(display: .never)
        // A merchant background paints the sheet; the default background shows the system material instead.
        configuration.appearance.colors.background = .dynamic(light: UIColor(white: 0.98, alpha: 1), dark: UIColor(white: 0.04, alpha: 1))
        let content = PaymentSheetFlowControllerViewController(
            configuration: configuration,
            loadResult: loadResult,
            analyticsHelper: ._testValue()
        )
        let (window, sheet) = try await presentAppearanceTestSheet(content: content, appearance: configuration.appearance)
        defer {
            window.rootViewController?.dismiss(animated: false)
            window.isHidden = true
        }
        window.rootViewController?.view.backgroundColor = .systemPurple
        let navigationBar = try XCTUnwrap(sheet.navigationController?.navigationBar)

        for style in [UIUserInterfaceStyle.light, .dark] {
            // When rendering the settled sheet over a contrasting merchant background
            window.overrideUserInterfaceStyle = style
            window.layoutIfNeeded()
            try await Task.sleep(nanoseconds: 100_000_000)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.preferredRange = .standard
            let image = UIGraphicsImageRenderer(size: window.bounds.size, format: format).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            let attachment = XCTAttachment(image: image)
            attachment.lifetime = .keepAlways
            add(attachment)

            // Then empty areas of the header and form have the same rendered background
            let headerFrame = navigationBar.convert(navigationBar.bounds, to: window)
            let contentFrame = content.view.convert(content.view.bounds, to: window)
            let points = [
                // Above the centered navigation title
                CGPoint(x: headerFrame.midX, y: headerFrame.minY + 4),
                CGPoint(x: contentFrame.midX, y: contentFrame.maxY - 5),
            ]
            let colorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
            let colors = try points.map { point -> [UInt8] in
                let pixel = try XCTUnwrap(image.cgImage?.cropping(to: CGRect(origin: point, size: CGSize(width: 1, height: 1))))
                var components = [UInt8](repeating: 0, count: 4)
                try components.withUnsafeMutableBytes { buffer in
                    let context = try XCTUnwrap(CGContext(
                        data: buffer.baseAddress,
                        width: 1,
                        height: 1,
                        bitsPerComponent: 8,
                        bytesPerRow: 4,
                        space: colorSpace,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                    ))
                    context.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
                }
                return components
            }
            let expectedColor = configuration.appearance.colors.background.resolvedColor(with: navigationBar.traitCollection).rgba
            let expectedComponents = [expectedColor.red, expectedColor.green, expectedColor.blue]
            for channel in 0..<3 {
                XCTAssertEqual(CGFloat(colors[0][channel]), expectedComponents[channel] * 255, accuracy: 5, "\(style): the header must use the configured background")
                XCTAssertEqual(CGFloat(colors[0][channel]), CGFloat(colors[1][channel]), accuracy: 5, "\(style): the header must not expose the merchant background")
            }
        }
    }

    @MainActor
    private func presentAppearanceTestSheet(
        content: BottomSheetContentViewController,
        appearance: PaymentSheet.Appearance = .default
    ) async throws -> (UIWindow, NativeSheetContainerViewController) {
        let sheet = NativeSheetContainerViewController(
            contentViewController: content,
            appearance: appearance,
            didCancelNative3DS2: {}
        )
        // A cold test-host launch may still be connecting its window scene.
        let sceneConnected = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            UIApplication.shared.connectedScenes.contains { $0 is UIWindowScene }
        }, object: nil)
        await fulfillment(of: [sceneConnected], timeout: 5)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let presenter = UIViewController()
        let window = UIWindow(windowScene: scene)
        window.frame = scene.coordinateSpace.bounds
        window.rootViewController = presenter
        window.makeKeyAndVisible()
        let presented = expectation(description: "Content-sized native sheet presented")
        presenter.presentAsSheet(sheet) { presented.fulfill() }
        await fulfillment(of: [presented], timeout: 3)
        // Settle any layout-driven resize before rendering the sheet.
        try await Task.sleep(nanoseconds: 700_000_000)
        return (window, sheet)
    }

    @MainActor
    func testHorizontalNativeSheetSelectionBadgeIsOpaque() async throws {
        guard #available(iOS 16.0, *) else { throw XCTSkip("Content-sized detents require iOS 16.") }
        await AddressSpecProvider.shared.loadAddressSpecs()

        // Given a horizontal picker with the default appearance in a native sheet
        let loadResult = PaymentSheetLoader.LoadResult(
            intent: ._testPaymentIntent(paymentMethodTypes: [.card]),
            elementsSession: ._testValue(paymentMethodTypes: ["card"]),
            savedPaymentMethods: [STPPaymentMethod._testCard(), STPPaymentMethod._testCardAmex()],
            paymentMethodTypes: [.stripe(.card)],
            paymentMethodMessagingPromotionsHelper: ._testValue(),
            paymentMethodOrientation: .horizontal,
            customerProvider: CustomerProvider(customer: nil)
        )
        var configuration = PaymentSheet.Configuration()
        configuration.link = .init(display: .never)
        let content = PaymentSheetFlowControllerViewController(
            configuration: configuration,
            loadResult: loadResult,
            analyticsHelper: ._testValue()
        )
        let (window, sheet) = try await presentSelectionBadgeSheet(content: content)
        defer {
            window.rootViewController?.dismiss(animated: false)
            window.isHidden = true
        }
        let collectionView = content.savedPaymentOptionsViewController.collectionView
        let cell = try XCTUnwrap(collectionView.visibleCells.compactMap {
            $0 as? SavedPaymentMethodCollectionView.PaymentOptionCell
        }.first { $0.isSelected })
        XCTAssertFalse(cell.selectedIcon.isHidden)

        for style in [UIUserInterfaceStyle.light, .dark] {
            // When rendering the settled sheet, including after an appearance change
            window.overrideUserInterfaceStyle = style
            window.layoutIfNeeded()
            try await Task.sleep(nanoseconds: 100_000_000)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.preferredRange = .standard
            let image = UIGraphicsImageRenderer(size: window.bounds.size, format: format).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            let attachment = XCTAttachment(image: image)
            attachment.lifetime = .keepAlways
            add(attachment)

            // Then the badge keeps its configured color where it overlaps the card's border
            let badgeFrame = cell.selectedIcon.convert(cell.selectedIcon.bounds, to: window)
            let pixel = try XCTUnwrap(image.cgImage?.cropping(to: CGRect(
                x: badgeFrame.maxX - 6,
                y: badgeFrame.midY,
                width: 1,
                height: 1
            )))
            var components = [UInt8](repeating: 0, count: 4)
            let colorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
            try components.withUnsafeMutableBytes { buffer in
                let context = try XCTUnwrap(CGContext(
                    data: buffer.baseAddress,
                    width: 1,
                    height: 1,
                    bitsPerComponent: 8,
                    bytesPerRow: 4,
                    space: colorSpace,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                ))
                context.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            }
            let expectedColor = configuration.appearance.colors.primary.resolvedColor(with: cell.traitCollection).rgba
            XCTAssertEqual(CGFloat(components[0]) / 255, expectedColor.red, accuracy: 0.02)
            XCTAssertEqual(CGFloat(components[1]) / 255, expectedColor.green, accuracy: 0.02)
            XCTAssertEqual(CGFloat(components[2]) / 255, expectedColor.blue, accuracy: 0.02)
        }
        withExtendedLifetime(sheet) {}
    }

    @MainActor
    private func presentSelectionBadgeSheet(content: BottomSheetContentViewController) async throws -> (UIWindow, NativeSheetContainerViewController) {
        guard #available(iOS 16.0, *) else { throw XCTSkip("Content-sized detents require iOS 16.") }
        let sheet = NativeSheetContainerViewController(
            contentViewController: content,
            appearance: .default,
            didCancelNative3DS2: {}
        )
        // A cold test-host launch may still be connecting its window scene.
        let sceneConnected = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            UIApplication.shared.connectedScenes.contains { $0 is UIWindowScene }
        }, object: nil)
        await fulfillment(of: [sceneConnected], timeout: 5)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let presenter = UIViewController()
        let window = UIWindow(windowScene: scene)
        window.frame = scene.coordinateSpace.bounds
        window.rootViewController = presenter
        window.makeKeyAndVisible()
        let presented = expectation(description: "Content-sized native sheet presented")
        presenter.presentAsSheet(sheet) { presented.fulfill() }
        await fulfillment(of: [presented], timeout: 3)
        // Settle any layout-driven resize before capturing the initial height.
        try await Task.sleep(nanoseconds: 700_000_000)
        return (window, sheet)
    }

    @MainActor
    func testShortVerticalFlowControllerUsesFinalHeightDuringPresentation() async throws {
        guard #available(iOS 16.0, *) else { throw XCTSkip("Content-sized detents require iOS 16.") }
        guard UIDevice.current.userInterfaceIdiom == .phone else { throw XCTSkip("Native-sheet rollout requires a phone.") }
        guard !UIAccessibility.isReduceMotionEnabled else { throw XCTSkip("Presentation animations require Reduce Motion to be off.") }
        // Given a native vertical picker with fewer rows than the screen can accommodate
        await AddressSpecProvider.shared.loadAddressSpecs()
        let previousOverride = PaymentSheet.NativeSheetFeatureFlags.nativeSheetEnabledOverride
        PaymentSheet.NativeSheetFeatureFlags.nativeSheetEnabledOverride = true
        defer { PaymentSheet.NativeSheetFeatureFlags.nativeSheetEnabledOverride = previousOverride }
        let paymentMethodTypes: [STPPaymentMethodType] = [.card, .cashApp, .klarna]
        let loadResult = PaymentSheetLoader.LoadResult(
            intent: ._testPaymentIntent(paymentMethodTypes: paymentMethodTypes),
            elementsSession: ._testValue(paymentMethodTypes: paymentMethodTypes.compactMap { STPPaymentMethod.string(from: $0) }),
            savedPaymentMethods: [],
            paymentMethodTypes: paymentMethodTypes.map { .stripe($0) },
            paymentMethodMessagingPromotionsHelper: nil,
            paymentMethodOrientation: .vertical,
            customerProvider: CustomerProvider(customer: nil)
        )
        var configuration = PaymentSheet.Configuration()
        configuration.applePay = nil
        configuration.link = .init(display: .never)
        let flowController = PaymentSheet.FlowController(configuration: configuration, loadResult: loadResult, analyticsHelper: ._testValue())
        let presenter = UIViewController()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = scene.coordinateSpace.bounds
        window.rootViewController = presenter
        window.makeKeyAndVisible()
        defer {
            presenter.dismiss(animated: false)
            window.isHidden = true
        }
        let presented = expectation(description: "Short vertical picker presented")

        // When presenting through FlowController's actual native-sheet entry point
        flowController.presentPaymentOptions(from: presenter, completion: {})
        let sheet = try XCTUnwrap(presenter.presentedViewController?.bottomSheetController as? NativeSheetContainerViewController)
        let transitionCoordinator = try XCTUnwrap(sheet.rootParent.transitionCoordinator)
        transitionCoordinator.animate(alongsideTransition: nil) { _ in presented.fulfill() }
        // Sample the target bounds after UIKit establishes the actual header and safe areas.
        // The presentation layer's bounds can overshoot during UIKit's spring animation.
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertTrue(sheet.rootParent.isBeingPresented)
        let initialTargetHeight = sheet.rootParent.view.bounds.height
        await fulfillment(of: [presented], timeout: 3)
        let presentedHeight = sheet.rootParent.view.bounds.height
        try await Task.sleep(nanoseconds: 700_000_000)

        // Then the sheet opens at its final height, without growing after presentation completes
        XCTAssertLessThan(sheet.rootParent.view.bounds.height, window.bounds.height - window.safeAreaInsets.top)
        XCTAssertEqual(initialTargetHeight, sheet.rootParent.view.bounds.height, accuracy: 0.5)
        XCTAssertEqual(presentedHeight, sheet.rootParent.view.bounds.height, accuracy: 0.5)
        withExtendedLifetime(flowController) {}
    }

    @MainActor
    // @iOS26
    func testNativeSheetKeepsContentAboveKeyboardToolbar() async throws {
        guard #available(iOS 16.0, *) else { throw XCTSkip("Content-sized detents require iOS 16.") }
        // Given scrollable content with the same keyboard toolbar used by payment fields
        let content = NativeSheetStubContentViewController()
        content.view.backgroundColor = .systemBlue
        let textField = UITextField()
        textField.keyboardType = .numberPad
        textField.heightAnchor.constraint(equalToConstant: 44).isActive = true
        let toolbar = DoneButtonToolbar(delegate: nil)
        textField.inputAccessoryView = toolbar
        let remainingContent = UIView()
        remainingContent.heightAnchor.constraint(equalToConstant: 1000).isActive = true
        let stack = UIStackView(arrangedSubviews: [textField, remainingContent])
        stack.axis = .vertical
        content.view.addAndPinSubview(stack)
        let (window, sheet) = try await presentScrollableContentSizedSheet(content: content)
        defer {
            window.endEditing(true)
            window.rootViewController?.dismiss(animated: false)
            window.isHidden = true
        }

        for _ in 0..<2 {
            // When opening the keyboard and its Done toolbar repeatedly
            let keyboardShown = expectation(forNotification: UIResponder.keyboardDidShowNotification, object: nil)
            XCTAssertTrue(textField.becomeFirstResponder())
            await fulfillment(of: [keyboardShown], timeout: 5)
            sheet.view.layoutIfNeeded()

            // Then content ends above the toolbar, whose Done button is opaque
            XCTAssertGreaterThan(sheet.view.keyboardLayoutGuide.layoutFrame.height, sheet.view.safeAreaInsets.bottom)
            XCTAssertEqual(
                sheet.scrollView.frame.maxY,
                sheet.view.keyboardLayoutGuide.layoutFrame.minY,
                accuracy: 0.5
            )

            // When the keyboard is dismissed, content still reaches the bottom of the sheet
            let keyboardHidden = expectation(forNotification: UIResponder.keyboardDidHideNotification, object: nil)
            XCTAssertTrue(textField.resignFirstResponder())
            await fulfillment(of: [keyboardHidden], timeout: 5)
            sheet.view.layoutIfNeeded()
            // With a hardware keyboard, the Done toolbar stays on screen after the software keyboard hides
            let guide = sheet.view.keyboardLayoutGuide.layoutFrame
            let expectedMaxY = guide.height <= sheet.view.safeAreaInsets.bottom ? sheet.view.bounds.maxY : guide.minY
            XCTAssertEqual(sheet.scrollView.frame.maxY, expectedMaxY, accuracy: 0.5)
        }
    }

    @MainActor
    private func presentScrollableContentSizedSheet(content: BottomSheetContentViewController) async throws -> (UIWindow, NativeSheetContainerViewController) {
        guard #available(iOS 16.0, *) else { throw XCTSkip("Content-sized detents require iOS 16.") }
        let sheet = NativeSheetContainerViewController(
            contentViewController: content,
            appearance: .default,
            didCancelNative3DS2: {}
        )
        // A cold test-host launch may still be connecting its window scene.
        let sceneConnected = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            UIApplication.shared.connectedScenes.contains { $0 is UIWindowScene }
        }, object: nil)
        await fulfillment(of: [sceneConnected], timeout: 5)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let presenter = UIViewController()
        let window = UIWindow(windowScene: scene)
        window.frame = scene.coordinateSpace.bounds
        window.rootViewController = presenter
        window.makeKeyAndVisible()
        let presented = expectation(description: "Content-sized native sheet presented")
        presenter.presentAsSheet(sheet) { presented.fulfill() }
        await fulfillment(of: [presented], timeout: 3)
        // Settle any layout-driven resize before capturing the initial height.
        try await Task.sleep(nanoseconds: 700_000_000)
        return (window, sheet)
    }

    @MainActor
    func testCardScannerAnimationKeepsFooterAnchored() async throws {
        // Given an embedded card scanner that starts collapsed
        let content = NativeSheetStubContentViewController()
        let cardSection = UIView()
        cardSection.heightAnchor.constraint(equalToConstant: 100).isActive = true
        let delegate = CardSectionDelegateStub()
        let scanner = CardSectionWithScannerView(
            cardSectionView: cardSection,
            opensCardScannerAutomatically: false,
            delegate: delegate,
            analyticsHelper: nil
        )
        let footer = UIView()
        footer.heightAnchor.constraint(equalToConstant: 60).isActive = true
        let stack = UIStackView(arrangedSubviews: [scanner, footer])
        stack.axis = .vertical
        content.view.addAndPinSubview(stack)
        let (window, sheet) = try await presentScannerAnimationSheet(content: content)
        defer { window.rootViewController?.dismiss(animated: false); window.isHidden = true }
        let initialHeight = sheet.view.bounds.height
        let footerBaseline = footer.convert(footer.bounds, to: window).maxY

        // When opening the scanner through its actual entry point
        scanner.didTapCardScanButton()
        try await assertFooterRemainsAnchored(footer, in: window, baseline: footerBaseline)
        try await waitForSheetLayout {
            sheet.view.bounds.height > initialHeight + 1
        }

        // Then the sheet grows to show the scanner without pushing the footer below the sheet
        XCTAssertGreaterThan(sheet.view.bounds.height, initialHeight + 1)
        XCTAssertEqual(footer.convert(footer.bounds, to: window).maxY, footerBaseline, accuracy: 1.5)

        // When closing the scanner without scanning a card
        scanner.cardScanningViewShouldClose(scanner.cardScanningView, cardParams: nil)
        try await assertFooterRemainsAnchored(footer, in: window, baseline: footerBaseline)
        try await waitForSheetLayout {
            abs(sheet.view.bounds.height - initialHeight) < 1.5
        }

        // Then the sheet returns to its original height without leaving a gap below the footer
        XCTAssertEqual(sheet.view.bounds.height, initialHeight, accuracy: 1.5)
        XCTAssertEqual(footer.convert(footer.bounds, to: window).maxY, footerBaseline, accuracy: 1.5)
    }

    @MainActor
    private func assertFooterRemainsAnchored(_ footer: UIView, in window: UIWindow, baseline: CGFloat) async throws {
        // Sample the presentation layers: model geometry already contains the animation's final frames.
        let deadline = Date().addingTimeInterval(0.7)
        var maximumDisplacement: CGFloat = 0
        var sampleCount = 0
        while Date() < deadline {
            if let footerLayer = footer.layer.presentation(), let windowLayer = window.layer.presentation() {
                let footerBottom = footerLayer.convert(footerLayer.bounds, to: windowLayer).maxY
                maximumDisplacement = max(maximumDisplacement, abs(footerBottom - baseline))
                sampleCount += 1
            }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertGreaterThan(sampleCount, 0)
        XCTAssertLessThanOrEqual(maximumDisplacement, 1.5, "Content below the scanner must stay anchored throughout the resize.")
    }

    @MainActor
    private func waitForSheetLayout(_ condition: () -> Bool) async throws {
        // Read geometry on the main actor while allowing UIKit's animation and layout work to run.
        let deadline = Date().addingTimeInterval(3)
        while !condition(), Date() < deadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    @MainActor
    private func presentScannerAnimationSheet(content: BottomSheetContentViewController) async throws -> (UIWindow, NativeSheetContainerViewController) {
        guard #available(iOS 16.0, *) else { throw XCTSkip("Content-sized detents require iOS 16.") }
        let sheet = NativeSheetContainerViewController(
            contentViewController: content,
            appearance: .default,
            didCancelNative3DS2: {}
        )
        // A cold test-host launch may still be connecting its window scene.
        let sceneConnected = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            UIApplication.shared.connectedScenes.contains { $0 is UIWindowScene }
        }, object: nil)
        await fulfillment(of: [sceneConnected], timeout: 5)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let presenter = UIViewController()
        let window = UIWindow(windowScene: scene)
        window.frame = scene.coordinateSpace.bounds
        window.rootViewController = presenter
        window.makeKeyAndVisible()
        let presented = expectation(description: "Content-sized native sheet presented")
        presenter.presentAsSheet(sheet) { presented.fulfill() }
        await fulfillment(of: [presented], timeout: 3)
        // Settle any layout-driven resize before capturing the initial height.
        try await Task.sleep(nanoseconds: 700_000_000)
        return (window, sheet)
    }

    @MainActor
    func testNativeSheetResizesNestedContentAcrossMaximumHeight() async throws {
        guard #available(iOS 16.0, *) else { throw XCTSkip("Content-sized detents require iOS 16.") }
        // Given short content with a nested section that can grow past the available sheet height
        let content = NativeSheetStubContentViewController()
        let initialSection = UIView()
        initialSection.heightAnchor.constraint(equalToConstant: 200).isActive = true
        let additionalSection = UIView()
        // Allow the stack's required hiding constraint to collapse this fixed-height section.
        let additionalSectionHeight = additionalSection.heightAnchor.constraint(equalToConstant: 100)
        additionalSectionHeight.priority = .defaultHigh
        additionalSectionHeight.isActive = true
        additionalSection.isHidden = true
        let bottomMarker = UIView()
        bottomMarker.translatesAutoresizingMaskIntoConstraints = false
        additionalSection.addSubview(bottomMarker)
        NSLayoutConstraint.activate([
            bottomMarker.widthAnchor.constraint(equalToConstant: 8),
            bottomMarker.heightAnchor.constraint(equalToConstant: 8),
            bottomMarker.centerXAnchor.constraint(equalTo: additionalSection.centerXAnchor),
            bottomMarker.bottomAnchor.constraint(equalTo: additionalSection.bottomAnchor),
        ])
        let nestedStack = UIStackView(arrangedSubviews: [initialSection, additionalSection])
        nestedStack.axis = .vertical
        content.view.addAndPinSubview(nestedStack)
        let (window, sheet) = try await presentContentSizedSheet(content: content)
        defer {
            window.rootViewController?.dismiss(animated: false)
            window.isHidden = true
        }
        let originalHeight = sheet.view.bounds.height
        let originalViewportHeight = NativeSheetLayoutTestHelper.viewportHeight(in: sheet)

        // Calibrate the height cap with UIKit before exercising automatic content-driven resizing.
        let presentation = try XCTUnwrap(sheet.rootParent.sheetPresentationController)
        presentation.animateChanges {
            presentation.detents = [sheet.contentSizedDetent, .large()]
            presentation.selectedDetentIdentifier = .large
        }
        try await NativeSheetLayoutTestHelper.waitForLayout(of: sheet, expected: "the large detent to finish expanding") {
            sheet.view.bounds.height > originalHeight + 1
                && abs(sheet.rootParent.view.bounds.height - presentation.frameOfPresentedViewInContainerView.height) < 1
        }
        let maximumHeight = sheet.view.bounds.height
        let maximumViewportHeight = NativeSheetLayoutTestHelper.viewportHeight(in: sheet)
        presentation.animateChanges {
            presentation.detents = [sheet.contentSizedDetent]
            presentation.selectedDetentIdentifier = NativeSheetContainerViewController.contentDetentIdentifier
        }
        try await NativeSheetLayoutTestHelper.waitForContentToFit(in: sheet, content: content.view)
        XCTAssertEqual(sheet.view.bounds.height, originalHeight, accuracy: 1)

        // When only the nested stack is laid out during expansion
        nestedStack.toggleArrangedSubview(additionalSection, shouldShow: true, animated: true)
        try await NativeSheetLayoutTestHelper.waitForContentToFit(in: sheet, content: content.view, expectedContentHeight: 300)

        // Then a known 100-point content increase produces the same viewport and sheet increase
        XCTAssertEqual(NativeSheetLayoutTestHelper.viewportHeight(in: sheet) - originalViewportHeight, 100, accuracy: 1)
        XCTAssertEqual(sheet.view.bounds.height - originalHeight, 100, accuracy: 1)

        // When the same nested section is reopened taller than the available sheet
        nestedStack.toggleArrangedSubview(additionalSection, shouldShow: false, animated: true)
        try await NativeSheetLayoutTestHelper.waitForContentToFit(in: sheet, content: content.view, expectedContentHeight: 200)
        additionalSectionHeight.constant = window.bounds.height * 2
        nestedStack.toggleArrangedSubview(additionalSection, shouldShow: true, animated: true)
        let expectedContentHeight = 200 + additionalSectionHeight.constant
        try await NativeSheetLayoutTestHelper.waitForLayout(
            of: sheet,
            expected: "content height \(expectedContentHeight), sheet height \(maximumHeight), and viewport height \(maximumViewportHeight)"
        ) {
            abs(sheet.scrollView.contentSize.height - expectedContentHeight) < 1
                && abs(sheet.view.bounds.height - maximumHeight) < 1
                && abs(NativeSheetLayoutTestHelper.viewportHeight(in: sheet) - maximumViewportHeight) < 1
        }

        // Then it reaches the same height as the large detent, and the bottom content is reachable
        XCTAssertGreaterThan(sheet.scrollView.contentSize.height, NativeSheetLayoutTestHelper.viewportHeight(in: sheet))
        XCTAssertEqual(sheet.scrollView.frame.maxY, sheet.view.bounds.maxY, accuracy: 1)
        XCTAssertTrue(sheet.scrollView.isScrollEnabled)
        let markerRect = bottomMarker.convert(bottomMarker.bounds, to: sheet.scrollView)
        sheet.scrollView.scrollRectToVisible(markerRect, animated: false)
        let visibleBounds = sheet.scrollView.bounds.inset(by: sheet.scrollView.adjustedContentInset)
        XCTAssertGreaterThan(sheet.scrollView.contentOffset.y, 0)
        XCTAssertTrue(visibleBounds.insetBy(dx: -1, dy: -1).contains(bottomMarker.convert(bottomMarker.bounds, to: sheet.scrollView)))

        // ...and collapsing the nested section returns the sheet to its content height
        nestedStack.toggleArrangedSubview(additionalSection, shouldShow: false, animated: true)
        try await NativeSheetLayoutTestHelper.waitForContentToFit(in: sheet, content: content.view, expectedContentHeight: 200)
        XCTAssertEqual(sheet.view.bounds.height, originalHeight, accuracy: 1)
    }

    @MainActor
    func testNativeSheetResizesToScrollableContentAtRegularWidth() async throws {
        guard #available(iOS 17.0, *) else { throw XCTSkip("Trait overrides require iOS 17.") }
        // Given the regular-width presentation used by an unfolded phone
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let presenter = UIViewController()
        presenter.traitOverrides.horizontalSizeClass = .regular
        let window = UIWindow(windowScene: scene)
        window.frame = scene.coordinateSpace.bounds
        window.rootViewController = presenter
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        await AddressSpecProvider.shared.loadAddressSpecs()
        let paymentMethodTypes: [STPPaymentMethodType] = [
            .card, .cashApp, .klarna, .affirm, .USBankAccount, .afterpayClearpay, .payPal,
            .revolutPay, .alipay, .bancontact, .EPS, .iDEAL, .SEPADebit, .OXXO,
        ]
        let loadResult = PaymentSheetLoader.LoadResult(
            intent: ._testPaymentIntent(paymentMethodTypes: paymentMethodTypes),
            elementsSession: ._testValue(paymentMethodTypes: paymentMethodTypes.compactMap { STPPaymentMethod.string(from: $0) }),
            savedPaymentMethods: [],
            paymentMethodTypes: paymentMethodTypes.map { .stripe($0) },
            paymentMethodMessagingPromotionsHelper: ._testValue(),
            paymentMethodOrientation: .vertical,
            customerProvider: CustomerProvider(customer: nil)
        )
        var configuration = PaymentSheet.Configuration()
        configuration.applePay = nil
        configuration.link = .init(display: .never)
        let content = PaymentSheetVerticalViewController(
            configuration: configuration,
            loadResult: loadResult,
            isFlowController: false,
            analyticsHelper: ._testValue()
        )
        let paymentSheet = PaymentSheet(paymentIntentClientSecret: "pi_test_secret_test", configuration: configuration)
        let sheet = NativeSheetContainerViewController(
            contentViewController: paymentSheet.loadingViewController,
            appearance: .default,
            didCancelNative3DS2: {}
        )
        let presented = expectation(description: "Regular-width native sheet presented")

        // When replacing the loading spinner with content taller than the available sheet
        presenter.presentAsSheet(sheet) { presented.fulfill() }
        await fulfillment(of: [presented], timeout: 3)
        let navigationController = try XCTUnwrap(presenter.presentedViewController as? UINavigationController)
        let sheetPresentationController = try XCTUnwrap(navigationController.sheetPresentationController)
        XCTAssertEqual(sheetPresentationController.selectedDetentIdentifier, NativeSheetContainerViewController.contentDetentIdentifier)
        let contentVisible = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            content.view.window != nil && content.view.alpha == 1
        }, object: nil)
        sheet.setViewControllers([content])

        // Then resizing completes, the viewport stays capped, and the app can dismiss the sheet
        await fulfillment(of: [contentVisible], timeout: 3)
        XCTAssertGreaterThan(sheet.scrollView.contentSize.height, sheet.scrollView.bounds.height)
        XCTAssertLessThanOrEqual(sheet.scrollView.frame.maxY, sheet.view.bounds.maxY + 0.5)
        let dismissed = expectation(description: "Regular-width native sheet dismissed")
        presenter.dismiss(animated: false) { dismissed.fulfill() }
        await fulfillment(of: [dismissed], timeout: 3)
    }

    @MainActor
    func testFullScreenContentAsksForTheWholeCenteredSheetHeight() async throws {
        // Given a regular-width sheet, as on an unfolded phone, showing a short screen
        let (window, sheet, navigationController, availableHeight) = try await presentRegularWidthSheet(
            content: MeasuredSheetContentViewController(contentHeight: 200)
        )
        defer { window.isHidden = true }
        XCTAssertLessThan(navigationController.preferredContentSize.height, availableHeight)

        // When the 3DS2 challenge replaces it, whose view is pinned to its host's edges and fits no height of its own
        sheet.pushContentViewController(FullScreenSheetContentViewController())
        try await waitForSheetLayout { navigationController.preferredContentSize.height >= availableHeight }

        // Then the sheet asks for the whole available height instead of keeping the short screen's
        XCTAssertGreaterThanOrEqual(navigationController.preferredContentSize.height, availableHeight)
    }

    @MainActor
    func testCenteredSheetAsksForTheFittedHeightOfOrdinaryContent() async throws {
        // Given the same regular-width sheet
        let (window, sheet, navigationController, availableHeight) = try await presentRegularWidthSheet(
            content: MeasuredSheetContentViewController(contentHeight: 200)
        )
        defer { window.isHidden = true }
        let shortRequestedHeight = navigationController.preferredContentSize.height

        // When a taller screen that doesn't ask for the full screen replaces it
        sheet.pushContentViewController(MeasuredSheetContentViewController(contentHeight: 400))
        try await waitForSheetLayout { navigationController.preferredContentSize.height > shortRequestedHeight + 1 }

        // Then the sheet asks for that screen's height and stops there
        XCTAssertGreaterThan(navigationController.preferredContentSize.height, shortRequestedHeight + 1)
        XCTAssertLessThan(navigationController.preferredContentSize.height, availableHeight)
    }

    /// A centered sheet is laid out from its preferred content size, so that is what these tests read. They can't
    /// read the sheet's own frame instead: the test host's window is phone-sized, so UIKit edge-attaches the sheet
    /// and sizes it from the content detent, which already answers `maximumDetentValue` for full-screen content.
    @MainActor
    private func presentRegularWidthSheet(
        content: BottomSheetContentViewController
    ) async throws -> (UIWindow, NativeSheetContainerViewController, UINavigationController, CGFloat) {
        guard #available(iOS 17.0, *) else { throw XCTSkip("Trait overrides require iOS 17.") }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let presenter = UIViewController()
        presenter.traitOverrides.horizontalSizeClass = .regular
        let window = UIWindow(windowScene: scene)
        window.frame = scene.coordinateSpace.bounds
        window.rootViewController = presenter
        window.makeKeyAndVisible()
        let sheet = NativeSheetContainerViewController(
            contentViewController: content,
            appearance: .default,
            didCancelNative3DS2: {}
        )
        let presented = expectation(description: "Regular-width native sheet presented")
        presenter.presentAsSheet(sheet) { presented.fulfill() }
        await fulfillment(of: [presented], timeout: 3)
        let navigationController = try XCTUnwrap(presenter.presentedViewController as? UINavigationController)
        let availableHeight = try XCTUnwrap(navigationController.presentationController?.containerView?.bounds.height)
        // Settle the opening animation before measuring the height it settled at.
        try await Task.sleep(nanoseconds: 700_000_000)
        return (window, sheet, navigationController, availableHeight)
    }

    @MainActor
    func testNativeGlassPresentationFadesBackground() async throws {
        guard #available(iOS 26.0, *) else { throw XCTSkip("Liquid Glass requires iOS 26.") }
        guard !UIAccessibility.isReduceMotionEnabled else { throw XCTSkip("Presentation animations require Reduce Motion to be off.") }
        // Given real payment content using native sheets and Liquid Glass
        await AddressSpecProvider.shared.loadAddressSpecs()
        let previousOverride = PaymentSheet.NativeSheetFeatureFlags.nativeSheetEnabledOverride
        PaymentSheet.NativeSheetFeatureFlags.nativeSheetEnabledOverride = true
        defer { PaymentSheet.NativeSheetFeatureFlags.nativeSheetEnabledOverride = previousOverride }
        var appearance = PaymentSheet.Appearance.default
        appearance.applyLiquidGlass()
        for variant in ["horizontal", "vertical", "embedded"] {
            let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
            let presenter = UIViewController()
            presenter.view.backgroundColor = .white
            let window = UIWindow(windowScene: scene)
            window.frame = UIScreen.main.bounds
            window.rootViewController = presenter
            window.makeKeyAndVisible()
            defer { window.isHidden = true }
            try await Task.sleep(nanoseconds: 200_000_000)
            var flowController: PaymentSheet.FlowController?
            var embeddedElement: EmbeddedPaymentElement?

            // When opening the FlowController picker or Embedded's card form
            let loadResult = PaymentSheetLoader.LoadResult(
                intent: ._testPaymentIntent(paymentMethodTypes: [.card]),
                elementsSession: ._testValue(paymentMethodTypes: ["card"]),
                savedPaymentMethods: [],
                paymentMethodTypes: [.stripe(.card)],
                paymentMethodMessagingPromotionsHelper: ._testValue(),
                paymentMethodOrientation: variant == "horizontal" ? .horizontal : .vertical,
                customerProvider: CustomerProvider(customer: nil)
            )
            var configuration = PaymentSheet.Configuration()
            configuration.appearance = appearance
            configuration.applePay = nil
            configuration.link = .init(display: .never)
            if variant == "embedded" {
                var embeddedConfiguration = EmbeddedPaymentElement.Configuration()
                embeddedConfiguration.appearance = appearance
                let element = EmbeddedPaymentElement(configuration: embeddedConfiguration, loadResult: loadResult, analyticsHelper: ._testValue())
                embeddedElement = element
                element.presentingViewController = presenter
                presenter.view.addSubview(element.view)
                element.view.frame = presenter.view.bounds
                element.embeddedPaymentMethodsView.didTap(rowButton: element.embeddedPaymentMethodsView.getRowButton(accessibilityIdentifier: "Card"))
            } else {
                flowController = PaymentSheet.FlowController(configuration: configuration, loadResult: loadResult, analyticsHelper: ._testValue())
                flowController?.presentPaymentOptions(from: presenter, completion: {})
            }

            // Then the rendered background starts lighter and darkens during the opening animation.
            try await Task.sleep(nanoseconds: 25_000_000)
            let navigationController = try XCTUnwrap(presenter.presentedViewController as? UINavigationController)
            XCTAssertTrue(navigationController.viewControllers.first is NativeSheetContainerViewController)
            var pending = [window as UIView]
            var dimmingLayer: CALayer?
            while let view = pending.popLast() {
                // Search UIKit's presentation chrome, not the payment form's own animations.
                guard view !== navigationController.view, view !== presenter.view else { continue }
                if let alpha = view.layer.backgroundColor?.alpha, alpha > 0, alpha < 1,
                   view.layer.animation(forKey: "backgroundColor") != nil {
                    dimmingLayer = view.layer
                    break
                }
                pending.append(contentsOf: view.subviews)
            }
            let layer = try XCTUnwrap(dimmingLayer, "Missing dimming animation for \(variant)")
            let targetAlpha = try XCTUnwrap(layer.backgroundColor?.alpha)
            let initialAlpha = try XCTUnwrap(layer.presentation()?.backgroundColor?.alpha)
            XCTAssertLessThan(initialAlpha, targetAlpha * 0.75, "\(variant) dimmed immediately")
            try await Task.sleep(nanoseconds: 75_000_000)
            let laterAlpha = try XCTUnwrap(layer.presentation()?.backgroundColor?.alpha)
            XCTAssertGreaterThan(laterAlpha, initialAlpha + 0.01, "\(variant) did not fade")

            // Let UIKit finish presenting before dismissing this variant.
            try await Task.sleep(nanoseconds: 500_000_000)
            let dismissed = expectation(description: "Dismissed \(variant)")
            presenter.dismiss(animated: false) { dismissed.fulfill() }
            await fulfillment(of: [dismissed], timeout: 3)
            withExtendedLifetime((flowController, embeddedElement)) {}
        }
    }

    @MainActor
    func testPreparingNativeSheetDoesNotResizePresentationHost() {
        // Given a navigation controller whose bounds differ from the content's available width
        let sheet = NativeSheetContainerViewController(
            contentViewController: MeasuredSheetContentViewController(),
            appearance: .default,
            didCancelNative3DS2: {}
        )
        let navigationController = UINavigationController(rootViewController: sheet)
        navigationController.view.frame = CGRect(x: 0, y: 0, width: 1024, height: 800)

        // When measuring content before presentation
        sheet.prepareForPresentation(in: 375)

        // Then only the content is resized; UIKit retains control of the presentation host's layout
        XCTAssertEqual(sheet.view.bounds.width, 375)
        XCTAssertEqual(navigationController.view.bounds.width, 1024)
    }

    @MainActor
    // @iOS26
    func testLegacyLinkSheetUsesCustomPresentationControllerAfterEarlyContentSwap() async throws {
        guard UIDevice.current.userInterfaceIdiom == .phone, !SheetImplementationResolver.isRequiredForDevice else {
            throw XCTSkip("Requires an iPhone that supports the legacy Link sheet.")
        }

        // A cold test-host launch may still be connecting its window scene.
        let sceneConnected = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            UIApplication.shared.connectedScenes.contains { $0 is UIWindowScene }
        }, object: nil)

        await fulfillment(of: [sceneConnected], timeout: 5)

        let window = UIWindow.makeForTesting()
        let presentingViewController = UIViewController()
        window.rootViewController = presentingViewController
        window.makeKeyAndVisible()

        defer {
            presentingViewController.dismiss(animated: false)
            window.isHidden = true
        }

        // Link can replace its loader with the no-funding-sources screen before presenting.
        // We test this behavior to ensure that we don't reintroduce a failed presentation as fixed
        // here: https://github.com/stripe/stripe-ios/pull/7783/
        let sheet = LinkSheetContainerFactory.make(contentViewController: MeasuredSheetContentViewController())
        sheet.setViewControllers([MeasuredSheetContentViewController()])

        let presented = expectation(description: "Sheet was successfully presented")
        presentingViewController.presentAsSheet(sheet) {
            presented.fulfill()
        }

        await fulfillment(of: [presented], timeout: 3)

        XCTAssertTrue(presentingViewController.presentedViewController?.presentationController is BottomSheetPresentationController)
    }

    @MainActor
    func testPresentAsSheetUsesNativeSheetBehavior() throws {
        // Given
        let contentViewController = NativeSheetStubContentViewController()
        let sheetViewController = NativeSheetContainerViewController(
            contentViewController: contentViewController,
            appearance: .default,
            didCancelNative3DS2: {}
        )
        var presentedViewController: UIViewController?
        let presentingViewController = PresentationCapturingViewController {
            presentedViewController = $0
        }

        // When
        presentingViewController.presentAsSheet(sheetViewController)

        // Then
        let navigationController = try XCTUnwrap(presentedViewController as? UINavigationController)
        XCTAssertIdentical(navigationController.topViewController, sheetViewController)
        XCTAssertIdentical(navigationController.bottomSheetController, sheetViewController)
        XCTAssertIdentical(contentViewController.navigationBar.systemNavigationItem, sheetViewController.navigationItem)
        // UIKit may return the concrete style that its default automatic presentation resolves to.
        XCTAssertEqual(navigationController.modalPresentationStyle, UINavigationController().modalPresentationStyle)
        XCTAssertTrue(navigationController.isModalInPresentation)

        let sheetPresentationController = try XCTUnwrap(navigationController.sheetPresentationController)
        XCTAssertIdentical(sheetPresentationController.delegate, sheetViewController)
        XCTAssertEqual(sheetPresentationController.detents.count, 1)
        if #available(iOS 16.0, *) {
            XCTAssertEqual(
                sheetPresentationController.detents.first?.identifier,
                NativeSheetContainerViewController.contentDetentIdentifier
            )
            XCTAssertEqual(
                sheetPresentationController.selectedDetentIdentifier,
                NativeSheetContainerViewController.contentDetentIdentifier
            )
        } else {
            XCTAssertEqual(sheetPresentationController.selectedDetentIdentifier, .large)
        }
        XCTAssertFalse(sheetPresentationController.prefersGrabberVisible)
        let expectedCornerRadius = SheetImplementationResolver.isRequiredForDevice ? nil : sheetViewController.sheetCornerRadius
        XCTAssertEqual(sheetPresentationController.preferredCornerRadius, expectedCornerRadius)
        XCTAssertFalse(sheetPresentationController.prefersScrollingExpandsWhenScrolledToEdge)
        XCTAssertFalse(sheetPresentationController.prefersEdgeAttachedInCompactHeight)
    }

    @MainActor
    func testNativeSheetUpdatesNavigationItemWhenLoadingCompletes() async throws {
        // Given a native sheet showing its loading spinner
        let paymentSheet = PaymentSheet(paymentIntentClientSecret: "pi_test_secret_test", configuration: .init())
        let loadingContent = LoadingViewController(delegate: paymentSheet, appearance: .default)
        let sheet = NativeSheetContainerViewController(
            contentViewController: loadingContent,
            appearance: .default,
            didCancelNative3DS2: {}
        )
        let presenter = UIViewController()
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = presenter
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let presented = expectation(description: "Loading sheet presented")
        presenter.presentAsSheet(sheet) { presented.fulfill() }
        await fulfillment(of: [presented], timeout: 3)

        // When the loaded content replaces the spinner and resizes the sheet
        let loadedContent = MeasuredSheetContentViewController(contentHeight: 400)
        let loaded = expectation(description: "Loaded content appeared")
        loadedContent.onDidAppear = { loaded.fulfill() }
        sheet.setViewControllers([loadedContent])
        await fulfillment(of: [loaded], timeout: 3)

        // Then only the loaded content owns the sheet's navigation item
        XCTAssertNil(loadingContent.navigationBar.systemNavigationItem)
        XCTAssertIdentical(loadedContent.navigationBar.systemNavigationItem, sheet.navigationItem)

        let dismissed = expectation(description: "Loaded sheet dismissed")
        presenter.dismiss(animated: false) { dismissed.fulfill() }
        await fulfillment(of: [dismissed], timeout: 3)
    }

    @MainActor
    func testNativeSheetUsesItsOwnCornerRadius() throws {
        // Given a different legacy sheet's global appearance
        let previousAppearance = BottomSheetTransitioningDelegate.appearance
        defer { BottomSheetTransitioningDelegate.appearance = previousAppearance }
        BottomSheetTransitioningDelegate.appearance.sheetCornerRadius = 48
        var presentedViewController: UIViewController?
        let presenter = PresentationCapturingViewController { presentedViewController = $0 }

        for radius: CGFloat in [0, 24] {
            var appearance = PaymentSheet.Appearance.default
            appearance.sheetCornerRadius = radius
            let sheet = NativeSheetContainerViewController(
                contentViewController: NativeSheetStubContentViewController(),
                appearance: appearance,
                didCancelNative3DS2: {}
            )

            // When presenting a native sheet
            presenter.presentAsSheet(sheet)

            // Then UIKit controls Duo's corners, while other devices use this sheet's own radius
            let presentationController = try XCTUnwrap(presentedViewController?.sheetPresentationController)
            let expectedCornerRadius: CGFloat? = SheetImplementationResolver.isRequiredForDevice ? nil : radius
            XCTAssertEqual(presentationController.preferredCornerRadius, expectedCornerRadius)
        }
    }

    @MainActor
    func testNativeSheetUsesOverriddenCornerRadius() throws {
        let sheet = LinkCornerRadiusSheetViewController(
            contentViewController: NativeSheetStubContentViewController(),
            appearance: .default,
            didCancelNative3DS2: {}
        )

        var presentedViewController: UIViewController?
        PresentationCapturingViewController { presentedViewController = $0 }.presentAsSheet(sheet)

        let expectedCornerRadius: CGFloat? = SheetImplementationResolver.isRequiredForDevice ? nil : LinkUI.largeCornerRadius
        XCTAssertEqual(try XCTUnwrap(presentedViewController?.sheetPresentationController).preferredCornerRadius, expectedCornerRadius)
    }

    @MainActor
    func testContentDetentMeasuresSystemNavigationBar() throws {
        guard #available(iOS 16.0, *) else { throw XCTSkip("Content-sized detents are used on iOS 16 and later.") }
        // A taller legacy bar must not affect sizing once UIKit owns the navigation bar.
        let initialContent = MeasuredSheetContentViewController(contentHeight: 200, navigationBarHeight: 70)
        let sheet = NativeSheetContainerViewController(
            contentViewController: initialContent,
            appearance: .default,
            didCancelNative3DS2: {}
        )
        let navigationController = UINavigationController(rootViewController: sheet)
        navigationController.view.frame = CGRect(x: 0, y: 0, width: 375, height: 800)
        sheet.prepareForPresentation(in: 375)
        let context = SheetDetentResolutionContext()
        let navigationBarHeight = navigationController.navigationBar.sizeThatFits(CGSize(width: 375, height: 0)).height

        XCTAssertEqual(try XCTUnwrap(sheet.contentSizedDetent.resolvedValue(in: context)), 200 + navigationBarHeight, accuracy: 0.5)

        // When moving to content with a different custom bar, only the UIKit bar contributes height
        sheet.pushContentViewController(MeasuredSheetContentViewController(contentHeight: 300, navigationBarHeight: 90))
        sheet.view.layoutIfNeeded()

        XCTAssertEqual(try XCTUnwrap(sheet.contentSizedDetent.resolvedValue(in: context)), 300 + navigationBarHeight, accuracy: 0.5)
        XCTAssertNil(initialContent.navigationBar.systemNavigationItem)
    }

    @MainActor
    func testNativeGlassContentScrollsBehindNavigationBarWithDefaultAppearance() throws {
        guard #available(iOS 26.0, *), LiquidGlassDetector.isEnabledInMerchantApp else {
            throw XCTSkip("The merchant app must enable Liquid Glass.")
        }
        // Given a glass-enabled app whose payment form still uses the default plain appearance
        let appearance = PaymentSheet.Appearance.default
        let initialContent = MeasuredSheetContentViewController(contentHeight: 1000, navigationBarHeight: 90, appearance: appearance)
        let sheet = NativeSheetContainerViewController(
            contentViewController: initialContent,
            appearance: appearance,
            didCancelNative3DS2: {}
        )
        let navigationController = UINavigationController(rootViewController: sheet)
        navigationController.view.frame = CGRect(x: 0, y: 0, width: 375, height: 800)
        navigationController.view.layoutIfNeeded()
        sheet.prepareForPresentation(in: 375)

        // Then the scroll surface covers the header, while its inset keeps content below the controls at rest
        XCTAssertGreaterThan(sheet.view.safeAreaInsets.top, 0)
        XCTAssertEqual(sheet.scrollView.frame.minY, sheet.view.bounds.minY, accuracy: 0.5)
        XCTAssertEqual(initialContent.view.convert(.zero, to: sheet.view).y, sheet.view.safeAreaLayoutGuide.layoutFrame.minY, accuracy: 0.5)

        // When scrolling, the content moves behind the header and restoring the top respects its inset
        sheet.scrollView.setContentOffset(.zero, animated: false)
        XCTAssertLessThan(initialContent.view.convert(.zero, to: sheet.view).y, sheet.view.safeAreaLayoutGuide.layoutFrame.minY)
        sheet.contentOffsetPercentage = 1
        XCTAssertEqual(initialContent.view.convert(initialContent.view.bounds, to: sheet.view).maxY, sheet.scrollView.frame.maxY, accuracy: 0.5)
        sheet.contentOffsetPercentage = 0
        XCTAssertEqual(initialContent.view.convert(.zero, to: sheet.view).y, sheet.view.safeAreaLayoutGuide.layoutFrame.minY, accuracy: 0.5)

        // When replacing the content, the new form starts below the same native controls
        let replacement = MeasuredSheetContentViewController(contentHeight: 200, navigationBarHeight: 110, appearance: appearance)
        sheet.pushContentViewController(replacement)
        sheet.view.layoutIfNeeded()

        XCTAssertEqual(replacement.view.convert(.zero, to: sheet.view).y, sheet.view.safeAreaLayoutGuide.layoutFrame.minY, accuracy: 0.5)
        let navigationBarHeight = navigationController.navigationBar.sizeThatFits(CGSize(width: 375, height: 0)).height
        XCTAssertEqual(try XCTUnwrap(sheet.contentSizedDetent.resolvedValue(in: SheetDetentResolutionContext())), 200 + navigationBarHeight, accuracy: 0.5)
    }

    @MainActor
    func testNativeSolidNavigationBarShowsShadowOnlyAfterScrolling() throws {
        guard !LiquidGlassDetector.isEnabledInMerchantApp else { throw XCTSkip("The merchant app must use compatibility styling.") }
        // Given a native sheet with enough content to scroll
        let sheet = NativeSheetContainerViewController(
            contentViewController: MeasuredSheetContentViewController(contentHeight: 1000),
            appearance: .default,
            didCancelNative3DS2: {}
        )
        var presentedViewController: UIViewController?
        PresentationCapturingViewController { presentedViewController = $0 }.presentAsSheet(sheet)
        let navigationController = try XCTUnwrap(presentedViewController as? UINavigationController)
        navigationController.view.frame = CGRect(x: 0, y: 0, width: 375, height: 800)
        navigationController.view.layoutIfNeeded()
        sheet.view.layoutIfNeeded()
        let navigationBar = navigationController.navigationBar

        // Then the solid header has no separator or shadow at rest
        XCTAssertEqual(navigationBar.standardAppearance.backgroundColor, sheet.appearance.colors.background)
        // UIKit can represent a disabled separator with nil or a transparent color.
        XCTAssertEqual(navigationBar.standardAppearance.shadowColor?.cgColor.alpha ?? 0, 0)
        XCTAssertEqual(navigationBar.layer.shadowOpacity, 0)

        // When scrolling away from the top, a soft shadow appears and disappears when returning
        sheet.scrollView.setContentOffset(CGPoint(x: 0, y: 40), animated: false)
        XCTAssertGreaterThan(navigationBar.layer.shadowOpacity, 0)
        sheet.scrollView.setContentOffset(.zero, animated: false)
        XCTAssertEqual(navigationBar.layer.shadowOpacity, 0)
    }

    @MainActor
    func testEarlyContentUpdatesWaitForPresentationAndCoalesce() async throws {
        let initialContent = MeasuredSheetContentViewController()
        let skippedContent = MeasuredSheetContentViewController()
        let finalContent = MeasuredSheetContentViewController()
        let sheet = NativeSheetContainerViewController(
            contentViewController: initialContent,
            appearance: .default,
            didCancelNative3DS2: {}
        )
        let presenter = UIViewController()
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = presenter
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let presented = expectation(description: "Native sheet presentation completed")
        let updated = expectation(description: "Final content appeared once")
        updated.assertForOverFulfill = true
        var presentationCompleted = false
        finalContent.onDidAppear = {
            XCTAssertTrue(presentationCompleted)
            updated.fulfill()
        }

        // When loading changes the content twice during a real UIKit presentation
        presenter.presentAsSheet(sheet) {
            presentationCompleted = true
            presented.fulfill()
        }
        XCTAssertTrue(sheet.rootParent.isBeingPresented)
        sheet.setViewControllers([skippedContent])
        sheet.setViewControllers([finalContent])

        // Then the appearing child remains attached until UIKit has finished its transition
        XCTAssertIdentical(initialContent.parent, sheet)
        XCTAssertNil(skippedContent.parent)
        XCTAssertNil(finalContent.parent)
        await fulfillment(of: [presented, updated], timeout: 3)
        XCTAssertEqual(initialContent.didAppearCount, 1)
        XCTAssertEqual(skippedContent.didAppearCount, 0)
        XCTAssertEqual(finalContent.didAppearCount, 1)
        XCTAssertNil(initialContent.parent)
        XCTAssertIdentical(finalContent.parent, sheet)
    }

    @MainActor
    func testEarlyPushThenPopCompletesWithoutChangingVisibleContent() async {
        let initialContent = MeasuredSheetContentViewController()
        let skippedContent = MeasuredSheetContentViewController()
        let sheet = NativeSheetContainerViewController(
            contentViewController: initialContent,
            appearance: .default,
            didCancelNative3DS2: {}
        )
        let presenter = UIViewController()
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = presenter
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let popped = expectation(description: "Pending pop completed exactly once")
        popped.assertForOverFulfill = true
        var presentationCompleted = false

        presenter.presentAsSheet(sheet) { presentationCompleted = true }
        sheet.pushContentViewController(skippedContent)
        XCTAssertIdentical(sheet.popContentViewController {
            XCTAssertTrue(presentationCompleted)
            popped.fulfill()
        }, skippedContent)

        await fulfillment(of: [popped], timeout: 3)
        XCTAssertEqual(initialContent.didAppearCount, 1)
        XCTAssertEqual(skippedContent.didAppearCount, 0)
        XCTAssertIdentical(initialContent.parent, sheet)
        XCTAssertNil(skippedContent.parent)
    }

    @MainActor
    func testEarlyPopKeepsAppearingChildAttachedUntilPresentationCompletes() async {
        let previousContent = MeasuredSheetContentViewController()
        let initialContent = MeasuredSheetContentViewController()
        let sheet = NativeSheetContainerViewController(
            contentViewController: previousContent,
            appearance: .default,
            didCancelNative3DS2: {}
        )
        sheet.pushContentViewController(initialContent)
        let presenter = UIViewController()
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = presenter
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let popped = expectation(description: "Pop after native presentation")

        presenter.presentAsSheet(sheet)
        XCTAssertTrue(sheet.rootParent.isBeingPresented)
        _ = sheet.popContentViewController { popped.fulfill() }

        XCTAssertIdentical(initialContent.parent, sheet)
        await fulfillment(of: [popped], timeout: 3)
        XCTAssertNil(initialContent.parent)
        XCTAssertIdentical(previousContent.parent, sheet)
    }

    @MainActor
    func testPopReusesContainedContentViewController() async {
        // Given
        let initialContent = NativeSheetStubContentViewController()
        let pushedContent = NativeSheetStubContentViewController()
        let sheet = NativeSheetContainerViewController(
            contentViewController: initialContent,
            appearance: .default,
            didCancelNative3DS2: {}
        )
        sheet.pushContentViewController(pushedContent)
        XCTAssertIdentical(initialContent.parent, sheet)
        XCTAssertIdentical(pushedContent.parent, sheet)
        var completionCount = 0
        let popped = expectation(description: "Pop completed")

        // When
        let poppedContent = sheet.popContentViewController {
            completionCount += 1
            popped.fulfill()
        }
        // Content replacement completes after its fade animation, including when prepared offscreen.
        await fulfillment(of: [popped], timeout: 3)

        // Then the retained controller is restored and the popped controller is detached
        XCTAssertIdentical(poppedContent, pushedContent)
        XCTAssertNil(pushedContent.parent)
        XCTAssertIdentical(initialContent.parent, sheet)
        XCTAssertEqual(sheet.children.count, 1)
        XCTAssertEqual(completionCount, 1)
    }

    @MainActor
    func testNativeSheetIgnoresInteractiveDismissalAttempts() throws {
        // Given
        let contentViewController = NativeSheetStubContentViewController()
        let sheetViewController = NativeSheetContainerViewController(
            contentViewController: contentViewController,
            appearance: .default,
            didCancelNative3DS2: {}
        )
        var presentedViewController: UIViewController?
        PresentationCapturingViewController { presentedViewController = $0 }.presentAsSheet(sheetViewController)
        let presentationController = try XCTUnwrap(presentedViewController?.presentationController)
        let delegate = try XCTUnwrap(presentationController.delegate)

        // When UIKit requests interactive dismissal
        let shouldDismiss = delegate.presentationControllerShouldDismiss?(presentationController)

        // Then the sheet stays open without forwarding dismissal to its content
        XCTAssertEqual(shouldDismiss, false)
        XCTAssertEqual(contentViewController.dismissalAttemptCount, 0)

        // When UIKit reports a blocked swipe or outside-tap dismissal attempt
        delegate.presentationControllerDidAttemptToDismiss?(presentationController)

        // Then the content still receives no dismissal request
        XCTAssertEqual(contentViewController.dismissalAttemptCount, 0)
    }

    @MainActor
    func testSwitchingNestedContentInvalidatesContentDetent() {
        // Given
        let contentViewController = NativeSheetStubContentViewController()
        let sheetViewController = DetentInvalidationSpyViewController(
            contentViewController: contentViewController,
            appearance: .default,
            didCancelNative3DS2: {}
        )
        let containerView = DynamicHeightContainerView()
        contentViewController.view.addSubview(containerView)
        contentViewController.add(
            childViewController: UIViewController(),
            containerView: containerView
        )

        // When
        contentViewController.switchContentIfNecessary(
            to: UIViewController(),
            containerView: containerView
        )

        // Then
        XCTAssertEqual(sheetViewController.invalidationCount, 1)
    }

    @MainActor
    func testSelectingPromotionRowResizesNativeSheet() async throws {
        // Given a list whose promotion wraps even at the Duo sheet's wider content width
        let content = NativeSheetStubContentViewController()
        let delegate = VerticalPaymentMethodListDelegateStub()
        let list = VerticalPaymentMethodListViewController(
            initialSelection: .applePay,
            savedPaymentMethods: [],
            paymentMethodTypes: [.stripe(.card), .stripe(.affirm)],
            shouldShowApplePay: true,
            shouldShowLink: false,
            savedPaymentMethodAccessoryType: nil,
            overrideHeaderView: nil,
            appearance: .default,
            currency: "usd",
            amount: 1_000,
            incentive: nil,
            paymentMethodMessagingPromotionsHelper: ._testValueInTreatment(
                promotionText: String(repeating: "Pay in 4 interest-free payments of $12.50. ", count: 4)
            ),
            delegate: delegate
        )
        content.addChild(list)
        content.view.addAndPinSubview(list.view)
        list.didMove(toParent: content)
        let (window, sheet) = try await presentContentSizedSheet(content: content)
        defer { window.rootViewController?.dismiss(animated: false); window.isHidden = true }
        let initialHeight = sheet.view.bounds.height
        let initialContentHeight = NativeSheetLayoutTestHelper.fittedHeight(of: content.view, in: sheet)
        let affirm = try XCTUnwrap(list.rowButtons.first { $0.type == .new(paymentMethodType: .stripe(.affirm)) })
        let applePay = try XCTUnwrap(list.rowButtons.first { $0.type == .applePay })

        // When selecting the row shows the promotion through the actual selection entry point
        list.didTap(rowButton: affirm, selection: affirm.type)
        try await NativeSheetLayoutTestHelper.waitForContentToFit(in: sheet, content: content.view, minimumContentHeight: initialContentHeight + 1)

        // Then the sheet grows by the promotion's measured content-height increase
        let promotionHeight = NativeSheetLayoutTestHelper.fittedHeight(of: content.view, in: sheet) - initialContentHeight
        XCTAssertEqual(sheet.view.bounds.height - initialHeight, promotionHeight, accuracy: 1)

        // When selecting Apple Pay hides the promotion
        list.didTap(rowButton: applePay, selection: applePay.type)
        try await NativeSheetLayoutTestHelper.waitForContentToFit(in: sheet, content: content.view, expectedContentHeight: initialContentHeight)

        // Then the sheet returns to its original height
        XCTAssertEqual(sheet.view.bounds.height, initialHeight, accuracy: 1)
    }

    @MainActor
    func testCardScannerResizesNativeSheetOnOpenAndClose() async throws {
        // Given an embedded card scanner that starts collapsed
        let content = NativeSheetStubContentViewController()
        let cardSection = UIView()
        cardSection.heightAnchor.constraint(equalToConstant: 100).isActive = true
        let delegate = CardSectionDelegateStub()
        let scanner = CardSectionWithScannerView(
            cardSectionView: cardSection,
            opensCardScannerAutomatically: false,
            delegate: delegate,
            analyticsHelper: nil
        )
        // Keep this content below the height cap even when the sheet has a wide layout.
        scanner.translatesAutoresizingMaskIntoConstraints = false
        content.view.addSubview(scanner)
        let scannerWidth = scanner.widthAnchor.constraint(equalToConstant: 320)
        scannerWidth.priority = .defaultHigh
        NSLayoutConstraint.activate([
            scanner.topAnchor.constraint(equalTo: content.view.topAnchor),
            scanner.bottomAnchor.constraint(equalTo: content.view.bottomAnchor),
            scanner.centerXAnchor.constraint(equalTo: content.view.centerXAnchor),
            scanner.widthAnchor.constraint(lessThanOrEqualTo: content.view.widthAnchor),
            scannerWidth,
        ])
        let (window, sheet) = try await presentContentSizedSheet(content: content)
        defer { window.rootViewController?.dismiss(animated: false); window.isHidden = true }
        let initialHeight = sheet.view.bounds.height
        let initialContentHeight = NativeSheetLayoutTestHelper.fittedHeight(of: content.view, in: sheet)

        // When opening the scanner through its actual entry point
        scanner.didTapCardScanButton()
        try await NativeSheetLayoutTestHelper.waitForContentToFit(in: sheet, content: content.view, minimumContentHeight: initialContentHeight + 1)

        // Then the sheet grows by the scanner's measured content-height increase
        XCTAssertFalse(scanner.cardScanningView.isHidden)
        let scannerHeight = NativeSheetLayoutTestHelper.fittedHeight(of: content.view, in: sheet) - initialContentHeight
        XCTAssertEqual(sheet.view.bounds.height - initialHeight, scannerHeight, accuracy: 1)

        // When closing the scanner without scanning a card
        scanner.cardScanningViewShouldClose(scanner.cardScanningView, cardParams: nil)
        try await NativeSheetLayoutTestHelper.waitForContentToFit(in: sheet, content: content.view, expectedContentHeight: initialContentHeight)

        // Then the sheet returns to its original height
        XCTAssertTrue(scanner.cardScanningView.isHidden)
        XCTAssertEqual(sheet.view.bounds.height, initialHeight, accuracy: 1)
    }

    @MainActor
    private func presentContentSizedSheet(content: BottomSheetContentViewController) async throws -> (UIWindow, NativeSheetContainerViewController) {
        guard #available(iOS 16.0, *) else { throw XCTSkip("Content-sized detents require iOS 16.") }
        let sheet = NativeSheetContainerViewController(
            contentViewController: content,
            appearance: .default,
            didCancelNative3DS2: {}
        )
        // A cold test-host launch may still be connecting its window scene.
        let sceneConnected = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            UIApplication.shared.connectedScenes.contains { $0 is UIWindowScene }
        }, object: nil)
        await fulfillment(of: [sceneConnected], timeout: 5)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let presenter = UIViewController()
        let window = UIWindow(windowScene: scene)
        window.frame = scene.coordinateSpace.bounds
        window.rootViewController = presenter
        window.makeKeyAndVisible()
        let presented = expectation(description: "Content-sized native sheet presented")
        presenter.presentAsSheet(sheet) { presented.fulfill() }
        await fulfillment(of: [presented], timeout: 3)
        try await NativeSheetLayoutTestHelper.waitForContentToFit(in: sheet, content: content.view)
        return (window, sheet)
    }

    @MainActor
    func testNativeSheetDoesNotAddBottomSafeAreaPadding() async throws {
        guard #available(iOS 16.0, *) else { throw XCTSkip("Content-sized detents require iOS 16.") }
        // Given content whose existing bottom padding is included in its natural height
        let content = MeasuredSheetContentViewController(contentHeight: 200)
        let sheet = NativeSheetContainerViewController(
            contentViewController: content,
            appearance: .default,
            didCancelNative3DS2: {}
        )
        let presenter = UIViewController()
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = presenter
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let presented = expectation(description: "Content-sized native sheet presented")

        // When UIKit presents the sheet on a device with a home indicator
        presenter.presentAsSheet(sheet) { presented.fulfill() }
        await fulfillment(of: [presented], timeout: 3)
        sheet.view.layoutIfNeeded()

        // Then the content reaches the sheet's bottom, as it does in the legacy container
        XCTAssertEqual(sheet.scrollView.frame.maxY, sheet.view.bounds.maxY, accuracy: 0.5)
        let contentFrame = content.view.convert(content.view.bounds, to: sheet.view)
        XCTAssertEqual(contentFrame.maxY, sheet.view.bounds.maxY, accuracy: 0.5)
        XCTAssertEqual(sheet.scrollView.bounds.height - sheet.scrollView.adjustedContentInset.top, 200, accuracy: 0.5)
        let dismissed = expectation(description: "Native sheet dismissed")
        presenter.dismiss(animated: false) { dismissed.fulfill() }
        await fulfillment(of: [dismissed], timeout: 3)
    }

    @MainActor
    func testPinnedFooterRidesOnTheScrollViewAndInsetsContent() throws {
        // Given content that pins a footer, then content that doesn't
        let pinning = PinnedFooterStubContentViewController()
        let sheet = NativeSheetContainerViewController(
            contentViewController: pinning,
            appearance: .default,
            didCancelNative3DS2: {}
        )
        let navigationController = UINavigationController(rootViewController: sheet)
        navigationController.view.frame = CGRect(x: 0, y: 0, width: 375, height: 800)
        navigationController.view.layoutIfNeeded()
        sheet.view.layoutIfNeeded()

        // Then the footer leaves the content view, sits on the scroll view's bottom edge, and insets the content by its height
        // The footer sits in a row with the keyboard's Done button, inside the footer container.
        let footerContainer = try XCTUnwrap(pinning.footer.superview?.superview)
        XCTAssertFalse(pinning.footer.isDescendant(of: pinning.view))
        XCTAssertFalse(footerContainer.isDescendant(of: sheet.scrollView))
        XCTAssertEqual(footerContainer.frame.maxY, sheet.scrollView.frame.maxY, accuracy: 0.5)
        XCTAssertGreaterThan(footerContainer.bounds.height, 44)
        XCTAssertEqual(sheet.scrollView.contentInset.bottom, footerContainer.bounds.height, accuracy: 0.5)

        // When switching to content without a footer, the footer empties and the inset goes away
        sheet.pushContentViewController(NativeSheetStubContentViewController())
        sheet.view.layoutIfNeeded()
        XCTAssertNil(pinning.footer.superview)
        XCTAssertTrue(footerContainer.subviews.isEmpty)
        XCTAssertEqual(sheet.scrollView.contentInset.bottom, 0)
    }

    func testScrollViewAvoidsOnlyVisibleKeyboardArea() throws {
        // Given
        let sheetViewController = NativeSheetContainerViewController(
            contentViewController: NativeSheetStubContentViewController(),
            appearance: .default,
            didCancelNative3DS2: {}
        )

        // When
        sheetViewController.loadViewIfNeeded()

        // Then
        let keyboardAvoidanceConstraint = try XCTUnwrap(sheetViewController.view.constraints.first {
            $0.firstItem === sheetViewController.scrollView
                && $0.firstAttribute == .bottom
                && $0.secondItem === sheetViewController.view.keyboardLayoutGuide
                && $0.secondAttribute == .top
        })
        XCTAssertEqual(keyboardAvoidanceConstraint.priority, .defaultLow)
    }
}

// Captures presentation configuration without starting a UIKit transition.
private final class PresentationCapturingViewController: UIViewController {

    private let presentationHandler: (UIViewController) -> Void

    init(presentationHandler: @escaping (UIViewController) -> Void) {
        self.presentationHandler = presentationHandler
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func present(
        _ viewControllerToPresent: UIViewController,
        animated flag: Bool,
        completion: (() -> Void)? = nil
    ) {
        presentationHandler(viewControllerToPresent)
        completion?()
    }
}

private final class NativeSheetStubContentViewController: UIViewController, BottomSheetContentViewController {

    lazy var navigationBar = SheetNavigationBar(appearance: .default)
    let requiresFullScreen = false
    private(set) var dismissalAttemptCount = 0

    func didTapOrSwipeToDismiss() {
        dismissalAttemptCount += 1
    }
}

/// Stands in for the 3DS2 challenge: it asks for the full screen and hosts a view pinned to its own edges,
/// so it reports no height to fit.
private final class FullScreenSheetContentViewController: UIViewController, BottomSheetContentViewController {

    lazy var navigationBar = SheetNavigationBar(appearance: .default)
    let requiresFullScreen = true

    override func viewDidLoad() {
        super.viewDidLoad()
        view.addAndPinSubview(UIView())
    }

    func didTapOrSwipeToDismiss() {}
}

private final class PinnedFooterStubContentViewController: UIViewController, BottomSheetContentViewController {

    lazy var navigationBar = SheetNavigationBar(appearance: .default)
    let requiresFullScreen = false
    let footer: UIView = {
        let footer = UIView()
        footer.heightAnchor.constraint(equalToConstant: 44).isActive = true
        return footer
    }()
    var pinnedFooterView: UIView? { footer }

    override func viewDidLoad() {
        super.viewDidLoad()
        let content = UIView()
        content.heightAnchor.constraint(equalToConstant: 300).isActive = true
        view.addAndPinSubview(content)
    }

    func didTapOrSwipeToDismiss() {}
}

private final class DetentInvalidationSpyViewController: NativeSheetContainerViewController {

    private(set) var invalidationCount = 0

    override func invalidateContentDetent() {
        invalidationCount += 1
    }
}

private final class LinkCornerRadiusSheetViewController: NativeSheetContainerViewController {

    override var sheetCornerRadius: CGFloat? {
        LinkUI.largeCornerRadius
    }
}

private final class MeasuredSheetContentViewController: UIViewController, BottomSheetContentViewController {

    let navigationBar: SheetNavigationBar
    let requiresFullScreen = false
    private let contentHeight: CGFloat
    private(set) var didAppearCount = 0
    var onDidAppear: (() -> Void)?

    init(contentHeight: CGFloat = 200, navigationBarHeight: CGFloat = 52, appearance: PaymentSheet.Appearance = .default) {
        self.contentHeight = contentHeight
        navigationBar = FixedHeightSheetNavigationBar(height: navigationBarHeight, appearance: appearance)
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.heightAnchor.constraint(equalToConstant: contentHeight).isActive = true
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        didAppearCount += 1
        onDidAppear?()
    }

    func didTapOrSwipeToDismiss() {}
}

private final class FixedHeightSheetNavigationBar: SheetNavigationBar {

    private let height: CGFloat

    init(height: CGFloat, appearance: PaymentSheet.Appearance) {
        self.height = height
        super.init(appearance: appearance)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: height)
    }
}

@available(iOS 16.0, *)
private final class SheetDetentResolutionContext: NSObject, UISheetPresentationControllerDetentResolutionContext {

    let containerTraitCollection = UITraitCollection()
    let maximumDetentValue: CGFloat = 1000
}

private final class VerticalPaymentMethodListDelegateStub: VerticalPaymentMethodListViewControllerDelegate {

    func willDisplayForm(_ rowButtonType: RowButtonType) -> Bool {
        return false
    }

    func didTapPaymentMethod(_ selection: RowButtonType) {}

    func didTapSavedPaymentMethodAccessoryButton() {}
}

private final class CardSectionDelegateStub: CardSectionWithScannerViewDelegate {

    func didScanCard(cardParams: STPPaymentMethodCardParams) {}
}

// Shared by the native-sheet and Link-wallet resize tests.
@MainActor
enum NativeSheetLayoutTestHelper {

    static func fittedHeight(of content: UIView, in sheet: NativeSheetContainerViewController) -> CGFloat {
        // Measure the content subtree without requesting layout or detent invalidation on its parent.
        content.systemLayoutSizeFitting(
            CGSize(width: sheet.scrollView.bounds.width, height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel
        ).height
    }

    static func viewportHeight(in sheet: NativeSheetContainerViewController) -> CGFloat {
        sheet.scrollView.bounds.height - sheet.scrollView.adjustedContentInset.top - sheet.scrollView.adjustedContentInset.bottom
    }

    static func waitForContentToFit(
        in sheet: NativeSheetContainerViewController,
        content: UIView,
        expectedContentHeight: CGFloat? = nil,
        minimumContentHeight: CGFloat? = nil,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async throws {
        let expectedHeightDescription = expectedContentHeight.map { "\($0)" }
            ?? minimumContentHeight.map { "greater than \($0)" }
            ?? "the fitted content height"
        try await waitForLayout(of: sheet, expected: "content height \(expectedHeightDescription), with a matching viewport", content: content, file: file, line: line) {
            let naturalHeight = fittedHeight(of: content, in: sheet)
            return naturalHeight > 0
                && (expectedContentHeight.map { abs(naturalHeight - $0) < 1 } ?? true)
                && (minimumContentHeight.map { naturalHeight > $0 } ?? true)
                && abs(sheet.scrollView.contentSize.height - naturalHeight) < 1
                && abs(viewportHeight(in: sheet) - naturalHeight) < 1
                && abs(sheet.scrollView.frame.maxY - sheet.view.bounds.maxY) < 1
        }
    }

    static func waitForLayout(
        of sheet: NativeSheetContainerViewController,
        expected: String,
        content: UIView? = nil,
        file: StaticString = #filePath,
        line: UInt = #line,
        condition: () -> Bool
    ) async throws {
        let deadline = Date().addingTimeInterval(3)
        var settledSince: Date?
        while Date() < deadline {
            // Model frames can reach their targets before UIKit finishes displaying the animation.
            let displayedFramesMatch = [sheet.rootParent.view!, sheet.view!, sheet.scrollView].allSatisfy { view in
                let displayedFrame = view.layer.presentation()?.frame ?? view.layer.frame
                let targetFrame = view.layer.frame
                return abs(displayedFrame.minX - targetFrame.minX) < 0.5
                    && abs(displayedFrame.minY - targetFrame.minY) < 0.5
                    && abs(displayedFrame.width - targetFrame.width) < 0.5
                    && abs(displayedFrame.height - targetFrame.height) < 0.5
            }
            if sheet.view.window != nil, !sheet.rootParent.isBeingPresented, displayedFramesMatch, condition() {
                if let settledSince, Date().timeIntervalSince(settledSince) >= 0.1 {
                    return
                }
                if settledSince == nil {
                    settledSince = Date()
                }
            } else {
                settledSince = nil
            }
            try await Task.sleep(nanoseconds: 20_000_000)
        }

        let fittedHeightDescription = content.map { String(describing: fittedHeight(of: $0, in: sheet)) } ?? "not measured"
        XCTFail(
            "Timed out waiting for \(expected). Sheet height: \(sheet.view.bounds.height); viewport height: \(viewportHeight(in: sheet)); content height: \(sheet.scrollView.contentSize.height); fitted height: \(fittedHeightDescription); displayed sheet frame: \(String(describing: sheet.rootParent.view.layer.presentation()?.frame)).",
            file: file,
            line: line
        )
    }
}
#endif
