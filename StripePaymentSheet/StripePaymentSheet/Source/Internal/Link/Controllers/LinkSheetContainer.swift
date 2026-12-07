//
//  LinkSheetContainer.swift
//  StripePaymentSheet
//
//  Created by George Birch on 9/30/26.
//  Copyright © 2026 Stripe, Inc. All rights reserved.
//

import UIKit

final class LinkBottomSheetViewController: BottomSheetViewController {

    override var navigationBarHeight: CGFloat {
        LinkUI.navigationBarHeight
    }

    override var sheetCornerRadius: CGFloat? {
        LinkUI.largeCornerRadius
    }
}

final class LinkNativeSheetContainerViewController: NativeSheetContainerViewController {

    override var sheetCornerRadius: CGFloat? {
        LinkUI.largeCornerRadius
    }
}

enum LinkSheetContainerFactory {

    static func make(
        contentViewController: BottomSheetContentViewController,
        usesNativeSheet: Bool = false,
        didCancelNative3DS2: @escaping () -> Void = {}
    ) -> any PaymentSheetContainer {
        #if os(visionOS)
        let shouldUseNativeSheet = false
        #else
        let shouldUseNativeSheet = SheetImplementationResolver.isRequiredForDevice || usesNativeSheet
        #endif

        if shouldUseNativeSheet {
            return LinkNativeSheetContainerViewController(
                contentViewController: contentViewController,
                appearance: LinkUI.appearance,
                didCancelNative3DS2: didCancelNative3DS2
            )
        }

        let sheet = LinkBottomSheetViewController(
            contentViewController: contentViewController,
            appearance: LinkUI.appearance,
            didCancelNative3DS2: didCancelNative3DS2
        )

        // When no funding sources are eligible, Link replaces the loader before presenting the sheet.
        // During that swap, updateContent reads presentationController. UIKit can cache its default
        // controller on that first read, so set the custom style and delegate here, before the swap.
        // Our animator starts the sheet offscreen and relies on BottomSheetPresentationController's
        // constraints to bring it into view. With the default controller, only the dimmed background appears.
        if !sheet.presentsAsFormSheet {
            sheet.configureCustomTransition()
        }

        return sheet
    }
}
