//
//  UIView+VoiceOver.swift
//  StripeIdentity
//

@_spi(InternalOnlyAPI) import StripeUICore
import UIKit

enum VoiceOver {
    /// Tests replace this, because UIKit gives no access to the notifications that were posted.
    static var post: (UIAccessibility.Notification, Any?) -> Void = UIAccessibility.post
    private static var timer: Timer?

    /// Moves the focus to the first element of the view.
    static func focus(_ view: UIView, notification: UIAccessibility.Notification = .layoutChanged) {
        schedule(notification, for: view)
        timer?.fire()
    }

    /// Posts after half a second. If a sheet, an alert or another screen covers the view, this waits
    /// until the view is in front again. Then a text gets the focus. A new call replaces one that still waits.
    fileprivate static func schedule(
        _ notification: UIAccessibility.Notification,
        text: String? = nil,
        for view: UIView
    ) {
        timer?.invalidate()
        let start = Date()
        var wasCovered = false
        timer = .scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak view] timer in
            if let view {
                guard let front = view.window?.findTopMostPresentedViewController()?.view,
                    view.isDescendant(of: front)
                else {
                    wasCovered = true
                    // The flow is closed. A picker or a transition takes the view out of the window for a shorter time.
                    if view.window == nil, start.timeIntervalSinceNow < -2 { timer.invalidate() }
                    return
                }
                if wasCovered, text != nil {
                    // VoiceOver moves its focus when a sheet closes, and that cuts an announcement
                    post(.layoutChanged, view)
                } else {
                    post(notification, text ?? view)
                }
            }
            timer.invalidate()
        }
    }
}

extension UIView {
    /// Sets the accessibility label. If it replaces a different label, VoiceOver speaks it,
    /// also when the focus is on another element.
    func setAccessibilityLabelAnnouncingChange(_ newLabel: String) {
        let oldLabel = accessibilityLabel
        accessibilityLabel = newLabel
        guard oldLabel != nil, oldLabel != newLabel else { return }
        // An announcement cuts the one before it, so camera guidance must be stable first
        VoiceOver.schedule(.announcement, text: newLabel, for: self)
    }
}
