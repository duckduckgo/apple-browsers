//
//  OfflineGameErrorPageTests.swift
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
@testable import OfflineGames

@Suite("Offline games error page card")
struct OfflineGameErrorPageTests {

    @available(iOS 16, macOS 13, *)
    @Test("The card says how many games the bundle holds", .timeLimit(.minutes(1)))
    func cardShowsGameCount() throws {
        let card = try #require(OfflineGame.cardHTML)
        let count = try #require(OfflineGame.gameCount)
        #expect(count >= 1)
        #expect(!card.contains("$GAMES_SUBTITLE$"))
        #expect(card.contains(OfflineGame.cardSubtitle(gameCount: count)))
    }

    @available(iOS 16, macOS 13, *)
    @Test("The subtitle leaves out a count it cannot read", .timeLimit(.minutes(1)))
    func subtitleWithoutCount() {
        #expect(OfflineGame.cardSubtitle(gameCount: nil) == "Games that work without a connection")
        #expect(OfflineGame.cardSubtitle(gameCount: 10) == "10 games that work without a connection")
    }
}
