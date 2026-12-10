//
//  MLModelLoader.swift
//  StripeIdentity
//
//  Created by Mel Ludowise on 2/1/22.
//  Copyright © 2022 Stripe, Inc. All rights reserved.
//

import CoreML
import Foundation
@_spi(InternalOnlyAPI) import StripeCore
import Vision

/// Loads and compiles CoreML models from a remote URL. The compiled model is saved
/// to a cache directory. If a model with the same remote URL is loaded again, the
/// cached model will be loaded instead of re-downloading it.
final class MLModelLoader {

    private let loadPromiseCacheQueue = DispatchQueue(label: "com.stripe.ml-loader")
    private var loadPromiseCache: [URL: Promise<MLModel>] = [:]

    let fileDownloader: FileDownloader
    let cacheDirectory: URL

    /// - Parameters:
    ///   - fileDownloader: A file downloader used to download files
    ///   - cacheDirectory: File URL corresponding to a directory where the
    ///                     compiled ML model can be cached to. The app must have
    ///                     permission to write to this directory.
    init(
        fileDownloader: FileDownloader,
        cacheDirectory: URL
    ) {
        self.fileDownloader = fileDownloader
        self.cacheDirectory = cacheDirectory
    }

    private func getCachedLocation(forRemoteURL remoteURL: URL) -> URL {
        let components = remoteURL.pathComponents.joined(separator: "_")
        return cacheDirectory.appendingPathComponent(components)
    }

    private func cache(compiledModel: URL, downloadedFrom remoteURL: URL) -> URL? {
        let destinationURL = getCachedLocation(forRemoteURL: remoteURL)
        do {
            let fileManager = FileManager.default

            // Remove any previously cached entry to avoid a failure when moving into place
            if fileManager.fileExists(atPath: destinationURL.path) {
                try fileManager.removeItem(at: destinationURL)
            }

            try fileManager.moveItem(at: compiledModel, to: destinationURL)
            return destinationURL
        } catch {
            Self.logModelLoadingError(
                error,
                stage: "cache_compiled_model"
            )
            return nil
        }
    }

    /// Downloads, compiles, and loads a `.mlmodel` file stored on a remote URL.
    ///
    /// If the a model from the given URL has already been successfully compiled
    /// before, it will be loaded from the cache. Otherwise the file is downloaded
    /// from the given remote URL, compiled, and loaded into an MLModel.
    ///
    /// - Parameters:
    ///   - remoteURL: The URL to download the model from.
    ///
    /// - Returns: A future resolving to an `MLModel` instantiated from the compiled model.
    func loadModel(
        fromRemote remoteURL: URL
    ) -> Future<MLModel> {
        let returnedPromise = Promise<MLModel>()

        // Dispatch before accessing promise cache
        loadPromiseCacheQueue.async { [weak self] in
            guard let self = self else { return }

            // Check if we've already started downloading the model
            if let cachedPromise = self.loadPromiseCache[remoteURL] {
                return cachedPromise.observe(on: loadPromiseCacheQueue) { returnedPromise.fullfill(with: $0) }
            }

            // Check if model is already cached to file system
            let cachedModel = self.getCachedLocation(forRemoteURL: remoteURL)
            do {
                let mlModel = try MLModel(contentsOf: cachedModel)
                return returnedPromise.resolve(with: mlModel)
            } catch {
                if FileManager.default.fileExists(atPath: cachedModel.path) {
                    Self.logModelLoadingError(
                        error,
                        stage: "load_cached_model"
                    )

                    // If the model failed to load because it was corrupted, delete the artifact
                    try? FileManager.default.removeItem(at: cachedModel)
                }
            }

            self.fileDownloader.downloadFileTemporarily(from: remoteURL).chained(on: loadPromiseCacheQueue) {
                [weak self] tmpFileURL -> Promise<MLModel> in
                let compilePromise = Promise<MLModel>()
                compilePromise.fulfill { [weak self] in
                    let tmpCompiledURL = try MLModel.compileModel(at: tmpFileURL)
                    let compiledURL =
                        self?.cache(
                            compiledModel: tmpCompiledURL,
                            downloadedFrom: remoteURL
                        ) ?? tmpCompiledURL
                    return try MLModel(contentsOf: compiledURL)
                }
                return compilePromise
            }.observe(on: loadPromiseCacheQueue) { [weak self] result in
                returnedPromise.fullfill(with: result)

                // Remove from promise cache
                self?.loadPromiseCacheQueue.async { [weak self] in
                    self?.loadPromiseCache.removeValue(forKey: remoteURL)
                }
            }

            // Cache the promise
            self.loadPromiseCache[remoteURL] = returnedPromise
        }

        return returnedPromise
    }

    /// Downloads, compiles, and loads a `.mlmodel` file stored on a remote URL.
    ///
    /// If the a model from the given URL has already been successfully compiled
    /// before, it will be loaded from the cache. Otherwise the file is downloaded
    /// from the given remote URL, compiled, and loaded into an MLModel.
    ///
    /// - Parameters:
    ///   - remoteURL: The URL to download the model from.
    ///
    /// - Returns: A future resolving to a `VNCoreMLModel` instantiated from the compiled model.
    func loadVisionModel(
        fromRemote remoteURL: URL
    ) -> Future<VNCoreMLModel> {
        return loadModel(fromRemote: remoteURL).chained(on: loadPromiseCacheQueue) { mlModel in
            let promise = Promise<VNCoreMLModel>()
            promise.fulfill {
                return try VNCoreMLModel(for: mlModel)
            }
            return promise
        }
    }

    /// Downloads a file stored on a remote URL, without compiling it, and caches it.
    /// If the file was downloaded before, the cached file is returned instead.
    ///
    /// - Parameters:
    ///   - remoteURL: The URL to download the file from.
    ///
    /// - Returns: A future resolving to the local URL of the file.
    func loadFile(fromRemote remoteURL: URL) -> Future<URL> {
        let cachedURL = getCachedLocation(forRemoteURL: remoteURL)
        if FileManager.default.fileExists(atPath: cachedURL.path) {
            return Promise(value: cachedURL)
        }
        return fileDownloader.downloadFileTemporarily(from: remoteURL).transformed { [weak self] tmpFileURL in
            self?.cache(compiledModel: tmpFileURL, downloadedFrom: remoteURL) ?? tmpFileURL
        }
    }
}

private extension MLModelLoader {
    static func logModelLoadingError(
        _ error: Error,
        stage: String,
        filePath: StaticString = #filePath,
        line: UInt = #line
    ) {
        IdentityAnalyticsClient.logUnscopedGenericError(
            error,
            context: "ml_model_load",
            additionalMetadata: [
                "ml_model_stage": stage,
            ],
            filePath: filePath,
            line: line
        )
    }
}
