//
//  SyncFailedPixelErrorTests.swift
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
import Networking
import Testing
@testable import DDGSync

@Suite("SyncFailedPixelError")
struct SyncFailedPixelErrorTests {

    @available(iOS 16, macOS 13, *)
    @Test("URLSession error keeps its identity and exposes the whole underlying chain", .timeLimit(.minutes(1)))
    func urlSessionError() throws {
        let cfNetworkError = NSError(domain: "kCFErrorDomainCFNetwork", code: -1005)
        let urlError = NSError(domain: NSURLErrorDomain, code: NSURLErrorNetworkConnectionLost, userInfo: [NSUnderlyingErrorKey: cfNetworkError])

        let error = APIRequest.Error.urlSession(urlError).syncFailedPixelError as NSError

        #expect(error.domain == "Networking.APIRequest.Error")
        #expect(error.code == 0)

        let underlying = try #require(error.userInfo[NSUnderlyingErrorKey] as? NSError)
        #expect(underlying.domain == "NSURLErrorDomain")
        #expect(underlying.code == -1005)

        let nested = try #require(underlying.userInfo[NSUnderlyingErrorKey] as? NSError)
        #expect(nested.domain == "kCFErrorDomainCFNetwork")
        #expect(nested.code == -1005)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Unexpected status code keeps its identity and exposes the status", .timeLimit(.minutes(1)))
    func unexpectedStatusCode() throws {
        let error = SyncError.unexpectedStatusCode(503).syncFailedPixelError as NSError

        #expect(error.domain == "DDGSync.SyncError")
        #expect(error.code == 1)

        let underlying = try #require(error.userInfo[NSUnderlyingErrorKey] as? NSError)
        #expect(underlying.domain == "HTTPStatus")
        #expect(underlying.code == 503)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Other errors are returned unchanged", .timeLimit(.minutes(1)))
    func otherErrors() {
        #expect(SyncError.noToken.syncFailedPixelError as? SyncError == .noToken)
        #expect(CustomError(value: 7).syncFailedPixelError as? CustomError == CustomError(value: 7))

        guard case APIRequest.Error.emptyData = APIRequest.Error.emptyData.syncFailedPixelError else {
            Issue.record("Expected APIRequest.Error.emptyData")
            return
        }
    }

    private struct CustomError: Error, Equatable {
        let value: Int
    }
}
