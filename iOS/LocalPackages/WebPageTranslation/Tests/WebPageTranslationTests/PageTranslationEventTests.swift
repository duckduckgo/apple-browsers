//
//  PageTranslationEventTests.swift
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
import Testing
@testable import WebPageTranslation

@Suite
struct PageTranslationEventTests {

    @available(iOS 16, macOS 13, *)
    @Test("a download error is classified by its cause, looking through underlying errors", .timeLimit(.minutes(1)))
    func downloadFailureReasons() {
        typealias Reason = PageTranslationEvent.DownloadFailureReason
        let wrappedOffline = NSError(domain: "wrapper", code: 1, userInfo: [NSUnderlyingErrorKey: URLError(.notConnectedToInternet)])
        #expect(Reason(wrappedOffline) == .offline)
        #expect(Reason(CocoaError(.fileWriteOutOfSpace)) == .storage)
        #expect(Reason(ModelStoreError.httpStatus(file: "a", code: 404)) == .http)
        #expect(Reason(ModelStoreError.sizeMismatch(file: "a", expected: 1, actual: 2)) == .size)
        #expect(Reason(TranslationModelsError.decompressedSizeMismatch(file: "a")) == .size)
        #expect(Reason(ModelStoreError.hashMismatch(file: "a")) == .hash)
        #expect(Reason(TranslationModelsError.decompressedHashMismatch(file: "a")) == .hash)
        #expect(Reason(URLError(.timedOut)) == .other)
    }
}
