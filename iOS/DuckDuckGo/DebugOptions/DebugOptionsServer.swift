//
//  DebugOptionsServer.swift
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

#if DEBUG

import DebugServer
import Foundation
import LaunchProfile
import os.log

extension Logger {
    static let agentDebugging = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.duckduckgo.mobile.ios",
                                       category: "Agent Debugging")
}

/// One loopback listener per foreground session. The process ID survives a trip to the background.
@MainActor
final class DebugOptionsServer {
    private let processID = UUID().uuidString
    private var server: DebugHTTPServer?
    private lazy var sessionURL: URL = {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return caches.appendingPathComponent("DebugOptions/session.json")
    }()

    nonisolated init() {}

    func start(catalog: DebugOptionCatalog) {
        guard server == nil else { return }
        // A forced termination can leave the previous session on disk.
        try? FileManager.default.removeItem(at: sessionURL)
        let listener = DebugHTTPServer(port: 0, loopbackOnly: true, limits: .init(requestBytes: 16384, connections: 8, timeout: 5))
        let api = DebugOptionsAPI(catalog: catalog, processID: processID)
        server = listener
        let handle: @Sendable (HTTPRequest) async -> HTTPResponse = { [weak self, weak listener] request in
            await self?.respond(to: request, from: listener, api: api) ?? .empty(status: .forbidden)
        }
        listener.addAsyncRoute(DebugOptionsAPI.path, method: .GET, handler: handle)
        listener.addAsyncRoute(DebugOptionsAPI.path + "/modify", method: .POST, handler: handle)
        listener.stateDidChange = { [weak self, weak listener] state in
            Task { @MainActor in
                guard let self, let listener, self.server === listener else { return }
                switch state {
                case .running(let port):
                    do {
                        try api.publish(port: port, to: self.sessionURL)
                    } catch {
                        Logger.agentDebugging.error("Could not publish the debug options session")
                        self.stop()
                    }
                case .failed, .stopped:
                    self.stop()
                case .starting:
                    break
                }
            }
        }
        do {
            try listener.start()
        } catch {
            Logger.agentDebugging.error("Could not start the debug options server")
            stop()
        }
    }

    private func respond(to request: HTTPRequest, from listener: DebugHTTPServer?, api: DebugOptionsAPI) -> HTTPResponse {
        guard !Task.isCancelled, let listener, server === listener, case .running(let port) = listener.state else {
            return .empty(status: .forbidden)
        }
        return api.response(to: request, port: port)
    }

    func stop() {
        guard let server else { return }
        server.stop()
        self.server = nil
        try? FileManager.default.removeItem(at: sessionURL)
    }
}

@MainActor
struct DebugOptionsAPI {
    typealias Value = LaunchProfileValue
    static let path = "/api/v1/debug-options"

    let catalog: DebugOptionCatalog
    let processID: String
    let token = UUID().uuidString + UUID().uuidString

    func publish(port: UInt16, to url: URL) throws {
        let directory = url.deletingLastPathComponent()
        let files = FileManager.default
        try files.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let session: [String: Any] = ["version": 1, "port": port, "process": processID, "token": token,
                                      "bundle": Bundle.main.bundleIdentifier ?? ""]
        let data = try JSONSerialization.data(withJSONObject: session)
        try data.write(to: url, options: .atomic)
        try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    func response(to request: HTTPRequest, port: UInt16) -> HTTPResponse {
        guard request.debugHeader("Host") == "127.0.0.1:\(port)", request.debugHeader("Origin") == nil,
              request.debugHeader("Authorization") == "Bearer " + token else {
            return errorResponse("forbidden", .forbidden)
        }
        do {
            if request.method == .GET {
                return try get(request.queryParameters)
            }
            return try modify(request)
        } catch let error as DebugOptionCatalog.LookupError {
            return errorResponse(error.rawValue, error == .unknownKey ? .notFound : .forbidden)
        } catch {
            return errorResponse("writeFailed", .internalServerError)
        }
    }

    private func modify(_ request: HTTPRequest) throws -> HTTPResponse {
        guard request.method == .POST, request.queryParameters.isEmpty,
              request.debugHeader("Content-Type") == "application/json", request.debugHeader("Transfer-Encoding") == nil,
              let body = request.body, request.debugHeader("Content-Length") == String(body.count),
              let fields = try? JSONDecoder().decode([String: Value].self, from: body),
              case .string(let key) = fields["key"], case .string(let operation) = fields["operation"],
              Set(fields.keys).isSubset(of: ["key", "operation", "value", "expected", "requireRestorable"]),
              case .bool(let requireRestorable) = fields["requireRestorable"] ?? .bool(false),
              (operation == "set" && fields["value"] != nil) || (operation == "reset" && fields["value"] == nil) else {
            Logger.agentDebugging.error("Rejected malformed option change")
            return errorResponse("invalidRequest")
        }
        do {
            let setting = try catalog.setting(for: key)
            return json(try setting.modify(value: fields["value"], expected: fields["expected"], requireRestorable: requireRestorable))
        } catch let error as DebugOptionCatalog.LookupError {
            // Only registered keys are safe to include in the log.
            let option = error == .unknownKey ? "<unknown>" : key
            Logger.agentDebugging.error("Rejected \(operation, privacy: .public) \(option, privacy: .public) (\(error.rawValue, privacy: .public))")
            throw error
        } catch {
            let failure = error as? LiveDebugSetting.Failure ?? .writeFailed
            Logger.agentDebugging.error("Failed \(operation, privacy: .public) \(key, privacy: .public) (\(failure.rawValue, privacy: .public))")
            switch failure {
            case .conflict: return errorResponse(failure.rawValue, .conflict)
            case .invalidValue, .notRestorable: return errorResponse(failure.rawValue)
            case .writeFailed: return errorResponse(failure.rawValue, .internalServerError)
            }
        }
    }

    private func get(_ query: [String: String]) throws -> HTTPResponse {
        if query.isEmpty {
            return json(.object(["process": .string(processID), "settings": .array(catalog.descriptors)]))
        }
        if query == ["overrides": "1"] {
            return json(.object(catalog.overrides))
        }
        guard query.count == 1, let key = query["key"] else { return errorResponse("invalidRequest") }
        return json(try catalog.setting(for: key).snapshot)
    }

    private func errorResponse(_ code: String, _ status: HTTPStatusCode = .badRequest) -> HTTPResponse {
        json(.object(["error": .string(code)]), status: status)
    }

    private func json(_ value: Value, status: HTTPStatusCode = .ok) -> HTTPResponse {
        guard let data = try? JSONEncoder().encode(value) else { return .empty(status: .internalServerError) }
        let headers = ["Content-Type": "application/json", "Cache-Control": "no-store", "X-Debug-Process": processID]
        return HTTPResponse(status: status, headers: headers, body: data)
    }
}

private extension HTTPRequest {
    func debugHeader(_ name: String) -> String? {
        headers.first { $0.key.caseInsensitiveCompare(name) == .orderedSame }?.value
    }
}

#endif
