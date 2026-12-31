//
//  ExampleSwiftUIVerificationView.swift
//  IdentityVerification Example
//
//  Created by Stripe on 12/24/26.
//

import StripeIdentity
import SwiftUI

/// Example view that presents an `IdentityVerificationSheet` from SwiftUI.
///
/// - Note: The native component variation of the IdentityVerificationSheet is
/// available on an invite only basis. Please contact support+identity@stripe.com
/// to learn more.
struct ExampleSwiftUIVerificationView: View {
    // View and fork the backend code here: https://codesandbox.io/p/devbox/dsx4vq
    private let baseURL = "https://stripe-mobile-identity-verification-playground.stripedemos.com"
    private let verifyEndpoint = "/verification-sessions"

    @State private var verificationSheet: IdentityVerificationSheet?
    @State private var isLoading = false
    @State private var status = ""

    var body: some View {
        VStack(spacing: 24) {
            Button("Verify me") {
                Task { await prepareVerificationSheet() }
            }
            .buttonStyle(.borderedProminent)
            .disabled(isLoading)

            if isLoading {
                ProgressView()
            }
            Text(status)
                .multilineTextAlignment(.center)
        }
        .padding()
        .background(
            IdentityVerificationSheetPresenter(verificationSheet: $verificationSheet) { result in
                switch result {
                case .flowCompleted:
                    status = "Completed!"
                case .flowCanceled:
                    status = "Canceled!"
                case .flowFailed(let error):
                    status = "Failed! \(error.localizedDescription)"
                }
            }
        )
    }

    /// Requests a VerificationSession from the server and creates a sheet for it.
    @MainActor
    private func prepareVerificationSheet() async {
        isLoading = true
        defer { isLoading = false }
        status = ""

        var request = URLRequest(url: URL(string: baseURL + verifyEndpoint)!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-type")

        do {
            request.httpBody = try JSONEncoder().encode(["type": "document"])
            let (data, _) = try await URLSession.shared.data(for: request)
            let decoder = JSONDecoder()
            decoder.keyDecodingStrategy = .convertFromSnakeCase
            let session = try decoder.decode(VerificationSessionResponse.self, from: data)

            verificationSheet = IdentityVerificationSheet(
                verificationSessionId: session.id,
                ephemeralKeySecret: session.ephemeralKeySecret,
                configuration: IdentityVerificationSheet.Configuration(
                    brandLogo: UIImage(named: "BrandLogo")!,
                    brandColor: UIColor(named: "BrandColor")
                )
            )
        } catch {
            status = "Failed! \(error.localizedDescription)"
        }
    }
}

private struct VerificationSessionResponse: Decodable {
    let id: String
    let ephemeralKeySecret: String
}

/// Presents `verificationSheet` when it is set, then sets it back to nil.
/// Add it to the background of a view that is already on screen when you set the sheet.
private struct IdentityVerificationSheetPresenter: UIViewControllerRepresentable {
    @Binding var verificationSheet: IdentityVerificationSheet?
    let onCompletion: (IdentityVerificationSheet.VerificationFlowResult) -> Void

    func makeUIViewController(context: Context) -> UIViewController {
        UIViewController()
    }

    func updateUIViewController(_ viewController: UIViewController, context: Context) {
        // SwiftUI state can't change during a view update.
        DispatchQueue.main.async {
            guard let sheet = verificationSheet else {
                return
            }
            verificationSheet = nil
            sheet.present(from: viewController, completion: onCompletion)
        }
    }
}

#Preview {
    ExampleSwiftUIVerificationView()
}
