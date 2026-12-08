//
//  PlaygroundView.swift
//  FinancialConnections Example
//
//  Created by Krisjanis Gaidis on 11/1/22.
//  Copyright © 2022 Stripe, Inc. All rights reserved.
//

import SwiftUI

struct PlaygroundView: View {

    @StateObject var viewModel = PlaygroundViewModel()

    var body: some View {
        ZStack {
            VStack {
                Form {
                    Section(header: Text("Integration Type")) {
                        Picker("Integration Type", selection: viewModel.integrationType) {
                            ForEach(PlaygroundConfiguration.IntegrationType.allCases) {
                                Text($0.displayName)
                                    .tag($0)
                            }
                        }
                        .pickerStyle(.segmented)
                    }

                    Picker("Experience", selection: viewModel.experience) {
                        ForEach(PlaygroundConfiguration.Experience.allCases) {
                            Text($0.displayName)
                                .tag($0)
                        }

                        if viewModel.integrationType.wrappedValue == .standalone && viewModel.experience.wrappedValue == .linkCardBrand {
                            Text("'Link Card Brand' in the standalone integration will launch the Instant Bank Payment flow.")
                                .font(.caption)
                                .italic()
                        } else if viewModel.integrationType.wrappedValue == .paymentElement {
                            Text("Payment methods requested will be: `\(viewModel.experience.wrappedValue.paymentMethods)`")
                                .font(.caption)
                        }
                    }
                    .pickerStyle(.inline)

                    Section(header: Text("Select SDK Type")) {
                        VStack(alignment: .leading, spacing: 4) {
                            Picker("Select SDK Type", selection: viewModel.sdkType) {
                                ForEach(PlaygroundConfiguration.SDKType.allCases) {
                                    Text($0.displayName)
                                        .tag($0)
                                }
                            }
                            .pickerStyle(.segmented)

                            if viewModel.sdkType.wrappedValue == .automatic {
                                Text("'Automatic' will let the server choose between 'Web' or 'Native'.")
                                    .font(.caption)
                                    .italic()
                            }
                        }
                    }

                    Section(header: Text("Merchant")) {
                        Picker("Merchant", selection: viewModel.merchant) {
                            ForEach(viewModel.playgroundConfiguration.merchants) {
                                Text($0.displayName)
                                    .tag($0)
                            }
                        }
                        .pickerStyle(.menu)

                        if viewModel.merchant.wrappedValue.isTestModeSupported {
                            Toggle("Enable Test Mode", isOn: viewModel.testMode)
                                .toggleStyle(
                                    SwitchToggleStyle(
                                        tint: Color(
                                            red: 231 / 255.0,
                                            green: 151 / 255.0,
                                            blue: 104 / 255.0
                                        )
                                    )
                                )
                        } else if viewModel.merchant.wrappedValue.customId == .customKeys {
                            TextField("Public Key (pk_)", text: viewModel.customPublicKey)
                            TextField("Secret Key (sk_)", text: viewModel.customSecretKey)
                        }
                    }

                    if viewModel.experience.wrappedValue == .financialConnections {
                        Section(header: Text("Select Use Case")) {
                            VStack(alignment: .leading, spacing: 4) {
                                Picker("Select Use Case", selection: viewModel.useCase) {
                                    ForEach(PlaygroundConfiguration.UseCase.allCases) {
                                        Text($0.rawValue.capitalized.replacingOccurrences(of: "_", with: " "))
                                            .tag($0)
                                    }
                                }
                                .pickerStyle(.segmented)
                            }
                        }
                    }

                    if viewModel.integrationType.wrappedValue == .standalone,
                       viewModel.experience.wrappedValue == .financialConnections,
                       viewModel.sdkType.wrappedValue != .fcLite {
                        Section(header: Text("Pre-collected Consent")) {
                            Picker("Consent mode", selection: viewModel.preCollectedConsentMode) {
                                ForEach(PlaygroundConfiguration.PreCollectedConsentMode.allCases) {
                                    Text($0.rawValue.capitalized).tag($0)
                                }
                            }
                            .pickerStyle(.segmented)

                            switch viewModel.preCollectedConsentMode.wrappedValue {
                            case .off:
                                Text("Stripe will collect consent in the Financial Connections flow.")
                                    .font(.caption)
                            case .guided:
                                TextField("Consent locale (optional)", text: viewModel.consentLocale)
                                    .autocapitalization(.none)
                            case .manual:
                                TextField("Consent ID (fccons_)", text: viewModel.manualConsentID)
                                    .autocapitalization(.none)
                                TextField("Collected at (Unix seconds)", text: viewModel.manualConsentCollectedAt)
                                    .keyboardType(.numberPad)
                                if viewModel.useCase.wrappedValue == .token {
                                    TextField("Consent account holder (acct_)", text: viewModel.accountID)
                                        .autocapitalization(.none)
                                } else {
                                    TextField("Consent customer holder (cus_)", text: viewModel.customerId)
                                        .autocapitalization(.none)
                                }
                                Text("Use the Customer or Account that owns the Consent ID.")
                                    .font(.caption)
                            }
                        }
                    }

                    Section(header: Text(viewModel.useCase.wrappedValue == .token ? "Account" : "Customer")) {
                        TextField("Email (ex. existing Link consumer)", text: viewModel.email)
                            .keyboardType(.emailAddress)
                            .autocapitalization(.none)
                            .accessibility(identifier: "playground-email")

                        if viewModel.useCase.wrappedValue != .token {
                            TextField("Phone", text: viewModel.phone)
                                .keyboardType(.phonePad)
                                .accessibility(identifier: "playground-phone")
                        }

                    }

                    Section(header: Text("Configuration")) {
                        HStack {
                            Text("Style")
                                .font(.subheadline)
                            Picker("Style", selection: viewModel.style) {
                                ForEach(PlaygroundConfiguration.Style.allCases) {
                                    Text($0.rawValue)
                                        .tag($0)
                                }
                            }
                            .pickerStyle(.segmented)
                        }

                        if !(viewModel.integrationType.wrappedValue == .standalone
                            && viewModel.experience.wrappedValue == .financialConnections) {
                            HStack {
                                Text("Force Onelink")
                                    .font(.subheadline)
                                Picker("Force Onelink", selection: viewModel.linkBrand) {
                                    ForEach(PlaygroundConfiguration.LinkBrand.allCases) {
                                        Text($0.displayName)
                                            .tag($0)
                                    }
                                }
                                .pickerStyle(.segmented)
                            }
                        }
                    }

                    Section(header: Text("Relink")) {
                        TextField("Customer ID (cus_)", text: viewModel.customerId)
                            .keyboardType(.default)
                            .autocapitalization(.none)
                            .accessibility(identifier: "playground-customer-id")

                        TextField("Relink authorization (fcauth_)", text: viewModel.relinkAuthorization)
                            .keyboardType(.default)
                            .accessibility(identifier: "playground-relink-authorization")
                    }

                    Section(header: Text("PERMISSIONS")) {
                        Toggle("Balances", isOn: viewModel.balancesPermission)
                            .accessibility(identifier: "playground-balances-permission")

                        Toggle("Ownership", isOn: viewModel.ownershipPermission)
                            .accessibility(identifier: "playground-ownership-permission")

                        Toggle("Payment Method", isOn: viewModel.paymentMethodPermission)
                            .accessibility(identifier: "playground-payment-method-permission")

                        Toggle("Transactions", isOn: viewModel.transactionsPermission)
                            .accessibility(identifier: "playground-transactions-permission")
                    }

                    if viewModel.integrationType.wrappedValue == .standalone,
                       viewModel.experience.wrappedValue == .financialConnections,
                       viewModel.sdkType.wrappedValue == .native,
                       viewModel.useCase.wrappedValue != .paymentIntent {
                        // Payment intents attach the bank account to a real intent, so they can't use stubbed accounts.
                        Section(header: Text("Stub instant microdeposits")) {
                            Picker("Stub instant microdeposits", selection: viewModel.instantMicrodepositsStubMode) {
                                ForEach(InstantMicrodepositsStub.Mode.allCases) {
                                    Text($0.displayName)
                                        .tag($0)
                                }
                            }
                            .pickerStyle(.segmented)
                            .accessibility(identifier: "playground-instant-microdeposits-stub")

                            if viewModel.instantMicrodepositsStubMode.wrappedValue != .off {
                                Text("Manual entry uses stubbed responses instead of the backend. Verify with $0.32 and $0.45; other amounts use 1 of 3 attempts.")
                                    .font(.caption)
                            }
                        }
                    }

                    Section(header: Text("Other")) {
                        Toggle("Show Live Events", isOn: viewModel.liveEvents)

                        if viewModel.sdkType.wrappedValue == .fcLite {
                            Toggle("FC Lite Secure Webview", isOn: viewModel.fcLiteSecureWebview)
                        }

                        Button(action: viewModel.didSelectClearCaches) {
                            Text("Clear Cache (requests, images etc.)")
                        }

                        Button(
                            action: {
                                viewModel.showConfigurationView = true
                            }
                        ) {
                            Text("Manage Configuration")
                        }
                        .sheet(isPresented: $viewModel.showConfigurationView) {
                            NavigationView {
                                PlaygroundManageConfigurationView(
                                    viewModel: viewModel.playgroundConfigurationViewModel
                                )
                            }
                        }
                    }

                    Section(header: Text("Session output")) {
                        if let output = viewModel.sessionOutput[.message] {
                            TextEditor(text: .constant(output))
                                .accessibility(identifier: "playground-session-output-textfield")
                        }

                        Button(action: viewModel.copySessionId) {
                            Text("Copy Session ID")
                        }
                        .disabled(viewModel.sessionOutput[.sessionId] == nil)
                        .accessibility(identifier: "playground-session-output-copy-session-id")

                        Button(action: viewModel.copyAccountNames) {
                            Text("Copy Account Names")
                        }
                        .disabled(viewModel.sessionOutput[.accountNames] == nil)
                        .accessibility(identifier: "playground-session-output-copy-account-names")

                        Button(action: viewModel.copyAccountIds) {
                            Text("Copy Account IDs")
                        }
                        .disabled(viewModel.sessionOutput[.accountIds] == nil)
                        .accessibility(identifier: "playground-session-output-copy-account-ids")
                    }
                }
                .simultaneousGesture(
                    DragGesture().onEnded(hideKeyboardOnDownwardsDrag)
                )

                VStack {
                    Button(action: viewModel.didSelectShow) {
                        VStack {
                            Text("Show Auth Flow")
                                .frame(maxWidth: .infinity)
                        }
                        .padding()
                        .background(Color(UIColor.systemGray6))
                        .cornerRadius(20)
                    }
                    .buttonStyle(.plain)
                }.padding()
            }

            if viewModel.isLoading {
                ZStack {
                    Color(UIColor.systemGray)
                        .opacity(0.5)
                    ProgressView()
                        .scaleEffect(2.0)
                }
                .ignoresSafeArea()
            } else {
                EmptyView()
            }
        }
        .navigationTitle("Playground")
        .navigationBarTitleDisplayMode(.inline)
        .animation(.easeIn(duration: 1), value: viewModel.experience.wrappedValue)
        .sheet(item: $viewModel.pendingConsent, onDismiss: viewModel.didDismissConsentSheet) { consent in
            NavigationView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("The following complete text was issued by Stripe (\(consent.locale)).")
                        .font(.subheadline)
                    ScrollView {
                        Text(consent.attributedText)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    HStack {
                        Button("Cancel") {
                            viewModel.resolvePendingConsent(accepted: false)
                        }
                        Spacer()
                        Button("Agree and continue") {
                            viewModel.resolvePendingConsent(accepted: true)
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
                .padding()
                .navigationTitle("Financial Connections consent")
                .navigationBarTitleDisplayMode(.inline)
            }
            .interactiveDismissDisabled()
        }
    }

    private func hideKeyboardOnDownwardsDrag(_ value: DragGesture.Value) {
        guard value.translation.height > 20 else { return }
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
}

struct PlaygroundView_Previews: PreviewProvider {
    static var previews: some View {
        NavigationView {
            PlaygroundView()
        }
    }
}
