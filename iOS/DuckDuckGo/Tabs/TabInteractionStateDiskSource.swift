//
//  TabInteractionStateDiskSource.swift
//  DuckDuckGo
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
import Foundation
import os.log

import Core
import PixelKit

protocol TabInteractionStateSource {
    func saveState(_ state: Any?, for tab: Tab)
    func popLastStateForTab(_ tab: Tab) -> Data?
    func removeStateForTab(_ tab: Tab)
    func removeAll(excluding excludedTabs: [Tab]) -> Result<Void, Error>
    func urlsToRemove(excluding excludedTabs: [Tab]) -> Result<[URL], Error>
    func removeStates(at urls: [URL], isCancelled: (() -> Bool)?) -> Result<Void, Error>
}

protocol TabInteractionStateSourceDebugging {
    func allCacheFiles() throws -> [URL]
}

final class TabInteractionStateDiskSource: TabInteractionStateSource, TabInteractionStateSourceDebugging {
    private let fileManager: FileManager
    private let interactionStateCacheLocation: URL
    private let pixelFiring: (any PixelKitFiring)?

    init?(fileManager: FileManager = .default,
          pixelFiring: (any PixelKitFiring)? = PixelKit.shared) {
        self.fileManager = fileManager
        self.pixelFiring = pixelFiring

        guard let cachesUrl = fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first else {
            pixelFiring?.fire(Pixel.Event.tabInteractionStateSourceMissingRootDirectory)
            return nil
        }
        let interactionStateLocation = cachesUrl
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? Constant.fallbackBundleIdentifier)
            .appendingPathComponent(Constant.interactionDirectoryName)

        var isDirectory: ObjCBool = false
        var fileExists = fileManager.fileExists(atPath: interactionStateLocation.path, isDirectory: &isDirectory)
        if fileExists, !isDirectory.boolValue {
            // We have file instead of directory, remove the file and create dir.
            if (try? fileManager.removeItem(at: interactionStateLocation)) != nil {
                fileExists = false
            }
        }

        if !fileExists {
            try? fileManager.createDirectory(at: interactionStateLocation, withIntermediateDirectories: true)
        }

        self.interactionStateCacheLocation = interactionStateLocation
    }

    func saveState(_ state: Any?, for tab: Tab) {
        guard let stateData = state as? Data else { return }

        let tabCacheLocation = cacheLocationForTab(tab)

        Logger.tabInteractionStateSource.debug("Saving interaction state for tab \(tab.uid)...")
        do {
            guard let cacheData = try cacheData(for: tab, state: stateData) else {
                removeStateForTab(tab)
                return
            }
            try cacheData.write(to: tabCacheLocation, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            Logger.tabInteractionStateSource.debug("Saved interaction state for tab \(tab.uid)")
        } catch {
            Logger.tabInteractionStateSource.error("Interaction state for tab \(tab.uid) failed. Error: \(error.localizedDescription)")

            // Remove existing file (if present) in case write failed to prevent loading outdated state.
            removeStateForTab(tab)

            pixelFiring?.fire(Pixel.Event.tabInteractionStateSourceFailedToWrite.withError(error),
                             options: .parameters(["dataSizeBytes": TabInteractionStateDataSizeBucket(dataSize: stateData.count).value]))
        }
    }

    func popLastStateForTab(_ tab: Tab) -> Data? {
        let tabCacheLocation = cacheLocationForTab(tab)

        guard let stateData = try? Data(contentsOf: tabCacheLocation) else {
            Logger.tabInteractionStateSource.debug("No interaction state found for tab \(tab.uid)")
            return nil
        }

        Logger.tabInteractionStateSource.debug("Interaction state found for tab \(tab.uid)")

        removeStateForTab(tab)

        guard stateData.starts(with: PDFSessionState.header) else { return stateData }
        let payload = Data(stateData.dropFirst(PDFSessionState.header.count))
        guard let saved = try? PropertyListDecoder().decode(PDFSessionState.self, from: payload) else { return nil }
        if tab.externalPDF == nil {
            tab.externalPDF = ExternalPDF(sessionBookmark: saved.bookmark)
        }
        tab.externalPDFSessionBookmark = saved.bookmark
        tab.externalPDFHistoryHost = saved.historyHost
        return saved.interactionState
    }

    private func cacheData(for tab: Tab, state: Data) throws -> Data? {
        guard tab.externalPDF != nil || tab.externalPDFSessionBookmark != nil else { return state }
        guard tab.link?.url.isFileURL == false,
              let bookmark = tab.externalPDFSessionBookmark ?? tab.externalPDF?.makeSessionBookmark() else { return nil }
        tab.externalPDFSessionBookmark = bookmark

        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        return try PDFSessionState.header + encoder.encode(PDFSessionState(interactionState: state, bookmark: bookmark,
                                                                          historyHost: tab.externalPDFHistoryHost))
    }

    func removeStateForTab(_ tab: Tab) {
        let tabCacheLocation = cacheLocationForTab(tab)
        try? fileManager.removeItem(at: tabCacheLocation)
    }

    func removeAll(excluding excludedTabs: [Tab]) -> Result<Void, Error> {
        let urlsResult = urlsToRemove(excluding: excludedTabs)
        switch urlsResult {
        case .success(let urls):
            return removeStates(at: urls)
        case .failure(let error):
            return .failure(error)
        }
    }

    func urlsToRemove(excluding excludedTabs: [Tab]) -> Result<[URL], Error> {
        do {
            let allCacheFiles = try allCacheFiles()
            let excludedUIDs = Set(excludedTabs.compactMap { $0.uid })
            let urls = allCacheFiles.filter { file in
                !excludedUIDs.contains(file.lastPathComponent)
            }
            return .success(urls)
        } catch {
            return .failure(error)
        }
    }

    func removeStates(at urls: [URL], isCancelled: (() -> Bool)? = nil) -> Result<Void, Error> {
        var encounteredError: Error?
        for url in urls {
            if isCancelled?() == true {
                break
            }
            do {
                try fileManager.removeItem(at: url)
            } catch {
                encounteredError = error
            }
        }
        if let error = encounteredError {
            return .failure(error)
        }
        return .success(())
    }

    func allCacheFiles() throws -> [URL] {
        try fileManager.contentsOfDirectory(at: interactionStateCacheLocation, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
    }

    private func cacheLocationForTab(_ tab: Tab) -> URL {
        interactionStateCacheLocation.appendingPathComponent(tab.uid)
    }

    private enum Constant {
        static let interactionDirectoryName = "webview-interaction"
        static let fallbackBundleIdentifier = "com.duckduckgo.mobile.ios"
    }

    private struct PDFSessionState: Codable {
        static let header = Data("DDG-PDF-SESSION-1\n".utf8)

        let interactionState: Data
        let bookmark: Data
        let historyHost: String?
    }
}

private extension Logger {
    static var tabInteractionStateSource: Logger = { Logger(subsystem: "TabInteractionStateSource", category: "") }()
}

private struct TabInteractionStateDataSizeBucket {

    let value: String

    init(dataSize: Int) {

        switch dataSize {
        case 0:
            value = "0"
        case ...256:
            value = "<256"
        case ...16000:
            value = "<16000"
        case ...1000000:
            value = "<1000000"
        case ...100000000:
            value = "<100000000"
        default:
            value = "more"
        }
    }
}

enum TabInteractionStatePixel: PixelKit.Event {
    var platformSuffixPolicy: PixelKitPlatformSuffixPolicy { .legacyBeforeFrequencySuffix }

    case interactionStateFailedToRestore
    case interactionStateFailedToRestoreDaily

    var name: String {
        switch self {
        case .interactionStateFailedToRestore:
            return "m_d_tab-interaction-state_failed-to-restore"
        case .interactionStateFailedToRestoreDaily:
            return "m_d_tab-interaction-state_failed-to-restore_daily"
        }
    }

    var parameters: [String: String]? { nil }

    var standardParameters: [PixelKitStandardParameter]? { nil }

    var namePrefix: PixelKitNamePrefix { .none }
}
