//
//  BrowserToolsPixelTests.swift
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

import AIChat
@_spi(Testing) import PixelKit
import Testing
@testable import DuckDuckGo

@MainActor
struct BrowserToolsPixelTests {

    private let pixels = PixelKitMock()
    private var instrumentation: BrowserToolsPixelInstrumentation { BrowserToolsPixelInstrumentation(pixelFiring: pixels) }

    @available(iOS 16, macOS 13, *)
    @Test("An unavailable call carries its reason, other when it has none",
          .timeLimit(.minutes(1)),
          arguments: zip([BrowserToolUnavailableReason.duckAITab, .nonWebTab, .excludedPage, .suspended, .pageTimeout, .scriptError,
                          .pageUnreadable, .featureOff, .noWindow, .storeUnavailable, .openFailed, .findBarOpen, .ownTab, .invalidOutput,
                          .other, nil],
                         ["duckai_tab", "non_web_tab", "excluded_page", "suspended", "page_timeout", "script_error", "page_unreadable",
                          "feature_off", "no_window", "store_unavailable", "open_failed", "find_bar_open", "own_tab", "invalid_output",
                          "other", "other"]))
    func unavailableCallCarriesItsReason(reason: BrowserToolUnavailableReason?, expected: String) {
        instrumentation.toolCallDidFinish(tool: "readTabContent", response: .failure(callId: "call", error: .unavailable),
                                          trace: BrowserToolCallTrace(permissionPath: .chat, executionDuration: 0.01, unavailableReason: reason))

        #expect(pixels.actualFireCalls.map(\.pixel.name) == ["aichat_tools_call"])
        #expect(pixels.actualFireCalls[0].pixel.parameters == ["tool": "read_tab_content", "result": "unavailable", "permission_path": "chat",
                                                               "duration": "lt_100ms", "unavailable_reason": expected])
    }

    @available(iOS 16, macOS 13, *)
    @Test("A result other than unavailable never carries a reason", .timeLimit(.minutes(1)))
    func otherResultsCarryNoUnavailableReason() {
        let trace = BrowserToolCallTrace(permissionPath: .chat, unavailableReason: .duckAITab)
        instrumentation.toolCallDidFinish(tool: "readTabContent", response: .failure(callId: "call", error: .notFound), trace: trace)
        instrumentation.toolCallDidFinish(tool: "readTabContent", response: .success(callId: "call", value: [:]), trace: trace)

        let calls = pixels.actualFireCalls.filter { $0.pixel.name == "aichat_tools_call" }
        #expect(calls.map { $0.pixel.parameters?["result"] } == ["not_found", "success"])
        #expect(calls.map { $0.pixel.parameters?["unavailable_reason"] } == [nil, nil])
    }
}
