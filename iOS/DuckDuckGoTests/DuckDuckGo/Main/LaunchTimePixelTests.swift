//
//  LaunchTimePixelTests.swift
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

import UIKit
import Testing
@testable import DuckDuckGo

@MainActor
@Suite("Launch time pixel")
struct LaunchTimePixelTests {

    @available(iOS 16, macOS 13, *)
    @Test("A scene that appears in the foreground reports the time since launch", .timeLimit(.minutes(1)),
          arguments: [UIScene.ActivationState.foregroundInactive, .foregroundActive])
    func foregroundSceneReportsLaunchTime(sceneState: UIScene.ActivationState) {
        #expect(MainViewController.launchTimeToReport(since: 10, sceneState: sceneState, now: 11.5) == 1.5)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A scene that appears in the background, during a background launch, reports nothing", .timeLimit(.minutes(1)))
    func backgroundSceneReportsNothing() {
        #expect(MainViewController.launchTimeToReport(since: 10, sceneState: .background, now: 11.5) == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A dropped start time reports nothing", .timeLimit(.minutes(1)))
    func noStartTimeReportsNothing() {
        #expect(MainViewController.launchTimeToReport(since: nil, sceneState: .foregroundInactive, now: 11.5) == nil)
    }

}
