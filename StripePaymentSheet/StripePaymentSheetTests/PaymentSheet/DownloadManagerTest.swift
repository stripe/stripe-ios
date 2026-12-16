import OHHTTPStubs
import OHHTTPStubsSwift
@_spi(InternalOnlyAPI)@testable import StripeCore
import StripeCoreTestUtils
@_spi(InternalOnlyAPI)@testable import StripePaymentSheet
//
//  DownloadManagerTest.swift
//  StripeCoreTests
//
//
import XCTest

class DownloadManagerTest: APIStubbedTestCase {
    let validURL = URL(string: "https://js.stripe.com/validImage.png")!
    let validURL2 = URL(string: "https://js.stripe.com/validImage2.png")!
    let invalidURL = URL(string: "https://js.stripe.com/invalidImage.png")!

    let placeholderImageSize = CGSize(width: 1.0, height: 1.0)
    let validImageSize = CGSize(width: 2.0, height: 3.0)
    let validImageSize2 = CGSize(width: 4.0, height: 5.0)

    var urlSessionConfig: URLSessionConfiguration!
    var rm: DownloadManager!
    var analyticsClient: STPAnalyticsClient!

    override func setUp() {
        super.setUp()
        self.urlSessionConfig = APIStubbedTestCase.stubbedURLSessionConfig()
        // Use a memory-only URLCache to isolate tests from each other's disk cache
        self.urlSessionConfig.urlCache = URLCache(memoryCapacity: 5_000_000, diskCapacity: 0)
        self.analyticsClient = STPAnalyticsClient()
        self.rm = DownloadManager(urlSessionConfiguration: urlSessionConfig, analyticsClient: analyticsClient, isTesting: true)
        self.rm.resetCache()
    }

    func testURLCacheConfiguration() {
        // Use a fresh config without a pre-set URLCache to test the default in-production case
        let defaultConfig = APIStubbedTestCase.stubbedURLSessionConfig()
        _ = DownloadManager(urlSessionConfiguration: defaultConfig, analyticsClient: analyticsClient)
        let configurationUrlCache = defaultConfig.urlCache

        XCTAssertNotNil(configurationUrlCache)
        XCTAssertEqual(configurationUrlCache?.memoryCapacity, 5_000_000)
        XCTAssertEqual(configurationUrlCache?.diskCapacity, 30_000_000)
    }

    func testDownloadImageWithoutUpdateHandler_validImage() {
        let imageData = validImageData()
        stub(condition: { request in
            return request.url?.path.contains("/validImage.png") ?? false
        }) { _ in
            return HTTPStubsResponse(data: imageData, statusCode: 200, headers: nil)
        }
        // Downloading an image the first time...
        let firstDownloadExpectation = expectation(description: "First download completed")
        var image1_final: UIImage!
        let image1_initial = rm.downloadImage(url: validURL, placeholder: nil) { _image in
            image1_final = _image
            firstDownloadExpectation.fulfill()
        }
        // ...should return a placeholder...
        XCTAssertEqual(image1_initial.size, placeholderImageSize)
        // ...and call the completion with the image.
        waitForExpectations(timeout: 1)
        XCTAssertEqual(image1_final.size, validImageSize)

        // Calling `downloadImage` a second time...
        let image2 = rm.downloadImage(url: validURL, placeholder: nil, updateHandler: nil)
        // ...should return the cached image
        XCTAssertEqual(image2, image1_final)
    }

    func testDownloadImageWithoutUpdateHandler_invalidImage() {
        stub(condition: { request in
            return request.url?.path.contains("/invalidImage.png") ?? false
        }) { _ in
            return HTTPStubsResponse(error: NotFoundError())
        }

        // Downloading an invalid image the first time...
        let firstDownloadExpectation = expectation(description: "First download completed")
        firstDownloadExpectation.isInverted = true
        let image1_initial = rm.downloadImage(url: invalidURL, placeholder: nil) { _ in
            firstDownloadExpectation.fulfill()
        }
        // ...should return a placeholder...
        XCTAssertEqual(image1_initial.size, placeholderImageSize)
        // ...without calling the update handler.
        waitForExpectations(timeout: 1)

        // Calling `downloadImage` a second time...
        let image2 = rm.downloadImage(url: validURL, placeholder: nil, updateHandler: nil)
        // ...should continue to return the placeholder
        XCTAssertEqual(image2.size, placeholderImageSize)
    }

    func testAsync_validImage() {
        let expected_imageUpdaterCalled = expectation(description: "updateHandler is called")

        stub(condition: { request in
            return request.url?.path.contains("/validImage.png") ?? false
        }) { _ in
            return HTTPStubsResponse(data: self.validImageData(), statusCode: 200, headers: nil)
        }

        let image = rm.downloadImage(
            url: validURL, placeholder: nil,
            updateHandler: { image in
                XCTAssertEqual(image.size, self.validImageSize)
                expected_imageUpdaterCalled.fulfill()
            }
        )

        XCTAssertEqual(image.size, placeholderImageSize)
        wait(for: [expected_imageUpdaterCalled], timeout: 1.0)
    }

    func testAsync_invalidImage() {
        let expected = expectation(description: "updateHandler should not be called")
        expected.isInverted = true
        stub(condition: { request in
            return request.url?.path.contains("/invalidImage.png") ?? false
        }) { _ in
            return HTTPStubsResponse(error: NotFoundError())
        }

        let image = rm.downloadImage(
            url: invalidURL, placeholder: nil,
            updateHandler: { image in
                XCTAssertEqual(image.size, self.validImageSize)
                expected.fulfill()
            }
        )

        XCTAssertEqual(image.size, placeholderImageSize)
        waitForExpectations(timeout: 0.1)
    }

    func testAsync_validImage_avoidDeadLockInCallback() {
        let expected_imageUpdater1 = expectation(description: "updateHandler for first image")
        let expected_imageUpdater2 = expectation(description: "updateHandler for second image")

        stub(condition: { request in
            return request.url?.path.contains("/validImage.png") ?? false
        }) { _ in
            return HTTPStubsResponse(data: self.validImageData(), statusCode: 200, headers: nil)
        }

        stub(condition: { request in
            return request.url?.path.contains("/validImage2.png") ?? false
        }) { _ in
            return HTTPStubsResponse(data: self.validImageData2(), statusCode: 200, headers: nil)
        }

        let image = rm.downloadImage(
            url: validURL, placeholder: nil,
            updateHandler: { cb_image1 in
                XCTAssertEqual(cb_image1.size, self.validImageSize)
                expected_imageUpdater1.fulfill()
                let image2 = self.rm.downloadImage(
                    url: self.validURL2, placeholder: nil,
                    updateHandler: { cb_image2 in
                        XCTAssertEqual(cb_image2.size, self.validImageSize2)
                        expected_imageUpdater2.fulfill()
                    }
                )
                XCTAssertEqual(image2.size, self.placeholderImageSize)
            }
        )

        XCTAssertEqual(image.size, placeholderImageSize)
        wait(for: [expected_imageUpdater1], timeout: 1.0)
        wait(for: [expected_imageUpdater2], timeout: 1.0)

    }

    func testConcurrentDownloadsForSameURL() {
        let downloadExpectation = expectation(description: "Download image concurrently")
        downloadExpectation.expectedFulfillmentCount = 3 // Assuming 3 concurrent requests

        stub(condition: isHost("js.stripe.com") && isPath("/validImage.png")) { _ in
            return HTTPStubsResponse(data: self.validImageData(), statusCode: 200, headers: nil).responseTime(0.05) // Simulate network delay
        }

        // Start 3 concurrent download tasks for the same URL
        DispatchQueue.concurrentPerform(iterations: 3) { _ in
            _  = self.rm.downloadImage(url: self.validURL, placeholder: nil) { image in
                XCTAssertEqual(image.size, self.validImageSize, "Downloaded image size should match the expected size")
                downloadExpectation.fulfill()
            }
        }

        waitForExpectations(timeout: 5)
    }

    func testImageNamefromURL() {
        let img0 = URL(string: "http://js.stripe.com/icon0.png")!.lastPathComponent
        XCTAssertEqual(img0, "icon0.png")

        let img1 = URL(string: "http://js.stripe.com/icon1.png?key1=value1")!.lastPathComponent
        XCTAssertEqual(img1, "icon1.png")
    }

    func testBadNetworkResponse() throws {
        stub(condition: { request in
            return request.url == self.validURL
        }) { _ in
            return HTTPStubsResponse(error: NSError(domain: NSURLErrorDomain, code: NSURLErrorFileDoesNotExist))
        }

        let placeholder = rm.imagePlaceHolder()
        let image = rm.downloadImage(url: validURL, placeholder: placeholder, updateHandler: { _ in })
        XCTAssertEqual(image, placeholder)

        // Wait a beat for the error analytic to get sent.
        wait(seconds: 0.1)
        // Validate analytic
        let firstAnalytic = try XCTUnwrap(analyticsClient._testLogHistory.first)
        XCTAssertEqual("stripepaymentsheet.downloadmanager.error", firstAnalytic["event"] as? String)
        XCTAssertEqual("-1100", firstAnalytic["error_code"] as? String)
        XCTAssertEqual(NSURLErrorDomain, firstAnalytic["error_type"] as? String)
        XCTAssertEqual(self.validURL.absoluteString, firstAnalytic["url"] as? String)
    }

    func testInvalidImageData() throws {
        stub(condition: { request in
            return request.url == self.validURL
        }) { _ in
            return HTTPStubsResponse(data: Data("invalid image data".utf8), statusCode: 200, headers: nil)
        }

        let placeholder = rm.imagePlaceHolder()
        let image = rm.downloadImage(url: validURL, placeholder: placeholder, updateHandler: { _ in })

        XCTAssertEqual(image, placeholder)
        // Wait a beat for the error analytic to get sent.
        wait(seconds: 0.1)

        // Validate analytic
        let firstAnalytic = try XCTUnwrap(analyticsClient._testLogHistory.first)
        XCTAssertEqual("stripepaymentsheet.downloadmanager.error", firstAnalytic["event"] as? String)
        XCTAssertEqual("failedToMakeImageFromData", firstAnalytic["error_code"] as? String)
        XCTAssertEqual("StripePaymentSheet.DownloadManager.Error", firstAnalytic["error_type"] as? String)
        XCTAssertEqual(self.validURL.absoluteString, firstAnalytic["url"] as? String)
    }

    func testAsyncThrowsAPISuccess() async throws {
        stub(condition: { request in
            return request.url?.path.contains("/validImage.png") ?? false
        }) { _ in
            return HTTPStubsResponse(data: self.validImageData(), statusCode: 200, headers: nil)
        }

        do {
            let image = try await rm.downloadImage(url: validURL)
            XCTAssertEqual(image.size, self.validImageSize)
        } catch {
            throw error
        }
    }

    func testAsyncThrowsAPIFailure() async throws {
        stub(condition: { request in
            return request.url == self.validURL
        }) { _ in
            return HTTPStubsResponse(error: NSError(domain: NSURLErrorDomain, code: NSURLErrorFileDoesNotExist))
        }

        await XCTAssertThrowsErrorAsync(_ = try await self.rm.downloadImage(url: self.validURL))

        // Wait a beat for the error analytic to get sent.
        try await Task.sleep(nanoseconds: 100_000_000)

        // Perform the same checks as `testBadNetworkResponse()`.
        let firstAnalytic = try XCTUnwrap(analyticsClient._testLogHistory.first)
        XCTAssertEqual("stripepaymentsheet.downloadmanager.error", firstAnalytic["event"] as? String)
        XCTAssertEqual("-1100", firstAnalytic["error_code"] as? String)
        XCTAssertEqual(NSURLErrorDomain, firstAnalytic["error_type"] as? String)
        XCTAssertEqual(self.validURL.absoluteString, firstAnalytic["url"] as? String)
    }

    // MARK: - Disk cache promotion tests

    func testDiskCachePromotion_returnsImageInsteadOfPlaceholder() {
        let imageData = validImageData()
        // Seed the URLCache with valid image data
        seedURLCache(url: validURL, data: imageData)

        // imageCache is empty, but URLCache has data — should promote and validImage
        let image = rm.downloadImage(url: validURL, placeholder: nil, updateHandler: nil)
        XCTAssertEqual(image.size, validImageSize)
    }

    func testDiskCachePromotion_noPromotionWhenDiskCacheEmpty() {
        // Both caches are empty — should return the placeholder
        let image = rm.downloadImage(url: validURL, placeholder: nil, updateHandler: nil)
        XCTAssertEqual(image.size, placeholderImageSize)
    }

    func testDiskCachePromotion_promotedImageIsCachedForSubsequentCalls() {
        let imageData = validImageData()
        // Seed the URLCache
        seedURLCache(url: validURL, data: imageData)

        // First call promotes from disk cache
        let image1 = rm.downloadImage(url: validURL, placeholder: nil, updateHandler: nil)
        XCTAssertEqual(image1.size, validImageSize)

        // Clear the URLCache — only in-memory imageCache should have the image now
        urlSessionConfig.urlCache?.removeAllCachedResponses()

        // Second call should still return the same image from imageCache
        let image2 = rm.downloadImage(url: validURL, placeholder: nil, updateHandler: nil)
        XCTAssertEqual(image2.pngData(), image1.pngData())
    }

    func testDiskCachePromotion_invalidDataReturnsPlaceholder() {
        // Seed the URLCache with invalid image data
        seedURLCache(url: validURL, data: Data("not an image".utf8))

        // Should fail to decode and return placeholder
        let image = rm.downloadImage(url: validURL, placeholder: nil, updateHandler: nil)
        XCTAssertEqual(image.size, placeholderImageSize)
    }

    // MARK: - Request deduplication tests

    func testDownloadImageWithUpdateHandler_downloadedImageIsReturnedWithoutRefetching() {
        // Given an image that has been downloaded once
        let requestCount = stubValidImage(responseTime: 0)
        let firstDownload = expectation(description: "First download completed")
        _ = rm.downloadImage(url: validURL, placeholder: nil) { _ in firstDownload.fulfill() }
        wait(for: [firstDownload], timeout: 1)

        // When it's requested again with an updateHandler, as a re-rendered row does
        let secondUpdate = expectation(description: "updateHandler isn't called for a cached image")
        secondUpdate.isInverted = true
        let image = rm.downloadImage(url: validURL, placeholder: nil) { _ in secondUpdate.fulfill() }

        // Then the cached image is returned immediately, without another request or update
        XCTAssertEqual(image.size, validImageSize)
        wait(for: [secondUpdate], timeout: 0.2)
        XCTAssertEqual(requestCount.value, 1)
    }

    func testDownloadImageWithUpdateHandler_concurrentCallsShareOneRequest() {
        // Given a slow CDN
        let requestCount = stubValidImage(responseTime: 0.2)
        let updates = expectation(description: "Every caller gets the image")
        updates.expectedFulfillmentCount = 5

        // When the same URL is requested five times while the first download is in flight
        for _ in 0..<5 {
            let image = rm.downloadImage(url: validURL, placeholder: nil) { image in
                XCTAssertEqual(image.size, self.validImageSize)
                updates.fulfill()
            }
            XCTAssertEqual(image.size, placeholderImageSize)
        }

        // Then one request serves every caller
        wait(for: [updates], timeout: 2)
        XCTAssertEqual(requestCount.value, 1)
    }

    func testAsyncAndUpdateHandlerCallsShareOneRequest() async throws {
        // Given a slow CDN, and a download started with an updateHandler
        let requestCount = stubValidImage(responseTime: 0.2)
        let update = expectation(description: "updateHandler is called")
        _ = rm.downloadImage(url: validURL, placeholder: nil) { _ in update.fulfill() }

        // When the async API asks for the same URL while it's in flight
        let rm = self.rm!
        let task1 = Task { try await rm.downloadImage(url: self.validURL) }
        let task2 = Task { try await rm.downloadImage(url: self.validURL) }
        let images = [try await task1.value, try await task2.value]

        // Then both get the image from the one request
        XCTAssertEqual(images.map(\.size), [validImageSize, validImageSize])
        await fulfillment(of: [update], timeout: 2)
        XCTAssertEqual(requestCount.value, 1)
    }

    func testDiskCachedImageIsRefreshedOncePerProcess() {
        // Given an image only in the URL cache, which may be stale
        let requestCount = stubValidImage(responseTime: 0)
        seedURLCache(url: validURL, data: validImageData2())

        // When it's requested with an updateHandler
        let refreshed = expectation(description: "The disk-cached image is refreshed")
        let image1 = rm.downloadImage(url: validURL, placeholder: nil) { image in
            XCTAssertEqual(image.size, self.validImageSize)
            refreshed.fulfill()
        }

        // Then the disk-cached image is returned immediately, and refreshed from the network
        XCTAssertEqual(image1.size, validImageSize2)
        wait(for: [refreshed], timeout: 1)
        XCTAssertEqual(requestCount.value, 1)

        // ...and requesting it again returns the refreshed image without another request
        let image2 = rm.downloadImage(url: validURL, placeholder: nil) { _ in XCTFail("Shouldn't refetch") }
        XCTAssertEqual(image2.size, validImageSize)
        wait(seconds: 0.2)
        XCTAssertEqual(requestCount.value, 1)
    }

    func testFailedDownloadIsRetried() {
        // Given a CDN that fails the first request, then succeeds
        let requestCount = Counter()
        let imageData = validImageData()
        stub(condition: { $0.url == self.validURL }) { _ in
            requestCount.increment() == 1
                ? HTTPStubsResponse(error: NotFoundError())
                : HTTPStubsResponse(data: imageData, statusCode: 200, headers: nil)
        }
        let failedUpdate = expectation(description: "updateHandler isn't called for a failed download")
        failedUpdate.isInverted = true
        _ = rm.downloadImage(url: validURL, placeholder: nil) { _ in failedUpdate.fulfill() }
        wait(for: [failedUpdate], timeout: 0.2)

        // When the image is requested again
        let retriedUpdate = expectation(description: "The retry calls updateHandler")
        let image = rm.downloadImage(url: validURL, placeholder: nil) { image in
            XCTAssertEqual(image.size, self.validImageSize)
            retriedUpdate.fulfill()
        }

        // Then it's downloaded again rather than the failure being remembered
        XCTAssertEqual(image.size, placeholderImageSize)
        wait(for: [retriedUpdate], timeout: 1)
        XCTAssertEqual(requestCount.value, 2)
    }

    func testDownloadStartedBeforeResetDoesNotChangeTheResetState() {
        // Given a slow CDN, a download started before a reset, and a second download started after it
        let requestCount = stubValidImage(responseTime: 0.5)
        _ = rm.downloadImage(url: validURL, placeholder: nil) { _ in }
        rm.resetCache()
        wait(seconds: 0.2)
        let secondDownload = expectation(description: "The download started after the reset completes")
        _ = rm.downloadImage(url: validURL, placeholder: nil) { _ in secondDownload.fulfill() }

        // When the first download finishes while the second is still in flight, and the URL is requested again
        waitWithoutOtherExpectations(seconds: 0.4)
        let thirdUpdate = expectation(description: "The third call joins the second download")
        _ = rm.downloadImage(url: validURL, placeholder: nil) { _ in thirdUpdate.fulfill() }

        // Then the stale download neither marked the image as downloaded nor dropped the second download, so the third call joins it
        wait(for: [secondDownload, thirdUpdate], timeout: 2)
        XCTAssertEqual(requestCount.value, 2)
    }

    // MARK: - Helper functions

    /// Unlike `wait(seconds:)`, doesn't also wait for the test's other expectations.
    private func waitWithoutOtherExpectations(seconds: TimeInterval) {
        let delay = expectation(description: "Wait for \(seconds) seconds")
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { delay.fulfill() }
        wait(for: [delay], timeout: seconds + 1)
    }

    final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        var value: Int { lock.withLock { count } }
        /// Increments the count and returns the new value.
        @discardableResult func increment() -> Int { lock.withLock { count += 1; return count } }
    }

    /// Stubs `validURL` with `validImageData()` and returns a counter of the requests it receives.
    private func stubValidImage(responseTime: TimeInterval) -> Counter {
        let requestCount = Counter()
        let imageData = validImageData()
        stub(condition: { $0.url == self.validURL }) { _ in
            requestCount.increment()
            return HTTPStubsResponse(data: imageData, statusCode: 200, headers: nil).responseTime(responseTime)
        }
        return requestCount
    }

    private func seedURLCache(url: URL, data: Data) {
        let request = URLRequest(url: url)
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
        let cachedResponse = CachedURLResponse(response: response, data: data)
        urlSessionConfig.urlCache?.storeCachedResponse(cachedResponse, for: request)
    }

    private func validImageData() -> Data {
        return generateUIImage(size: validImageSize).pngData()!
    }

    private func validImageData2() -> Data {
        return generateUIImage(size: validImageSize2).pngData()!
    }

    private func generateUIImage(size: CGSize) -> UIImage {
        let rect = CGRect(x: 0, y: 0, width: size.width, height: size.height)
        UIGraphicsBeginImageContextWithOptions(size, false, 0.0)
        UIColor.clear.set()
        UIRectFill(rect)
        let image = UIGraphicsGetImageFromCurrentImageContext()
        UIGraphicsEndImageContext()
        return image!
    }
    struct NotFoundError: Error {}
}
