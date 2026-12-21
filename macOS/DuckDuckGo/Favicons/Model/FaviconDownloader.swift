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

    /// Maximum allowed size for favicon downloads (1MB)
    static nonisolated let maxFaviconSize: Int64 = 1024 * 1024
    private static nonisolated let faviconDownloadTimeout: TimeInterval = 15

    private var pendingDownloads: [WKDownload: FaviconDownloadTask] = [:]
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
                let task = FaviconDownloadTask(url: url, completion: { continuation.resume(with: $0) }) { didCancel in
                    download.delegate = nil
                    download.cancel { _ in didCancel() }
                }
                // The task observes the download progress itself, so a deferred cancel and the temporary file
                // cleanup still happen if this downloader is deallocated while the download is in flight.
                task.observeProgress(of: download.progress)
                task.onFinish = { [weak self] in
                    self?.pendingDownloads[download] = nil
                }
                pendingDownloads[download] = task
                download.delegate = self

                if Task.isCancelled {
                    task.requestCancellation()
                }
            }
        } onCancel: {
            DispatchQueue.main.asyncOrNow {
                self.pendingDownloads[download]?.requestCancellation()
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

    deinit {
        let tasks = Array(pendingDownloads.values)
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

        return pendingDownloads[download]?.provideDestination(destinationURL)
    }

    func downloadDidFinish(_ download: WKDownload) {
        pendingDownloads[download]?.didFinish()
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        pendingDownloads[download]?.didFail(with: error)
    }
}

/// Tracks one favicon `WKDownload` from start to finish.
///
/// The caller is completed exactly once. `cancel()` is only sent to WebKit once data is arriving:
/// after WebKit gets a destination URL, the Network process creates the file and reports it back to the
/// UI process. If the download was cancelled in between, that report arrives for a download the UI process
/// no longer knows, and WebKit terminates the Network process. So an earlier cancellation completes the
/// caller straight away and either declines the destination or waits for the first bytes before cancelling.
///
/// The task observes the download progress itself and keeps itself alive until it is finished, so the deferred
/// cancel and the temporary file cleanup do not depend on the `FaviconDownloader` that started the download.
@MainActor
final class FaviconDownloadTask {

    enum State: Equatable {
        case awaitingDestination
        case destinationProvided(URL)
        case receivingData(URL)
        case finished
    }

    let url: URL
    private(set) var state: State = .awaitingDestination {
        didSet {
            guard state == .finished, oldValue != .finished else { return }
            didEnterFinishedState()
        }
    }
    private(set) var isCancellationRequested = false
    private var deferredCancelFallback: DispatchWorkItem?
    /// Called once when the task is finished.
    var onFinish: (() -> Void)?
    private var completion: ((Result<Data, Error>) -> Void)?
    private var progressObservation: NSKeyValueObservation?
    private let deferredCancelTimeout: TimeInterval
    /// Cancels the underlying download and calls the passed closure when WebKit has cancelled it.
    private let cancelDownload: (_ didCancel: @escaping () -> Void) -> Void

    /// - Parameter deferredCancelTimeout: how long a cancellation waits for the first bytes. It has to be longer
    ///   than the request timeout, after which WebKit has long since created the destination file.
    init(url: URL,
         deferredCancelTimeout: TimeInterval = 30,
         completion: @escaping (Result<Data, Error>) -> Void,
         cancelDownload: @escaping (_ didCancel: @escaping () -> Void) -> Void) {
        self.url = url
        self.deferredCancelTimeout = deferredCancelTimeout
        self.completion = completion
        self.cancelDownload = cancelDownload
    }

    /// Starts tracking the first received bytes and the size limit. The observation retains the task until it is finished.
    func observeProgress(of progress: Progress) {
        progressObservation = progress.observe(\.completedUnitCount) { [self] progress, _ in
            let completedUnitCount = progress.completedUnitCount
            DispatchQueue.main.asyncOrNow {
                self.progressDidChange(completedUnitCount: completedUnitCount)
            }
        }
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
            scheduleDeferredCancelFallback()
        case .destinationProvided:
            // WebKit may still be creating the destination file: cancel when the first bytes arrive.
            scheduleDeferredCancelFallback()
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
        guard completedUnitCount > 0 else { return }

        if case .destinationProvided(let destinationURL) = state {
            state = .receivingData(destinationURL)
            if isCancellationRequested {
                cancelNow()
            }
        }

        guard completedUnitCount > FaviconDownloader.maxFaviconSize else { return }
        Logger.favicons.debug("FaviconDownloader: Cancelling favicon download - \(completedUnitCount) bytes exceeds limit of \(FaviconDownloader.maxFaviconSize) bytes")
        requestCancellation()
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

    /// A deferred cancel needs the first bytes or a delegate callback to complete. When the downloader is gone neither
    /// may ever come, so after the timeout the download is cancelled and its file removed regardless.
    private func scheduleDeferredCancelFallback() {
        guard deferredCancelFallback == nil else { return }
        let fallback = DispatchWorkItem { [weak self] in
            self?.runDeferredCancelFallback()
        }
        deferredCancelFallback = fallback
        DispatchQueue.main.asyncAfter(deadline: .now() + deferredCancelTimeout, execute: fallback)
    }

    private func runDeferredCancelFallback() {
        switch state {
        case .awaitingDestination:
            // No destination was ever handed over, so cancelling is safe.
            state = .finished
            cancelDownload {}
        case .destinationProvided(let destinationURL):
            state = .receivingData(destinationURL)
            try? FileManager.default.removeItem(at: destinationURL)
            cancelNow()
        case .receivingData, .finished:
            break
        }
    }

    private func didEnterFinishedState() {
        deferredCancelFallback?.cancel()
        deferredCancelFallback = nil
        progressObservation?.invalidate()
        progressObservation = nil
        let onFinish = onFinish
        self.onFinish = nil
        onFinish?()
    }

    private func complete(with result: Result<Data, Error>) {
        guard let completion else { return }
        self.completion = nil
        completion(result)
    }
}
