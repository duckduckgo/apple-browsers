//
//  CrashCollectionServiceTests.swift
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
import Testing
@testable import DuckDuckGo

@Suite("Crash collection service – crash report sending")
struct CrashCollectionServiceTests {

    // Unit tests run in the Debug configuration. Sending there must not reach the network,
    // and must not trip `CrashReportSender`'s Debug assertion, which crashed the app and then
    // crashed it again on every launch while sending the report of that crash.
    @available(iOS 16, *)
    @Test("Debug builds send crash reports without uploading them", .timeLimit(.minutes(1)))
    func debugBuildDoesNotUploadCrashReports() async {
        let sender = CrashCollectionService.makeCrashReportSender()

        let (result, response) = await sender.send(Data("{}".utf8), crcid: nil)

        #expect(response == nil)
        guard case .success(let data) = result else {
            Issue.record("Expected success, got \(result)")
            return
        }
        #expect(data == nil)
    }
}
