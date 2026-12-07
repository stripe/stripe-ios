//
//  LogInSignUpView.swift
//  CryptoOnramp Example
//
//  Created by Michael Liberatore on 10/20/25.
//

import SwiftUI

@_spi(CryptoOnrampAlpha)
import StripeCryptoOnramp

/// The first screen in the example app flow, where the user enters their email to continue with Link.
struct LogInSignUpView: View {

    /// The coordinator used for Link authentication.
    let coordinator: CryptoOnrampCoordinator?

    /// The flow coordinator used to advance to the next steps after authentication.
    let flowCoordinator: CryptoOnrampFlowCoordinator

    /// Whether livemode is enabled.
    let livemode: Bool

    /// Whether to use level 0 KYC collection mode from the KYC info screen.
    let isL0KYCModeEnabled: Bool

    /// Specifies an alert originating from this view to display by the parent.
    @Binding var alert: Alert?

    @Environment(\.isLoading) private var isLoading

    @State private var email: String = ""
    @FocusState private var isEmailFieldFocused: Bool

    private var normalizedEmail: String {
        email.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isContinueDisabled: Bool {
        isLoading.wrappedValue || normalizedEmail.isEmpty || coordinator == nil
    }

    private var kycInfoCollectionMode: KYCInfoView.CollectionMode {
        isL0KYCModeEnabled ? .kycLevel0 : .original
    }

    // MARK: - View

    var body: some View {
        FoldAvoidingScrollView(alignment: .bottom, prefersLargerRegion: true) { availableHeight in
            let isCompact = availableHeight < LayoutConstants.contentMaxWidth

            VStack(spacing: 0) {
                Spacer(minLength: 0)
                    .frame(maxHeight: isCompact ? nil : availableHeight / 4)

                VStack(spacing: isCompact ? 12 : 20) {
                    Image(systemName: "person.circle")
                        .font(.system(size: 60))
                        .foregroundColor(Color.accentColor)

                    FormField("Email") {
                        TextField("Enter email address", text: $email)
                            .font(.title3)
                            .textFieldStyle(RoundedBorderTextFieldStyle())
                            .keyboardType(.emailAddress)
                            .autocapitalization(.none)
                            .disableAutocorrection(true)
                            .focused($isEmailFieldFocused)
                            .submitLabel(.go)
                            .onSubmit { continueWithLink() }
                    }
                }

                Spacer(minLength: isCompact ? 12 : 24)

                Button("Continue") {
                    continueWithLink()
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(isContinueDisabled)
                .opacity(isContinueDisabled ? 0.5 : 1)
            }
            .padding(.vertical, isCompact ? 12 : 16)
            .horizontallyCenteredContent()
            .padding(.horizontal)
        }
    }

    // MARK: - Actions

    private func continueWithLink() {
        guard let coordinator, !isContinueDisabled else { return }

        let email = normalizedEmail
        isEmailFieldFocused = false
        isLoading.wrappedValue = true
        Task { @MainActor in
            defer { isLoading.wrappedValue = false }

            do {
                guard try await coordinator.hasLinkAccount(with: email) else {
                    flowCoordinator.startForNewUser(email: email, kycInfoCollectionMode: kycInfoCollectionMode)
                    return
                }

                guard let navController = UIApplication.shared.findTopNavigationController() else {
                    alert = Alert(title: "Error", message: "Unable to find view controller to present from.")
                    return
                }

                switch try await coordinator.authorize(email: email, livemode: livemode, from: navController) {
                case .consented:
                    flowCoordinator.startForExistingUser(
                        kycInfoCollectionMode: kycInfoCollectionMode,
                        coordinator: coordinator
                    )
                case .denied:
                    alert = Alert(title: "Authorization Denied", message: "Authorization was denied.")
                case .canceled:
                    break
                @unknown default:
                    break
                }
            } catch {
                alert = Alert(title: "Error", message: error.localizedDescription)
            }
        }
    }
}

#Preview {
    PreviewWrapperView { coordinator in
        LogInSignUpView(
            coordinator: coordinator,
            flowCoordinator: .init(),
            livemode: false,
            isL0KYCModeEnabled: false,
            alert: .constant(nil)
        )
    }
}
