//
//  FaviconDownloader.swift
//
//  Copyright © 2024 DuckDuckGo. All rights reserved.
//
//  Licensed under the Apache License, Version 2.0 (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//  http://www.apache.org/licenses/LICENSE-2.0
//
//  Unless required by applicable law or agreed to in writing, software
//  distributed under the License is distributed on an "AS IS" BASIS,
//  WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
//  See the License for the specific language governing permissions and
//  limitations under the License.
//

import BrowserServicesKit
import Common
import ConcurrencyExtensions
import Foundation
import FoundationExtensions
import OSLog
import PrivacyConfig
import WebKit

/// Downloads favicons using WKDownload to avoid App Transport Security restrictions on HTTP URLs
@MainActor
final class FaviconDownloader: NSObject {

    private struct PendingDownload {
        let task: FaviconDownloadTask
        let progressObservation: NSKeyValueObservation
    }

    /// Maximum allowed size for favicon downloads (1MB)
    static nonisolated let maxFaviconSize: Int64 = 1024 * 1024
    private static nonisolated let faviconDownloadTimeout: TimeInterval = 15

    private var pendingDownloads: [WKDownload: PendingDownload] = [:]
    private let privacyConfigurationManager: PrivacyConfigurationManaging
    private lazy var faviconURLSession = URLSession(configuration: .ephemeral)

    nonisolated init(privacyConfigurationManager: PrivacyConfigurationManaging) {
        self.privacyConfigurationManager = privacyConfigurationManager
        super.init()
    }

    /// Downloads a favicon from the given URL using the provided webView (if available)
    func download(from url: URL, using webView: WKWebView?) async throws -> Data {
        try Task.checkCancellation()

        guard privacyConfigurationManager.privacyConfig.isSubfeatureEnabled(MacOSBrowserConfigSubfeature.faviconWKDownload, defaultValue: true) else {
            return try await faviconURLSession.data(from: url).0
        }
        return try await downloadUsingWKDownload(from: url, using: webView)
    }

    private func downloadUsingWKDownload(from url: URL, using webView: WKWebView?) async throws -> Data {
        // Use provided webView (to share session/cookies), or create a temporary one if needed
        let targetWebView = webView ?? createTemporaryWebView()
        let targetWebViewDescription = String(describing: ObjectIdentifier(targetWebView))
        Logger.favicons.debug(
            "FaviconDownloader: Starting WKDownload for \(url.shortDescription) using webView=\(targetWebViewDescription, privacy: .public)"
        )

        let request = URLRequest(url: url, timeoutInterval: Self.faviconDownloadTimeout)
        let download = await targetWebView.startDownload(using: request)
        let downloadDescription = String(describing: ObjectIdentifier(download))
        Logger.favicons.debug(
            "FaviconDownloader: Started WKDownload \(downloadDescription, privacy: .public) for \(url.shortDescription)"
        )

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let task = FaviconDownloadTask(url: url, completion: continuation.resume(with:)) { didCancel in
                    download.delegate = nil
                    download.cancel { _ in didCancel() }
                }
                // Observe progress to track the first received bytes and to cancel if download exceeds size limit
                let progressObservation = download.progress.observe(\.completedUnitCount) { [weak self, weak download] progress, _ in
                    let completedUnitCount = progress.completedUnitCount
                    DispatchQueue.main.asyncOrNow {
                        guard let self, let download else { return }
                        self.progressDidChange(for: download, completedUnitCount: completedUnitCount)
                    }
                }
                pendingDownloads[download] = PendingDownload(task: task, progressObservation: progressObservation)
                download.delegate = self

                if Task.isCancelled {
                    updateTask(for: download) { $0.requestCancellation() }
                }
            }
        } onCancel: {
            DispatchQueue.main.asyncOrNow {
                self.updateTask(for: download) { $0.requestCancellation() }
            }
        }
    }

    private func createTemporaryWebView() -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = self
        return webView
    }

    private func progressDidChange(for download: WKDownload, completedUnitCount: Int64) {
        updateTask(for: download) { task in
            task.progressDidChange(completedUnitCount: completedUnitCount)
            if completedUnitCount > Self.maxFaviconSize {
                Logger.favicons.debug("FaviconDownloader: Cancelling favicon download - \(completedUnitCount) bytes exceeds limit of \(Self.maxFaviconSize) bytes")
                task.requestCancellation()
            }
        }
    }

    /// Runs `body` on the download's task and forgets the download once the task is finished.
    @discardableResult
    private func updateTask<T>(for download: WKDownload, _ body: (FaviconDownloadTask) -> T) -> T? {
        guard let task = pendingDownloads[download]?.task else { return nil }
        let result = body(task)
        if task.state == .finished {
            pendingDownloads[download] = nil
        }
        return result
    }

    deinit {
        let tasks = pendingDownloads.values.map(\.task)
        DispatchQueue.main.asyncOrNow {
            for task in tasks {
                task.requestCancellation()
            }
        }
    }
}

extension FaviconDownloader: WKNavigationDelegate {

    nonisolated func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        preferences: WKWebpagePreferences,
        decisionHandler: @escaping (WKNavigationActionPolicy, WKWebpagePreferences) -> Void
    ) {
        // We're only using this WebView for downloads, not navigation
        decisionHandler(.cancel, preferences)
    }
}

extension FaviconDownloader: WKDownloadDelegate {

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String) async -> URL? {
        // Check size limit if Content-Length header is available
        if response.expectedContentLength > 0 && response.expectedContentLength > Self.maxFaviconSize {
            Logger.favicons.debug("FaviconDownloader: Rejecting favicon download - size \(response.expectedContentLength) exceeds limit of \(Self.maxFaviconSize) bytes")
            return nil
        }

        // Create a temporary file URL for the download
        let tempDirectory = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        let destinationURL = tempDirectory.appendingPathComponent(UUID().uuidString)

        return updateTask(for: download) { $0.provideDestination(destinationURL) } ?? nil
    }

    func downloadDidFinish(_ download: WKDownload) {
        updateTask(for: download) { $0.didFinish() }
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        updateTask(for: download) { $0.didFail(with: error) }
    }
}

/// Tracks one favicon `WKDownload` from start to finish.
///
/// The caller is completed exactly once. `cancel()` is only sent to WebKit once data is arriving:
/// after WebKit gets a destination URL, the Network process creates the file and reports it back to the
/// UI process. If the download was cancelled in between, that report arrives for a download the UI process
/// no longer knows, and WebKit terminates the Network process. So an earlier cancellation completes the
/// caller straight away and either declines the destination or waits for the first bytes before cancelling.
@MainActor
final class FaviconDownloadTask {

    enum State: Equatable {
        case awaitingDestination
        case destinationProvided(URL)
        case receivingData(URL)
        case finished
    }

    let url: URL
    private(set) var state: State = .awaitingDestination
    private(set) var isCancellationRequested = false
    private var completion: ((Result<Data, Error>) -> Void)?
    /// Cancels the underlying download and calls the passed closure when WebKit has cancelled it.
    private let cancelDownload: (_ didCancel: @escaping () -> Void) -> Void

    init(url: URL,
         completion: @escaping (Result<Data, Error>) -> Void,
         cancelDownload: @escaping (_ didCancel: @escaping () -> Void) -> Void) {
        self.url = url
        self.completion = completion
        self.cancelDownload = cancelDownload
    }

    /// Completes the caller with `error` and cancels the download as soon as it is safe to.
    func requestCancellation(with error: Error = URLError(.cancelled)) {
        complete(with: .failure(error))
        isCancellationRequested = true

        switch state {
        case .receivingData:
            cancelNow()
        case .awaitingDestination:
            // The destination decision will decline the download.
            break
        case .destinationProvided:
            // WebKit may still be creating the destination file: cancel when the first bytes arrive.
            break
        case .finished:
            break
        }
    }

    /// Returns the destination to hand to WebKit, or `nil` to decline the download when cancellation was requested.
    func provideDestination(_ destinationURL: URL) -> URL? {
        guard state == .awaitingDestination else { return nil }
        guard !isCancellationRequested else {
            state = .finished
            return nil
        }
        state = .destinationProvided(destinationURL)
        return destinationURL
    }

    func progressDidChange(completedUnitCount: Int64) {
        guard completedUnitCount > 0, case .destinationProvided(let destinationURL) = state else { return }
        state = .receivingData(destinationURL)
        if isCancellationRequested {
            cancelNow()
        }
    }

    func didFinish() {
        let previousState = state
        state = .finished

        let destinationURL: URL
        switch previousState {
        case .destinationProvided(let url), .receivingData(let url):
            destinationURL = url
        case .awaitingDestination:
            complete(with: .failure(CocoaError(.fileNoSuchFile)))
            return
        case .finished:
            return
        }
        defer {
            // Clean up the temporary file
            try? FileManager.default.removeItem(at: destinationURL)
        }
        guard !isCancellationRequested else { return }

        do {
            // Check actual file size
            let attributes = try FileManager.default.attributesOfItem(atPath: destinationURL.path)
            if let fileSize = attributes[.size] as? Int64, fileSize > FaviconDownloader.maxFaviconSize {
                Logger.favicons.debug("FaviconDownloader: Rejecting downloaded favicon - size \(fileSize) exceeds limit of \(FaviconDownloader.maxFaviconSize) bytes")
                throw URLError(.dataLengthExceedsMaximum, userInfo: [NSURLErrorKey: url])
            }
            complete(with: .success(try Data(contentsOf: destinationURL)))
        } catch {
            Logger.favicons.error("FaviconDownloader: Failed to read downloaded file: \(error.localizedDescription)")
            complete(with: .failure(error))
        }
    }

    func didFail(with error: Error) {
        let previousState = state
        state = .finished

        switch previousState {
        case .destinationProvided(let destinationURL), .receivingData(let destinationURL):
            // Clean up temporary file if it exists
            try? FileManager.default.removeItem(at: destinationURL)
        case .awaitingDestination:
            break
        case .finished:
            return
        }
        Logger.favicons.debug("FaviconDownloader: Download failed for \(self.url.shortDescription): \(error.localizedDescription)")
        complete(with: .failure(error))
    }

    private func cancelNow() {
        guard case .receivingData(let destinationURL) = state else { return }
        state = .finished
        cancelDownload {
            try? FileManager.default.removeItem(at: destinationURL)
        }
    }

    private func complete(with result: Result<Data, Error>) {
        guard let completion else { return }
        self.completion = nil
        completion(result)
    }
}
