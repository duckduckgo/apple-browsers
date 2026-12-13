//
//  DebugHTTPServer.swift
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
import Network
import os

/// A local HTTP server built on `NWListener` for debug tooling.
///
/// Register routes with `addRoute(_:method:handler:)` before calling `start()`.
///
/// ```swift
/// let server = DebugHTTPServer(port: 8473)
/// server.addRoute("/api/data", method: .GET) { request in
///     .json(someData)
/// }
/// try server.start()
/// ```
/// The listener queue owns connections and listener state. The lock protects the
/// routes, published state, and callback that callers can access from any thread.
public final class DebugHTTPServer: HTTPServerProtocol, @unchecked Sendable {

    // MARK: - Properties

    private let lock = NSLock()
    private var publishedState: ServerState = .stopped
    private var stateHandler: (@Sendable (ServerState) -> Void)?

    public private(set) var state: ServerState {
        get { lock.withLock { publishedState } }
        set {
            let handler = lock.withLock {
                publishedState = newValue
                return stateHandler
            }
            handler?(newValue)
        }
    }

    public var stateDidChange: (@Sendable (ServerState) -> Void)? {
        get { lock.withLock { stateHandler } }
        set { lock.withLock { stateHandler = newValue } }
    }

    public struct Limits: Sendable {
        let requestBytes: Int
        let connections: Int
        let timeout: TimeInterval

        public init(requestBytes: Int, connections: Int, timeout: TimeInterval) {
            self.requestBytes = requestBytes
            self.connections = connections
            self.timeout = timeout
        }
    }

    private enum Handler {
        case sync(RouteHandler)
        case asyncRoute(@Sendable (HTTPRequest) async -> HTTPResponse)
    }

    private let limits: Limits?
    private let port: UInt16
    private let loopbackOnly: Bool
    private let queue: DispatchQueue
    private var listener: NWListener?
    private var activeConnections: [NWConnection] = []
    private var pendingHandlers: [ObjectIdentifier: Task<Void, Never>] = [:]
    private var routes: [RouteKey: Handler] = [:]
    private var prefixRoutes: [RouteKey: RouteHandler] = [:]
    private var isStopping = false
    private let parser = RequestParser()
    private let serializer = ResponseSerializer()
    private let logger = Logger(subsystem: "com.debugserver", category: "HTTPServer")

    // MARK: - Init

    /// Creates a new debug server.
    ///
    /// - Parameters:
    ///   - port: The TCP port to listen on. Defaults to `8473`.
    ///   - loopbackOnly: When `true`, the listener binds to `127.0.0.1` only, so the server is
    ///     unreachable from the LAN. Defaults to `false`, preserving the original all-interfaces
    ///     behavior for existing callers.
    public init(port: UInt16 = 8473, loopbackOnly: Bool = false, limits: Limits? = nil) {
        self.limits = limits
        self.port = port
        self.loopbackOnly = loopbackOnly
        self.queue = DispatchQueue(label: "com.debugserver.listener", qos: .userInitiated)
    }

    // MARK: - HTTPServerProtocol

    public func start() throws {
        try queue.sync {
            guard case .stopped = state else { return }

            state = .starting
            isStopping = false

            let parameters = NWParameters.tcp
            let nwPort = NWEndpoint.Port(rawValue: port)!

            let listener: NWListener
            if loopbackOnly {
                // Bind to the loopback address so the server is unreachable from other interfaces.
                parameters.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: nwPort)
                listener = try NWListener(using: parameters)
            } else {
                listener = try NWListener(using: parameters, on: nwPort)
            }

            listener.stateUpdateHandler = { [weak self] listenerState in
                self?.handleListenerStateChange(listenerState)
            }

            listener.newConnectionHandler = { [weak self] connection in
                self?.handleNewConnection(connection)
            }

            self.listener = listener
            listener.start(queue: queue)
        }
    }

    public func stop() {
        queue.async {
            self.stopOnQueue()
        }
    }

    /// Must be called on `queue`.
    private func stopOnQueue() {
        guard !isStopping else { return }
        isStopping = true

        listener?.cancel()
        listener = nil

        for task in pendingHandlers.values { task.cancel() }
        pendingHandlers.removeAll()
        for connection in activeConnections {
            connection.cancel()
        }
        activeConnections.removeAll()
        state = .stopped
    }

    // MARK: - RouteRegistrable

    public func addRoute(_ path: String, method: HTTPMethod, handler: @escaping RouteHandler) {
        let key = RouteKey(method: method, path: path)
        lock.withLock { routes[key] = .sync(handler) }
    }

    public func addAsyncRoute(_ path: String, method: HTTPMethod, handler: @escaping @Sendable (HTTPRequest) async -> HTTPResponse) {
        let key = RouteKey(method: method, path: path)
        lock.withLock { routes[key] = .asyncRoute(handler) }
    }

    public func addPrefixRoute(_ pathPrefix: String, method: HTTPMethod, handler: @escaping RouteHandler) {
        let key = RouteKey(method: method, path: pathPrefix)
        lock.withLock { prefixRoutes[key] = handler }
    }

    public func addStaticRoute(_ path: String, htmlString: String) {
        addRoute(path, method: .GET) { _ in
            .html(htmlString)
        }
    }

    // MARK: - Connection Handling

    private func handleListenerStateChange(_ listenerState: NWListener.State) {
        switch listenerState {
        case .ready:
            guard let listeningPort = listener?.port?.rawValue else { return }
            state = .running(port: listeningPort)
            logger.info("DebugServer listening on port \(listeningPort)")
        case .failed(let error):
            state = .failed(error.localizedDescription)
            logger.error("DebugServer failed: \(error.localizedDescription)")
            stopOnQueue()
        case .cancelled:
            // stopOnQueue() already set .stopped; avoid a duplicate notification.
            if !isStopping {
                state = .stopped
            }
        default:
            break
        }
    }

    private func handleNewConnection(_ connection: NWConnection) {
        if let limits {
            guard activeConnections.count < limits.connections else {
                connection.cancel()
                return
            }
            queue.asyncAfter(deadline: .now() + limits.timeout) { [weak self, weak connection] in
                if let connection { self?.removeConnection(connection) }
            }
        }
        activeConnections.append(connection)

        connection.stateUpdateHandler = { [weak self] connectionState in
            if case .failed = connectionState {
                self?.removeConnection(connection)
            }
        }

        connection.start(queue: queue)
        receiveData(on: connection)
    }

    private static let headerBodySeparator = Data([0x0D, 0x0A, 0x0D, 0x0A])

    private func receiveData(on connection: NWConnection, accumulated: Data = Data()) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] content, _, isComplete, error in
            guard let self, activeConnections.contains(where: { $0 === connection }) else { return }

            if let error {
                logger.error("Receive error: \(error.localizedDescription)")
                removeConnection(connection)
                return
            }

            guard let chunk = content, !chunk.isEmpty else {
                if isComplete {
                    if !accumulated.isEmpty {
                        processRequest(accumulated, on: connection)
                    } else {
                        removeConnection(connection)
                    }
                }
                return
            }

            var data = accumulated
            data.append(chunk)

            let remaining = self.remainingBodyBytes(in: data)
            if let limits, data.count > limits.requestBytes || (remaining ?? 0) > limits.requestBytes - data.count {
                sendResponse(.text("Request too large", status: .badRequest), on: connection)
                return
            }
            if remaining == nil || remaining! > 0 {
                receiveData(on: connection, accumulated: data)
                return
            }

            processRequest(data, on: connection)
        }
    }

    private func remainingBodyBytes(in data: Data) -> Int? {
        guard let separatorRange = data.range(of: Self.headerBodySeparator) else {
            return nil
        }

        let headerData = data.subdata(in: 0..<separatorRange.lowerBound)
        guard let headerString = String(data: headerData, encoding: .utf8) else {
            return 0
        }

        let lines = headerString.components(separatedBy: "\r\n")
        for line in lines {
            let parts = line.split(separator: ":", maxSplits: 1)
            if parts.count == 2,
               parts[0].trimmingCharacters(in: .whitespaces).lowercased() == "content-length",
               let contentLength = Int(parts[1].trimmingCharacters(in: .whitespaces)) {
                let bodyStart = separatorRange.upperBound
                let currentBodyLength = data.count - bodyStart
                return max(0, contentLength) - currentBodyLength
            }
        }

        return 0
    }

    private func processRequest(_ data: Data, on connection: NWConnection) {
        let response: HTTPResponse
        do {
            let request = try parser.parse(data)
            let key = RouteKey(method: request.method, path: request.path)
            let handler = lock.withLock { routes[key] ?? findPrefixHandler(for: request).map(Handler.sync) }
            switch handler {
            case .sync(let handle):
                response = try handle(request)
            case .asyncRoute(let handle):
                pendingHandlers[ObjectIdentifier(connection)] = Task { [weak self] in
                    let result = await handle(request)
                    self?.queue.async { [weak self] in
                        guard let self, activeConnections.contains(where: { $0 === connection }) else { return }
                        sendResponse(result, on: connection)
                    }
                }
                return
            case nil:
                response = .text("Not Found: \(request.method.rawValue) \(request.path)", status: .notFound)
            }
        } catch let error as RequestParserError {
            response = .text("Bad Request: \(error)", status: .badRequest)
        } catch {
            response = .text("Internal Server Error: \(error.localizedDescription)", status: .internalServerError)
        }
        sendResponse(response, on: connection)
    }

    private func findPrefixHandler(for request: HTTPRequest) -> RouteHandler? {
        let matchingRoutes = prefixRoutes.filter { key, _ in
            key.method == request.method && request.path.hasPrefix(key.path)
        }

        let bestMatch = matchingRoutes.max { lhs, rhs in
            if lhs.key.path.count == rhs.key.path.count {
                return lhs.key.path > rhs.key.path
            }
            return lhs.key.path.count < rhs.key.path.count
        }

        return bestMatch?.value
    }

    private func sendResponse(_ response: HTTPResponse, on connection: NWConnection) {
        let data = serializer.serialize(response)
        connection.send(content: data, completion: .contentProcessed { [weak self] error in
            if let error {
                self?.logger.error("Send error: \(error.localizedDescription)")
            }
            self?.removeConnection(connection)
        })
    }

    private func removeConnection(_ connection: NWConnection) {
        pendingHandlers.removeValue(forKey: ObjectIdentifier(connection))?.cancel()
        connection.cancel()
        activeConnections.removeAll { $0 === connection }
    }
}

// MARK: - Route Key

private struct RouteKey: Hashable {
    let method: HTTPMethod
    let path: String
}
