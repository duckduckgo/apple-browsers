//
//  AIChatSkillProviding.swift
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

import Combine
import Foundation

/// The skills the browser offers right now: the bundled ones merged with the user's own.
@MainActor
public protocol AIChatSkillProviding: AnyObject {

    /// User skills first, then bundled ones. A user skill replaces a bundled one with the same name.
    var skills: [AIChatSkill] { get }

    /// Fires on the main thread, and only when `skills` actually changed.
    var skillsDidChange: AnyPublisher<Void, Never> { get }

    /// Matches the name case-insensitively.
    func skill(named name: String) -> AIChatSkill?
}
