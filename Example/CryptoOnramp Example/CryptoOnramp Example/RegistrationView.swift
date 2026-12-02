//
//  RegistrationView.swift
//  CryptoOnramp Example
//
//  Created by Michael Liberatore on 7/28/25.
//

import StripeCore
import SwiftUI

@_spi(CryptoOnrampAlpha)
import StripeCryptoOnramp

@_spi(InternalOnlyAPI)
import StripePaymentSheet

/// A view used to collect additional account registration information.
struct RegistrationView: View {

    /// The coordinator to use to perform registration.
    let coordinator: CryptoOnrampCoordinator

    /// The email address associated with the new account being registered.
    let email: String

    /// Whether livemode is enabled.
    let livemode: Bool

    /// Called when registration and authentication succeed.
    let onCompleted: () -> Void

    @State private var fullName: String = ""
    @State private var phoneNumber: String = ""
    @State private var country: String = "US"
    @State private var alert: Alert?
    @State private var isRegistrationComplete: Bool = false
    @State private var showUpdatePhoneNumberSheet: Bool = false
    @State private var updatePhoneNumberInput: String = ""

    @Environment(\.isLoading) private var isLoading

    @FocusState private var isFullNameFieldFocused: Bool
    @FocusState private var isPhoneNumberFieldFocused: Bool
    @FocusState private var isCountryFieldFocused: Bool

    private var isRegisterButtonDisabled: Bool {
        isLoading.wrappedValue || phoneNumber.isEmpty
    }

    private var isUpdatePhoneNumberButtonDisabled: Bool {
        isLoading.wrappedValue || !isRegistrationComplete
    }

    private var isAuthenticateButtonDisabled: Bool {
        isLoading.wrappedValue
    }

    private var isPresentingAlert: Binding<Bool> {
        Binding(get: {
            alert != nil
        }, set: { newValue in
            if !newValue {
                alert = nil
            }
        })
    }

    // MARK: - View

    var body: some View {
        FoldAvoidingScrollView(alignment: .top, avoidsHorizontalFolds: false) { _ in
            VStack(spacing: 20) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Finish setting up your new account")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                FormField("Email") {
                    Text(email)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                        .background(Color.gray.opacity(0.1))
                        .cornerRadius(8)
                        .foregroundColor(.secondary)
                }

                FormField("Full Name (optional)") {
                    TextField("Enter your full name", text: $fullName)
                        .textFieldStyle(RoundedBorderTextFieldStyle())
                        .autocapitalization(.words)
                        .focused($isFullNameFieldFocused)
                }

                FormField("Phone Number") {
                    TextField("Enter phone number (e.g., +12125551234)", text: $phoneNumber)
                        .textFieldStyle(RoundedBorderTextFieldStyle())
                        .keyboardType(.phonePad)
                        .focused($isPhoneNumberFieldFocused)
                }

                FormField("Country") {
                    TextField("Country code", text: $country)
                        .textFieldStyle(RoundedBorderTextFieldStyle())
                        .autocapitalization(.allCharacters)
                        .focused($isCountryFieldFocused)
                }

                Spacer(minLength: 0)

                if isRegistrationComplete {
                    Button("Authenticate") {
                        resetFocusState()
                        Task {
                            await verify()
                        }
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(isAuthenticateButtonDisabled)
                    .opacity(isAuthenticateButtonDisabled ? 0.5 : 1)
                } else {
                    Button("Register") {
                        resetFocusState()
                        registerUser()
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(isRegisterButtonDisabled)
                    .opacity(isRegisterButtonDisabled ? 0.5 : 1)
                }

                Button("Update Phone Number") {
                    resetFocusState()
                    updatePhoneNumberInput = phoneNumber
                    showUpdatePhoneNumberSheet = true
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(isUpdatePhoneNumberButtonDisabled)
                .opacity(isUpdatePhoneNumberButtonDisabled ? 0.5 : 1)
            }
            .horizontallyCenteredContent()
            .padding()
        }
        .navigationTitle("Registration")
        .navigationBarTitleDisplayMode(.inline)
        .alert(
            alert?.title ?? "Error",
            isPresented: isPresentingAlert,
            presenting: alert,
            actions: { _ in
                Button("OK") {}
            }, message: { alert in
                Text(alert.message)
            }
        )
        .alert("Update phone number", isPresented: $showUpdatePhoneNumberSheet) {
            TextField("New phone number", text: $updatePhoneNumberInput)
                .textContentType(.telephoneNumber)
                .keyboardType(.phonePad)
            Button("Submit") {
                updatePhoneNumber(to: updatePhoneNumberInput)
            }
            Button("Cancel", role: .cancel) {
                updatePhoneNumberInput = ""
            }
        }
    }

    private func registerUser() {
        isLoading.wrappedValue = true

        Task {
            do {
                try await coordinator.registerLinkUser(
                    email: email,
                    fullName: fullName.isEmpty ? nil : fullName,
                    phone: phoneNumber,
                    country: country
                )

                await MainActor.run {
                    isLoading.wrappedValue = false
                    isRegistrationComplete = true
                }
            } catch {
                await MainActor.run {
                    isLoading.wrappedValue = false
                    isRegistrationComplete = false
                    alert = Alert(title: "Registration failed", message: error.localizedDescription)
                }
            }
        }
    }

    @MainActor
    private func verify() async {
        isLoading.wrappedValue = true
        defer { isLoading.wrappedValue = false }

        guard let viewController = UIApplication.shared.findTopNavigationController() else {
            alert = Alert(title: "Unable to authenticate", message: "Unable to find view controller to present from.")
            return
        }

        do {
            switch try await coordinator.authorize(email: email, livemode: livemode, from: viewController) {
            case .consented:
                onCompleted()
            case .denied:
                alert = Alert(title: "Consent rejected", message: "Consent is required to continue.")
            case .canceled:
                break
            @unknown default:
                break
            }
        } catch {
            alert = Alert(title: "Authentication failed", message: error.localizedDescription)
        }
    }

    private func updatePhoneNumber(to phoneNumber: String) {
        isLoading.wrappedValue = true
        Task {
            do {
                try await coordinator.updatePhoneNumber(to: phoneNumber)
                await MainActor.run {
                    isLoading.wrappedValue = false
                    updatePhoneNumberInput = ""
                    self.phoneNumber = phoneNumber
                }
            } catch {
                await MainActor.run {
                    isLoading.wrappedValue = false
                    alert = Alert(title: "Updating phone number failed", message: error.localizedDescription)
                }
            }
        }
    }

    private func resetFocusState() {
        isFullNameFieldFocused = false
        isPhoneNumberFieldFocused = false
        isCountryFieldFocused = false
    }
}

#Preview {
    PreviewWrapperView { coordinator in
        RegistrationView(
            coordinator: coordinator,
            email: "test@example.com",
            livemode: false,
            onCompleted: {}
        )
    }
}
