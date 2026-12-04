//
//  DownloadManager.swift
//  StripeCore
//

import CoreGraphics
import Foundation
@_spi(InternalOnlyAPI) import StripeCore
import UIKit

/// For internal SDK use only.
@objc(STP_Internal_DownloadManager)
// TODO: https://jira.corp.stripe.com/browse/MOBILESDK-2604 Refactor this!
@_spi(InternalOnlyAPI) public class DownloadManager: NSObject {
    public typealias UpdateImageHandler = (UIImage) -> Void

    enum Error: Swift.Error {
        case failedToMakeImageFromData
    }

    public static let sharedManager = DownloadManager()

    private let session: URLSession
    private let analyticsClient: STPAnalyticsClient
    /// Guards the mutable state below. Never await, call a handler, or take another lock while holding it.
    private let imageCacheLock = NSLock()
    private var imageCache: [URL: UIImage] = [:]
    /// URLs downloaded in this process, as opposed to only promoted from the URL cache, which may be stale.
    private var downloadedURLs: Set<URL> = []
    /// Downloads in progress, so concurrent requests for a URL share one.
    private var inFlightDownloads: [URL: Task<UIImage, Swift.Error>] = [:]
    /// Incremented by `resetCache()`, so a download started before a reset doesn't write to the reset state.
    private var cacheGeneration = 0

    public init(
        urlSessionConfiguration: URLSessionConfiguration = .default,
        analyticsClient: STPAnalyticsClient = .sharedClient,
        isTesting: Bool = false
    ) {
        let configuration = urlSessionConfiguration
        if !isTesting, let cachesURL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)
            .first
        {
            let diskCacheURL = cachesURL.appendingPathComponent("STPCache")
            // 5MB memory cache, 30MB Disk cache
            let cache = URLCache(
                memoryCapacity: 5_000_000,
                diskCapacity: 30_000_000,
                directory: diskCacheURL
            )
            configuration.urlCache = cache
            configuration.requestCachePolicy = .useProtocolCachePolicy
        }

        session = URLSession(configuration: configuration)
        self.analyticsClient = analyticsClient
        super.init()
    }
}

// MARK: - Download management
extension DownloadManager {

    /// Returns a cached image for a provided URL, and optionally downloads it.
    /// This function never waits for a download. It returns the image if it was cached, or the placeholder otherwise. If an `updateHandler` is provided, the image is also downloaded, and `updateHandler` is called on an arbitrary thread with the downloaded image. An image already downloaded in this process is returned without downloading it again or calling `updateHandler`, and concurrent calls for a URL share one download.
    /// - Parameters:
    ///   - url: The URL from which to download the image.
    ///   - placeholder: An optional parameter indicating a placeholder image to display while the download is in progress. If not provided, a default placeholder image will be used instead.
    ///   - updateHandler: An optional closure that's called when the image finishes downloading. The downloaded image is passed as a parameter to this closure.
    ///
    /// - Returns: The cached image, or the placeholder image if there isn't one.
    public func downloadImage(url: URL, placeholder: UIImage?, updateHandler: UpdateImageHandler?) -> UIImage {
        let placeholder = placeholder ?? imagePlaceHolder()
        let (memoryImage, wasDownloaded) = imageCacheLock.withLock { (imageCache[url], downloadedURLs.contains(url)) }

        // An image already downloaded in this process is current, so return it without fetching it again or calling `updateHandler`.
        if let memoryImage, wasDownloaded {
            return memoryImage
        }

        // If there is no cached image, attempt to promote from diskCache
        let cachedImage = memoryImage ?? promoteFromDiskCache(url: url)

        if let updateHandler {
            // Join the URL's in-flight download, if there is one, so concurrent callers share a single request.
            let download = downloadTask(url: url)
            Task {
                if let image = try? await download.value {
                    updateHandler(image)
                }
            }
        }
        // Immediately return the cached image or a placeholder. When the download operation completes `updateHandler` will be called with the downloaded image.
        return cachedImage ?? placeholder
    }

    /// Downloads an image from a provided URL asynchronously.
    /// - Parameter url: The URL from which to download the image.
    /// - Returns: The downloaded image.
    /// Throws if an error occurs while downloading the image.
    public func downloadImage(url: URL) async throws -> UIImage {
        if let cachedImage = imageCacheLock.withLock( { imageCache[url] }) {
            return cachedImage
        }

        return try await downloadTask(url: url).value
    }

    // Common download functions

    private func promoteFromDiskCache(url: URL) -> UIImage? {
        let request = URLRequest(url: url)
        guard let cachedResponse = session.configuration.urlCache?.cachedResponse(for: request),
              let image = try? UIImage.from(imageData: cachedResponse.data) else {
            return nil
        }
        imageCacheLock.withLock {
            imageCache[url] = image
        }
        return image
    }

    /// Returns the URL's in-flight download, or starts one. A successful download fills the in-memory cache; a failed one
    /// isn't remembered, so the next request retries.
    private func downloadTask(url: URL) -> Task<UIImage, Swift.Error> {
        return imageCacheLock.withLock {
            if let inFlightDownload = inFlightDownloads[url] {
                return inFlightDownload
            }
            let generation = cacheGeneration
            // The task can't run until this method releases the lock, so it always sees itself in `inFlightDownloads`.
            let download = Task<UIImage, Swift.Error> {
                let result: Result<UIImage, Swift.Error>
                do {
                    result = .success(try await downloadImageSkippingCacheRead(url: url))
                } catch {
                    result = .failure(error)
                }
                imageCacheLock.withLock {
                    guard generation == cacheGeneration else {
                        return
                    }
                    inFlightDownloads[url] = nil
                    if case .success(let image) = result {
                        imageCache[url] = image
                        downloadedURLs.insert(url)
                    }
                }
                return try result.get()
            }
            inFlightDownloads[url] = download
            return download
        }
    }

    private func downloadImageSkippingCacheRead(url: URL) async throws -> UIImage {
        var errorParams: [String: Any] = ["url": url.absoluteString]
        do {
            let (data, response) = try await session.data(from: url)
            // log extra info about response for analytics in case of error
            if let httpResponse = response as? HTTPURLResponse {
                errorParams["http_status"] = httpResponse.statusCode
                errorParams["content_type"] = httpResponse.allHeaderFields["Content-Type"]
                errorParams["content_length"] = httpResponse.allHeaderFields["Content-Length"]
            }
            return try UIImage.from(imageData: data) // Throws a Error.failedToMakeImageFromData
        } catch {
            let errorAnalytic = ErrorAnalytic(event: .stripePaymentSheetDownloadManagerError,
                                              error: error,
                                              additionalNonPIIParams: errorParams)
            analyticsClient.log(analytic: errorAnalytic)
            throw error
        }
    }

    func resetCache() {
        session.configuration.urlCache?.removeAllCachedResponses()
        imageCacheLock.withLock {
            imageCache = [:]
            downloadedURLs = []
            inFlightDownloads = [:]
            cacheGeneration += 1
        }
    }
}

// MARK: Image Placeholder
extension DownloadManager {
    public func imagePlaceHolder() -> UIImage {
        return imageWithSize(size: CGSize(width: 1.0, height: 1.0))
    }

    private func imageWithSize(size: CGSize) -> UIImage {
        let rect = CGRect(x: 0, y: 0, width: size.width, height: size.height)
        UIGraphicsBeginImageContextWithOptions(size, false, 0.0)
        UIColor.clear.set()
        UIRectFill(rect)
        let image = UIGraphicsGetImageFromCurrentImageContext()
        UIGraphicsEndImageContext()
        return image!
    }
}

// MARK: UIImage helpers
private extension UIImage {
    static func from(imageData: Data) throws -> UIImage {
        #if os(visionOS)
        let scale = 1.0
        #else
        let scale = UIScreen.main.scale
        #endif
        guard let image = UIImage(data: imageData, scale: scale) else {
            throw DownloadManager.Error.failedToMakeImageFromData
        }

        return image
    }
}
