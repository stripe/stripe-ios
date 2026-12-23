//
//  IdentityMLModelLoader.swift
//  StripeIdentity
//
//  Created by Mel Ludowise on 2/1/22.
//  Copyright © 2022 Stripe, Inc. All rights reserved.
//

import CoreML
import Foundation
@_spi(InternalOnlyAPI) import StripeCore
import Vision

enum IdentityMLModelLoaderError: Error, AnalyticLoggableErrorV2 {
    /// Attempted to open a URL that could not be constructed from the given string
    case malformedURL(String)
    /// The ML model never started loading on the client
    case mlModelNeverLoaded
    /// MediaPipe face detection is not available.
    case mediaPipeFaceDetectorUnavailable(String)

    func analyticLoggableSerializeForLogging() -> [String: Any] {
        switch self {
        case .malformedURL(let value):
            return [
                "type": "malformed_url",
                "value": value,
            ]
        case .mlModelNeverLoaded:
            return [
                "type": "ml_model_never_loaded",
            ]
        case .mediaPipeFaceDetectorUnavailable(let reason):
            return [
                "type": "media_pipe_face_detector_unavailable",
                "reason": reason,
            ]
        }
    }
}

protocol IdentityMLModelLoaderProtocol {
    var documentModelsFuture: Future<AnyDocumentScanner> { get }
    var faceModelsFuture: Future<AnyFaceScanner> { get }

    func startLoadingDocumentModels(
        from capturePageConfig: StripeAPI.VerificationPageStaticContentDocumentCapturePage,
        with sheetController: VerificationSheetControllerProtocol
    )

    func startLoadingFaceModels(from verificationPage: StripeAPI.VerificationPage)
}

/// Loads the ML models used by Identity.

final class IdentityMLModelLoader: IdentityMLModelLoaderProtocol {

    private static let cacheDirectoryName = "com.stripe.stripe-identity"

    // shortcut: demo copy of the model on GitHub, pinned to a commit, used when the server sends no
    // `face_landmarker_url`. Replace it with the Stripe CDN URL before release: apps must not contact GitHub.
    private static let fallbackFaceLandmarkerURL = URL(
        string: "https://raw.githubusercontent.com/stripe/stripe-ios/0021804d83ff4123aa34717703072b8fb84c8792/StripeIdentity/StripeIdentity/Resources/face_landmarker.task"
    )!

    // MARK: Instance Properties

    let mlModelLoader: MLModelLoader
    private let documentMLModelsPromise = Promise<AnyDocumentScanner>(
        error: IdentityMLModelLoaderError.mlModelNeverLoaded
    )
    private var faceMLModelsPromise = Promise<AnyFaceScanner>(
        error: IdentityMLModelLoaderError.mlModelNeverLoaded
    )

    /// Resolves to the ML models needed for document scanning
    var documentModelsFuture: Future<AnyDocumentScanner> {
        return documentMLModelsPromise
    }

    /// Resolves to the ML models needed for face scanning
    var faceModelsFuture: Future<AnyFaceScanner> {
        return faceMLModelsPromise
    }

    // MARK: Init

    init() {
        let config = URLSessionConfiguration.ephemeral
        config.waitsForConnectivity = true
        let urlSession = URLSession(configuration: config)

        self.mlModelLoader = .init(
            fileDownloader: FileDownloader(urlSession: urlSession),
            cacheDirectory: IdentityMLModelLoader.createCacheDirectory()
        )
    }

    static func createCacheDirectory() -> URL {
        // Since the models are unlikely to be used after the user has finished
        // verifying their identity, cache them to a temp directory so the
        // system will delete them when it needs the space.
        let tempDirectory = URL(
            fileURLWithPath: NSTemporaryDirectory(),
            isDirectory: true
        )

        // Create a name-spaced subdirectory inside the temp directory so
        // we don't clash with any other files the app is storing here.
        let cacheDirectory = tempDirectory.appendingPathComponent(
            IdentityMLModelLoader.cacheDirectoryName
        )

        do {
            try FileManager.default.createDirectory(
                at: cacheDirectory,
                withIntermediateDirectories: true,
                attributes: nil
            )
            return cacheDirectory
        } catch {
            Self.logModelLoadingError(
                error,
                modelType: "shared",
                stage: "create_cache_directory"
            )
            // If creating the subdirectory fails, use temp directory directly
            return tempDirectory
        }
    }

    // MARK: Load models

    /// Starts loading the ML models needed for document scanning. When the models
    /// are done loading, they can be retrieved by observing `documentModelsFuture`.
    ///
    /// - Parameters:
    ///   - documentModelURLs: The URLs of all the ML models required to scan documents
    func startLoadingDocumentModels(
        from capturePageConfig: StripeAPI.VerificationPageStaticContentDocumentCapturePage,
        with sheetController: VerificationSheetControllerProtocol
    ) {
        guard let idDetectorURL = URL(string: capturePageConfig.models.idDetectorUrl) else {
            let error = IdentityMLModelLoaderError.malformedURL(
                capturePageConfig.models.idDetectorUrl
            )
            Self.logModelLoadingError(
                error,
                modelType: "document",
                stage: "url_validation"
            )
            documentMLModelsPromise.reject(
                with: error
            )
            return
        }

        mlModelLoader.loadVisionModel(
            fromRemote: idDetectorURL
        ).chained { idDetectorModel in
            return Promise<AnyDocumentScanner>(
                value: AnyDocumentScanner(
                    DocumentScanner(
                        idDetectorModel: idDetectorModel,
                        configuration: .init(from: capturePageConfig),
                        sheetController: sheetController
                    )
                )
            )
        }.observe { [weak self] result in
            if case .failure(let error) = result {
                Self.logModelLoadingError(
                    error,
                    modelType: "document",
                    stage: "load"
                )
            }
            self?.documentMLModelsPromise.fullfill(with: result)
        }
    }

    /// Starts loading the ML models needed for face scanning. When the models
    /// are done loading, they can be retrieved by observing `faceModelsFuture`.
    func startLoadingFaceModels(from verificationPage: StripeAPI.VerificationPage) {
        guard let selfiePageConfig = verificationPage.selfie else {
            return
        }
        // Replace the failed placeholder, so that the selfie screen waits for the download.
        faceMLModelsPromise = Promise()

        if verificationPage.enable3DFaceCapture {
            let faceLandmarkerURL = selfiePageConfig.models.faceLandmarkerUrl.flatMap(URL.init(string:))
                ?? Self.fallbackFaceLandmarkerURL
            mlModelLoader.loadFile(fromRemote: faceLandmarkerURL).transformed { modelFileURL in
                do {
                    return AnyFaceScanner(
                        FaceScanner(
                            faceGeometryDetector: try FaceGeometryDetectorFactory.makeDetector(
                                modelPath: modelFileURL.path
                            ),
                            configuration: .init(from: selfiePageConfig)
                        )
                    )
                } catch {
                    // Delete a bad download, so that the next session downloads the model again.
                    try? FileManager.default.removeItem(at: modelFileURL)
                    throw IdentityMLModelLoaderError.mediaPipeFaceDetectorUnavailable(String(describing: error))
                }
            }.observe { [weak self] result in
                switch result {
                case .success(let faceScanner):
                    self?.faceMLModelsPromise.resolve(with: faceScanner)
                case .failure(let error):
                    // Only the detector step throws IdentityMLModelLoaderError; other errors come from the download.
                    let stage = error is IdentityMLModelLoaderError ? "media_pipe_detector" : "download"
                    let error = error as? IdentityMLModelLoaderError
                        ?? .mediaPipeFaceDetectorUnavailable(String(describing: error))
                    Self.logModelLoadingError(
                        error,
                        modelType: "face",
                        stage: stage
                    )
                    self?.faceMLModelsPromise.reject(with: error)
                }
            }
            return
        }

        guard let faceDetectorURL = URL(string: selfiePageConfig.models.faceDetectorUrl) else {
            let error = IdentityMLModelLoaderError.malformedURL(
                selfiePageConfig.models.faceDetectorUrl
            )
            Self.logModelLoadingError(
                error,
                modelType: "face",
                stage: "url_validation"
            )
            faceMLModelsPromise.reject(
                with: error
            )
            return
        }

        mlModelLoader.loadVisionModel(
            fromRemote: faceDetectorURL
        ).chained { faceDetectorModel in
            return Promise<AnyFaceScanner>(
                value: AnyFaceScanner(
                    FaceScanner(
                        faceDetectorModel: faceDetectorModel,
                        configuration: .init(from: selfiePageConfig)
                    )
                )
            )
        }.observe { [weak self] result in
            if case .failure(let error) = result {
                Self.logModelLoadingError(
                    error,
                    modelType: "face",
                    stage: "load"
                )
            }
            self?.faceMLModelsPromise.fullfill(with: result)
        }
    }
}

private extension IdentityMLModelLoader {
    static func logModelLoadingError(
        _ error: Error,
        modelType: String,
        stage: String,
        filePath: StaticString = #filePath,
        line: UInt = #line
    ) {
        IdentityAnalyticsClient.logUnscopedGenericError(
            error,
            context: "ml_model_load",
            additionalMetadata: [
                "ml_model_type": modelType,
                "ml_model_stage": stage,
            ],
            filePath: filePath,
            line: line
        )
    }
}
