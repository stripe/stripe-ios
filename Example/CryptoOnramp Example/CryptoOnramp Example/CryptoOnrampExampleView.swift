//
//  CryptoOnrampExampleView.swift
//  CryptoOnramp Example
//
//  Created by Michael Liberatore on 7/24/25.
//

import StripeCore
import SwiftUI

@_spi(CryptoOnrampAlpha)
import StripeCryptoOnramp

@_spi(CryptoOnrampAlpha)
import StripePaymentSheet

/// The main content view of the example CryptoOnramp app.
struct CryptoOnrampExampleView: View {
    @StateObject private var flowCoordinator = CryptoOnrampFlowCoordinator()
    @ObservedObject private var apiClient = APIClient.shared

    @State private var coordinator: CryptoOnrampCoordinator?
    @State private var configuration: BackendConfiguration?
    @State private var seamlessSignInEmail: String?
    @State private var isL0KYCModeEnabled: Bool = false
    @State private var alert: Alert?

    @Environment(\.isLoading) private var isLoading

    private var livemodeBinding: Binding<Bool> {
        Binding(get: {
            configuration?.livemode ?? false
        }, set: { livemode in
            apiClient.clearAuthState()

            initializeCoordinator(livemode: livemode)
        })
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

    private var isRunningOnSimulator: Bool {
        #if targetEnvironment(simulator)
        return true
        #else
        return false
        #endif
    }

    // MARK: - View

    var body: some View {
        NavigationStack(path: flowCoordinator.pathBinding) {
            ZStack {
                if let seamlessSignInEmail {
                    SeamlessSignInView(
                        coordinator: coordinator,
                        flowCoordinator: flowCoordinator,
                        email: seamlessSignInEmail,
                        isL0KYCModeEnabled: isL0KYCModeEnabled,
                        alert: $alert
                    )
                } else {
                    LogInSignUpView(
                        coordinator: coordinator,
                        flowCoordinator: flowCoordinator,
                        livemode: configuration?.livemode ?? false,
                        isL0KYCModeEnabled: isL0KYCModeEnabled,
                        alert: $alert
                    )
                }
            }
            .animation(.default, value: seamlessSignInEmail)
            .navigationTitle("CryptoOnramp Example")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if flowCoordinator.path.isEmpty {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Menu {
                            Toggle(isOn: livemodeBinding) {
                                Label("Livemode", systemImage: "server.rack")
                            }
                            // Livemode is disabled on the simulator.
                            .disabled(isRunningOnSimulator || configuration?.supportedModes.contains("live") != true || isLoading.wrappedValue)

                            Toggle(isOn: $isL0KYCModeEnabled) {
                                Label("L0 KYC Mode", systemImage: "person.text.rectangle")
                            }
                        } label: {
                            Image(systemName: "gearshape")
                        }
                    }
                }
            }
            .navigationDestination(for: CryptoOnrampFlowCoordinator.Route.self) { route in
                if let coordinator {
                    ZStack {
                        switch route {
                        case let .registration(email):
                            RegistrationView(
                                coordinator: coordinator,
                                email: email,
                                livemode: configuration?.livemode ?? false
                            ) {
                                flowCoordinator.advanceAfterRegistration(coordinator: coordinator)
                            }
                        case let .kycInfo(collectionMode, initialResidence):
                            KYCInfoView(
                                coordinator: coordinator,
                                collectionMode: collectionMode,
                                initialResidence: initialResidence
                            ) { collectedKYCLevel, kycResidence in
                                flowCoordinator.advanceAfterKyc(
                                    collectedKYCLevel: collectedKYCLevel,
                                    kycResidence: kycResidence,
                                    coordinator: coordinator
                                )
                            }
                        case .termsOfService:
                            TermsOfServicePresentingView(coordinator: coordinator) {
                                flowCoordinator.advanceAfterTermsOfService()
                            }
                        case let .complianceIdentifiers(requirements):
                            ComplianceIdentifiersEntryView(
                                coordinator: coordinator,
                                requirements: requirements
                            ) {
                                flowCoordinator.advanceAfterIdentifiers()
                            }
                        case .userAttestation:
                            UserAttestationPresentingView(coordinator: coordinator) {
                                flowCoordinator.advanceAfterUserAttestation()
                            }
                        case .identity:
                            IdentityVerificationView(coordinator: coordinator) {
                                flowCoordinator.advanceAfterIdentity()
                            }
                        case .wallets:
                            WalletSelectionView(
                                coordinator: coordinator
                            ) { wallet in
                                flowCoordinator.advanceAfterWalletSelection(wallet)
                            }
                        case let .payment(wallet, kycResidence):
                            PaymentView(
                                coordinator: coordinator,
                                wallet: wallet,
                                kycResidence: kycResidence
                            ) { response, selectedPaymentMethodDescription, settlementSpeed in
                                flowCoordinator.advanceAfterPayment(
                                    createOnrampSessionResponse: response,
                                    selectedPaymentMethodDescription: selectedPaymentMethodDescription,
                                    settlementSpeed: settlementSpeed
                                )
                            }
                        case let .paymentSummary(createOnrampSessionResponse, selectedPaymentMethodDescription, settlementSpeed):
                            PaymentSummaryView(
                                coordinator: coordinator,
                                onrampSessionResponse: createOnrampSessionResponse,
                                selectedPaymentMethodDescription: selectedPaymentMethodDescription,
                                settlementSpeed: settlementSpeed
                            ) { message in
                                flowCoordinator.advanceAfterPaymentSummary(successfulCheckoutMessage: message)
                            }
                        case let .checkoutSuccess(message):
                            CheckoutSuccessView(message: message)
                        }
                    }
                    .navigationBarBackButtonHidden(!route.allowsBackNavigation)
                    .authenticatedUserToolbar(
                        isShown: route.showsAuthenticatedUserToolbarItem,
                        coordinator: coordinator
                    )
                }
            }
        }
        .alert(
            alert?.title ?? "Error",
            isPresented: isPresentingAlert,
            presenting: alert,
            actions: { _ in
                if coordinator == nil {
                    Button("Retry") {
                        initializeCoordinator()
                    }
                } else {
                    Button("OK") {}
                }
            }, message: { alert in
                Text(alert.message)
            }
        )
        .onAppear {
            flowCoordinator.isLoading = isLoading

            guard coordinator == nil else {
                return
            }

            initializeCoordinator()
        }
        .onReceive(apiClient.$backendSession.dropFirst()) { session in
            if session == nil {
                seamlessSignInEmail = nil
                flowCoordinator.path = []

                if let error = apiClient.sessionRejectionError {
                    alert = Alert(
                        title: "Sign in again",
                        message: "Enter your email to continue.\n\n\(error.localizedDescription)"
                    )
                }
            }
        }
    }

    private func initializeCoordinator(livemode: Bool? = nil) {
        coordinator = nil
        isLoading.wrappedValue = true
        Task { @MainActor in
            do {
                var configuration = try await apiClient.fetchConfiguration(livemode: livemode ?? false)

                if livemode == nil, !isRunningOnSimulator, apiClient.backendSession?.livemode == true, configuration.supportedModes.contains("live") {
                    configuration = try await apiClient.fetchConfiguration(livemode: true)
                }

                if let session = apiClient.backendSession, session.livemode != configuration.livemode {
                    apiClient.clearAuthState()
                }

                self.configuration = configuration
                seamlessSignInEmail = configuration.linkSsoEnabled ? apiClient.backendSession?.email : nil
                STPAPIClient.shared.publishableKey = configuration.publishableKey

                IBPBlockSimulation.configure(on: .shared)

                let lavenderColor = UIColor(
                    red: 171/255.0,
                    green: 159/255.0,
                    blue: 242/255.0,
                    alpha: 1.0
                )

                let indigoColor = UIColor(
                    red: 29/255.0,
                    green: 18/255.0,
                    blue: 56/255.0,
                    alpha: 1.0
                )

                let appearance = LinkAppearance(
                    colors: .init(primary: lavenderColor, contentOnPrimary: indigoColor, selectedBorder: .label),
                    primaryButton: .init(cornerRadius: 16, height: 56),
                    style: .automatic,
                    reduceLinkBranding: true
                )

                self.coordinator = try await CryptoOnrampCoordinator.create(appearance: appearance)
            } catch {
                alert = Alert(title: "Failed to initialize CryptoOnrampCoordinator", message: error.localizedDescription)
            }

            isLoading.wrappedValue = false
        }
    }
}

private extension CryptoOnrampFlowCoordinator {
    var pathBinding: Binding<[Route]> {
        Binding(get: { self.path }, set: { self.path = $0 })
    }
}

#Preview {
    CryptoOnrampExampleView()
}
