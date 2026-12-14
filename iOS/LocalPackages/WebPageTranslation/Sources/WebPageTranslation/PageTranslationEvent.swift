//
//  PageTranslationEvent.swift
//  DuckDuckGo
//
//  Copyright © 2026 DuckDuckGo. All rights reserved.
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
import LocalModels

/// What translation reports for the app to measure. Never carries page text or URLs.
public enum PageTranslationEvent: Sendable {

    public enum Stage: String, Sendable {
        case extract
        case translate
        case apply
    }

    public enum Component: String, Sendable {
        case detector
        case translator
        case modelStore = "model-store"
    }

    public enum ManifestProblem: String, Sendable {
        /// Fetching failed and there's no saved copy.
        case fetch
        case save
    }

    public enum DownloadFailureReason: String, Sendable {
        case offline
        case storage
        /// The server answered with an error status.
        case http
        /// A file, downloaded or decompressed, had the wrong size.
        case size
        /// A file, downloaded or decompressed, didn't match its sha256.
        case hash
        case other

        /// Offline and a full disk are told apart the way the user's error message is.
        public init(_ error: Error) {
            switch PageTranslationFailure(downloadError: error) {
            case .offline: self = .offline
            case .notEnoughStorage: self = .storage
            case .downloadFailed, .translationFailed:
                switch error {
                case ModelStoreError.httpStatus: self = .http
                case ModelStoreError.sizeMismatch, TranslationModelsError.decompressedSizeMismatch: self = .size
                case ModelStoreError.hashMismatch, TranslationModelsError.decompressedHashMismatch: self = .hash
                default: self = .other
                }
            }
        }
    }

    /// `partial` when some of the page was written before the error.
    case translationFailed(stage: Stage, partial: Bool, pairID: String, error: Error)
    case downloadFailed(pairID: String, reason: DownloadFailureReason, error: Error)
    case setupFailed(Component, error: Error)
    case languageDetectionFailed(error: Error)
    case manifestUnavailable(ManifestProblem, error: Error?)
    /// A pair the manifest no longer lists couldn't be deleted.
    case modelDeleteFailed(pairID: String, error: Error)

    // Timings, in seconds. A translation's timings start once its pair is ready, so they leave out the download.
    case downloadCompleted(pairID: String, duration: TimeInterval)
    /// `coldEngine` when the model had to be loaded first, which the first batch's time includes.
    case viewportTranslated(pairID: String, duration: TimeInterval, coldEngine: Bool, units: Int)
    case pageTranslated(pairID: String, duration: TimeInterval, coldEngine: Bool, units: Int, written: Int)
    case modelLoaded(pairID: String, duration: TimeInterval)
}

public typealias PageTranslationEventReporter = @Sendable (PageTranslationEvent) -> Void
