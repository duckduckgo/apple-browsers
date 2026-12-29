//
//  FaviconImageFetcherTests.swift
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
import LinkPresentation
import Testing
@testable import DuckDuckGo

@Suite("Favicon image fetcher Link Presentation errors")
struct FaviconImageFetcherTests {

    @available(iOS 16, macOS 13, *)
    @Test("Timed out and cancelled fetches count as unreachable", .timeLimit(.minutes(1)))
    func timeoutsAndCancellationsAreUnreachable() {
        #expect(DefaultFaviconImageFetcher.isUnreachable(LPError(.metadataFetchTimedOut)))
        #expect(DefaultFaviconImageFetcher.isUnreachable(LPError(.metadataFetchCancelled)))
    }

    @available(iOS 16, macOS 13, *)
    @Test("A failed fetch caused by a network error counts as unreachable", .timeLimit(.minutes(1)))
    func networkFailureIsUnreachable() {
        let networkError = NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet)
        let error = NSError(domain: LPErrorDomain,
                            code: LPError.Code.metadataFetchFailed.rawValue,
                            userInfo: [NSUnderlyingErrorKey: networkError])

        #expect(DefaultFaviconImageFetcher.isUnreachable(error))
    }

    @available(iOS 16, macOS 13, *)
    @Test("A failed fetch without a network error means the site has no usable icon", .timeLimit(.minutes(1)))
    func otherFailureIsNotUnreachable() {
        #expect(!DefaultFaviconImageFetcher.isUnreachable(LPError(.metadataFetchFailed)))
    }

}
