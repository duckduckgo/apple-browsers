//
//  BrowserTool.swift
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

/// A browser capability Duck.ai can discover and invoke.
@MainActor
public protocol BrowserTool: AnyObject {

    /// Stable capability identifier.
    var name: String { get }

    /// The default when the user hasn't chosen one in the prompt or in settings.
    var permissionMode: BrowserToolPermissionMode { get }

    /// A tool that changes the browser: it prompts on every call, a stored Always is ignored, and `requestAccess` never grants it.
    var asksEveryTime: Bool { get }

    /// A missing permission target means the supplied arguments are invalid.
    var requiresPermissionTarget: Bool { get }

    var inputSchema: JSONValue { get }

    /// Validates argument values before the invoker asks for permission.
    func acceptsArguments(_ arguments: JSONValue?) -> Bool

    /// Runs the tool. Callers go through the invoker so gating runs first, but a tool still
    /// re-checks the Fire boundary so a direct call cannot bypass it.
    func execute(arguments: JSONValue?, context: BrowserToolCallContext) async -> BrowserToolResult

    /// Shapes a successful `execute` value into this capability's client-tools result: only the
    /// contract's fields, within its limits.
    func clientToolResult(from value: JSONValue) -> BrowserToolResult

    /// The exact address the call acts on, shown in its prompt.
    func permissionTarget(arguments: JSONValue?, context: BrowserToolCallContext) -> String?

    /// How many items a search or list tool returned in a `clientToolResult` value. Nil for every other tool.
    func resultCount(of value: JSONValue) -> Int?

    /// `false` for a tool that serves Duck.ai rather than acting on the browser, such as `loadUserSkill`. It has its
    /// own flag instead of the browser-tools ones, runs without asking or showing as in use, and isn't reported.
    var isBrowserAction: Bool { get }
}

public extension BrowserTool {
    func acceptsArguments(_ arguments: JSONValue?) -> Bool { true }
    var asksEveryTime: Bool { false }
    var requiresPermissionTarget: Bool { false }
    func clientToolResult(from value: JSONValue) -> BrowserToolResult { .success(value) }
    func permissionTarget(arguments: JSONValue?, context: BrowserToolCallContext) -> String? { nil }
    func resultCount(of value: JSONValue) -> Int? { nil }
    var isBrowserAction: Bool { true }
}

public enum BrowserToolPermissionMode: String, Equatable, Sendable {
    case auto
    case ask
}

/// Where a call came from. Platform-neutral: a tool that needs a window resolves it from
/// `ownerTabID` through its own injected dependencies.
public struct BrowserToolCallContext: Equatable, Sendable {

    /// The Duck.ai owner tab. A sidebar resolves to its host tab,
    /// so both share the same scope.
    public let ownerTabID: String

    /// Opaque handle for the window the chat belongs to, minted by the platform. Tools scope to
    /// this rather than to `ownerTabID`, which a shared tab can make ambiguous.
    public let ownerWindowToken: String?

    /// True in a Fire window. Every tool refuses with `unavailable` — never a Fire-specific
    /// token, so the front end cannot infer that the user is browsing privately.
    public let isBurner: Bool

    public let isDetached: Bool

    public init(ownerTabID: String,
                ownerWindowToken: String? = nil,
                isBurner: Bool,
                isDetached: Bool = false) {
        self.ownerTabID = ownerTabID
        self.ownerWindowToken = ownerWindowToken
        self.isBurner = isBurner
        self.isDetached = isDetached
    }
}

/// Outcome of a native tool invocation.
public enum BrowserToolResult: Equatable, Sendable {
    case success(JSONValue)
    case failure(BrowserToolFailure)
}

/// Remote-config state for the tool catalog: the parent kill switch plus the per-tool gates.
@MainActor
public protocol BrowserToolsConfiguration: AnyObject {

    /// The parent feature. When false there are no tools at all, and every call is `unavailable`.
    var isEnabled: Bool { get }

    /// The tool's own sub-feature. For a browser action it is already combined with the parent; any other tool
    /// has only its own gate.
    func isToolEnabled(named name: String) -> Bool

    /// The `requestAccess` sub-feature, already combined with the parent.
    var isRequestAccessEnabled: Bool { get }
}

public extension BrowserToolsConfiguration {
    var isRequestAccessEnabled: Bool { false }
}
