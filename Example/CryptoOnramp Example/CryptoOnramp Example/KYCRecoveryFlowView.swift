//
//  KYCRecoveryFlowView.swift
//  CryptoOnramp Example
//
//  Created by Michael Liberatore on 3/9/26.
//

import SwiftUI

@_spi(CryptoOnrampAlpha)
import StripeCryptoOnramp

/// A modal flow for collecting the KYC information required for checkout.
///
/// - Level 0 to level 1 collects the date of birth and ID number (e.g. SSN).
/// - Level 1 to level 2 collects an identity document and a selfie.
/// - Level 0 to level 2 collects both, starting with the level 1 fields.
struct KYCRecoveryFlowView: View {

    /// The KYC collection required after an unsuccessful purchase attempt.
    struct Levels: Identifiable {

        /// The first tier that needs input from the customer.
        let firstLevel: KYCLevel

        /// The KYC level required to continue checkout.
        let requiredLevel: KYCLevel

        /// The customer whose information determines the personal details form.
        let customer: CustomerInformationResponse

        // MARK: - Identifiable

        var id: String {
            "\(firstLevel.id)-\(requiredLevel.id)"
        }
    }

    private enum Route: Hashable {
        case identity
    }

    /// The coordinator used for KYC and identity collection.
    let coordinator: CryptoOnrampCoordinator

    /// The KYC collection required after an unsuccessful purchase attempt.
    let levels: Levels

    /// Closure called after the recovery flow succeeds.
    let onSuccess: () -> Void

    @Environment(\.isLoading) private var isLoading
    @Environment(\.dismiss) private var dismiss
    @State private var path: [Route] = []

    // MARK: - View

    var body: some View {
        NavigationStack(path: $path) {
            rootContent
                .toolbar {
                    cancelToolbarItem
                }
                .navigationDestination(for: Route.self) { route in
                    switch route {
                    case .identity:
                        identityVerificationView
                            .toolbar { cancelToolbarItem }
                    }
                }
        }
        .loadingOverlay(isVisible: isLoading.wrappedValue)
    }

    @ViewBuilder
    private var rootContent: some View {
        if levels.firstLevel == .level2 {
            identityVerificationView
        } else {
            let residence = levels.customer.kycResidence ?? .unitedStates
            KYCInfoView(coordinator: coordinator, collectionMode: collectionMode, initialResidence: residence) { _ in
                handleKYCSuccess()
            }
        }
    }

    private var identityVerificationView: some View {
        IdentityVerificationView(coordinator: coordinator) {
            handleIdentitySuccess()
        }
    }

    private var collectionMode: KYCInfoView.CollectionMode {
        if levels.firstLevel == .level0 {
            return .kycLevel0
        }

        let customer = levels.customer
        let residence = customer.kycResidence ?? .unitedStates
        return residence.supportsLevel0KYC && customer.kycLevel == .level0 ? .kycLevel1StepUp : .original
    }

    @ToolbarContentBuilder
    private var cancelToolbarItem: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button {
                dismiss()
            } label: {
                Label("Cancel", systemImage: "xmark")
            }
        }
    }

    private func handleKYCSuccess() {
        if levels.requiredLevel.includesLevel2 {
            path.append(.identity)
        } else {
            finish()
        }
    }

    private func handleIdentitySuccess() {
        finish()
    }

    private func finish() {
        dismiss()
        onSuccess()
    }
}
