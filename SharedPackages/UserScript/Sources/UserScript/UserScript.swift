//
//  UserScript.swift
//
//  Copyright © 2021 DuckDuckGo. All rights reserved.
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
import WebKit
import CryptoKit

/// Wraps user script sources for injection and turns them into `WKUserScript`s.
enum UserScriptSourcePreparation {

    nonisolated static func prepare(_ source: String) -> String {
        let hash = SHA256.hash(data: Data(source.utf8)).hashValue

        // This prevents the script being executed twice which appears to be a WKWebKit issue for about:blank frames when the location changes
        return """
        (() => {
            if (window.navigator._duckduckgoloader_ && window.navigator._duckduckgoloader_.includes('\(hash)')) {return}
            \(source)
            window.navigator._duckduckgoloader_ = window.navigator._duckduckgoloader_ || [];
            window.navigator._duckduckgoloader_.push('\(hash)')
        })()
        """
    }

    @available(macOS 11.0, iOS 14.0, *)
    @MainActor
    static func contentWorld(_ requiresRunInPageContentWorld: Bool) -> WKContentWorld {
        if requiresRunInPageContentWorld {
            return .page
        }
        return .defaultClient
    }

    @MainActor
    static func makeWKUserScript(from preparedSource: String,
                                 injectionTime: WKUserScriptInjectionTime,
                                 forMainFrameOnly: Bool,
                                 requiresRunInPageContentWorld: Bool) -> WKUserScriptBox {
        if #available(macOS 11.0, iOS 14.0, *) {
            return .init(wkUserScript: WKUserScript(source: preparedSource,
                                                    injectionTime: injectionTime,
                                                    forMainFrameOnly: forMainFrameOnly,
                                                    in: contentWorld(requiresRunInPageContentWorld)))
        } else {
            return .init(wkUserScript: WKUserScript(source: preparedSource, injectionTime: injectionTime, forMainFrameOnly: forMainFrameOnly))
        }
    }
}

public struct WKUserScriptBox: @unchecked Sendable {
    public let wkUserScript: WKUserScript
}
public protocol UserScript: WKScriptMessageHandler {

    var source: String { get }
    var injectionTime: WKUserScriptInjectionTime { get }
    var forMainFrameOnly: Bool { get }
    var requiresRunInPageContentWorld: Bool { get }

    var messageNames: [String] { get }

    func makeWKUserScript() async -> WKUserScriptBox

    /// A requirement, not only an extension method, so a script that shares its `WKUserScript` is asked for it
    /// even when the caller holds a `UserScript` existential.
    @MainActor
    func makeWKUserScriptSync() -> WKUserScript

    /// Whether the `WKUserScript` this script makes is shared with other instances, and so cached. A shared one can't
    /// point back at any single instance through `WKUserScript.userScript`; ask the script for it to match the two.
    var sharesWKUserScript: Bool { get }

}

extension UserScript {

    static public var requiresRunInPageContentWorld: Bool {
        return false
    }

    public var requiresRunInPageContentWorld: Bool {
        return false
    }

    public var sharesWKUserScript: Bool {
        return false
    }

    @available(macOS 11.0, iOS 14.0, *)
    @MainActor
    static func getContentWorld(_ requiresRunInPageContentWorld: Bool) -> WKContentWorld {
        UserScriptSourcePreparation.contentWorld(requiresRunInPageContentWorld)
    }

    @available(macOS 11.0, iOS 14.0, *)
    @MainActor
    public func getContentWorld() -> WKContentWorld {
        return Self.getContentWorld(requiresRunInPageContentWorld)
    }

    /// Loads a JavaScript file from the given bundle and applies placeholder replacements.
    ///
    /// The raw file content is cached in memory for the process lifetime.
    /// Only suitable for immutable bundle resources. Replacements are applied
    /// fresh on each call against the cached template.
    public static func loadJS(_ jsFile: String, from bundle: Bundle, withReplacements replacements: [String: String] = [:]) throws -> String {
        let js = try JSFileCache.content(forFile: jsFile, in: bundle)

        return js.applyingReplacements(replacements)
    }

    fileprivate nonisolated static func prepareScriptSource(from source: String) -> String {
        UserScriptSourcePreparation.prepare(source)
    }

    @MainActor
    fileprivate static func makeWKUserScript(from source: String,
                                             injectionTime: WKUserScriptInjectionTime,
                                             forMainFrameOnly: Bool,
                                             requiresRunInPageContentWorld: Bool = false) -> WKUserScriptBox {
        UserScriptSourcePreparation.makeWKUserScript(from: source,
                                                     injectionTime: injectionTime,
                                                     forMainFrameOnly: forMainFrameOnly,
                                                     requiresRunInPageContentWorld: requiresRunInPageContentWorld)
    }

    public func makeWKUserScript() async -> WKUserScriptBox {
        let source = await Task.detached { [source] in Self.prepareScriptSource(from: source) }.result.get()
        let box = await Self.makeWKUserScript(from: source,
                                              injectionTime: injectionTime,
                                              forMainFrameOnly: forMainFrameOnly,
                                              requiresRunInPageContentWorld: requiresRunInPageContentWorld)
        box.wkUserScript.userScript = self
        return box
    }

    /// Wraps the source and makes a new `WKUserScript` on the main thread.
    ///
    /// Both steps copy the whole source, which takes noticeable time and memory for large scripts.
    /// Prefer `makeWKUserScript()` and don't call this repeatedly or on hot paths.
    @MainActor
    public func makeWKUserScriptSync() -> WKUserScript {
        let wkUserScript = Self.makeWKUserScript(from: Self.prepareScriptSource(from: source),
                                                 injectionTime: injectionTime,
                                                 forMainFrameOnly: forMainFrameOnly,
                                                 requiresRunInPageContentWorld: requiresRunInPageContentWorld).wkUserScript
        wkUserScript.userScript = self
        return wkUserScript
    }

}

extension WKUserScript {

    private struct UserScriptRef {
        weak var userScript: UserScript?
    }

    nonisolated(unsafe) private static let userScriptKey = UnsafeRawPointer(bitPattern: "userScript".hashValue)!

    /// The user script this was made from by `UserScript.makeWKUserScript()` or `makeWKUserScriptSync()`.
    public internal(set) var userScript: UserScript? {
        get { (objc_getAssociatedObject(self, Self.userScriptKey) as? UserScriptRef)?.userScript }
        set { objc_setAssociatedObject(self, Self.userScriptKey, UserScriptRef(userScript: newValue), .OBJC_ASSOCIATION_RETAIN) }
    }

}

extension StaticUserScript {

    @MainActor
    public static func makeWKUserScript() -> WKUserScript {
        return makeWKUserScript(from: prepareScriptSource(from: source),
                                injectionTime: injectionTime,
                                forMainFrameOnly: forMainFrameOnly).wkUserScript
    }

}

public enum UserScriptError: LocalizedError {
    case failedToLoadJS(jsFile: String, error: Error)

    public var errorDescription: String? {
        switch self {
        case let .failedToLoadJS(jsFile, error):
            return "Failed to load \(jsFile).js: \(error as NSError)"
        }
    }
}
