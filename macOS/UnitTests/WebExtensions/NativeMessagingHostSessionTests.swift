//
//  NativeMessagingHostSessionTests.swift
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

import AppKit
import WebExtensions
import WebKit
import XCTest
@testable import DuckDuckGo_Privacy_Browser

/// Exercises `NativeMessagingHostSession` against fake hosts, which are Python scripts that
/// speak the native messaging wire format. Case-by-case scripts stand in for the ways a host
/// can end.
@MainActor
final class NativeMessagingHostSessionTests: XCTestCase {

    private static let callerOrigin = "chrome-extension://nngceckbapebfimnlniiiahkandclblb/"

    private var directory: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("NativeMessagingHostSessionTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try XCTSkipIf(NSApp.isSandboxed, "A sandboxed host can't launch native messaging hosts")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
        directory = nil
        try super.tearDownWithError()
    }

    // MARK: - Tests

    func testWhenHostEchoesAMessageThenTheSessionDeliversIt() throws {
        let executable = try makeHost(named: "echo-host", script: Self.echoHostScript)
        let session = makeSession(executable: executable)

        let received = expectation(description: "message received")
        var message: [String: String]?
        session.messageHandler = { payload in
            message = payload as? [String: String]
            received.fulfill()
        }

        let terminated = expectation(description: "termination handler is not called after stop()")
        terminated.isInverted = true
        session.terminationHandler = { _ in terminated.fulfill() }

        try session.start()
        try session.send(["command": "biometricUnlock"])

        wait(for: [received], timeout: 10)
        XCTAssertEqual(message, ["command": "biometricUnlock"])

        session.stop()

        wait(for: [terminated], timeout: 1)
        XCTAssertTrue(waitForNoRunningHosts(), "The host process outlived stop()")
    }

    func testWhenManyMessagesAreSentInABurstThenTheHostReceivesThemInOrder() throws {
        let executable = try makeHost(named: "echo-host", script: Self.echoHostScript)
        let session = makeSession(executable: executable)

        let count = 50
        let received = expectation(description: "every message echoed back")
        received.expectedFulfillmentCount = count
        var sequence: [Int] = []
        session.messageHandler = { payload in
            if let message = payload as? [String: Any], let index = message["index"] as? Int {
                sequence.append(index)
            }
            received.fulfill()
        }

        try session.start()
        for index in 0..<count {
            // Each message carries a payload large enough that interleaved writes would corrupt a
            // frame, not only reorder it.
            try session.send(["index": index, "padding": Array(repeating: index, count: 512)] as [String: Any])
        }

        wait(for: [received], timeout: 10)
        XCTAssertEqual(sequence, Array(0..<count), "The host saw the messages in a different order than they were sent")

        session.stop()
        XCTAssertTrue(waitForNoRunningHosts(), "The host process outlived stop()")
    }

    func testWhenHostSendsAMessageAndExitsThenTheMessageArrivesBeforeTermination() throws {
        let executable = try makeHost(named: "farewell-host", script: Self.farewellHostScript)
        let session = makeSession(executable: executable)

        let finished = expectation(description: "session finished")
        var events: [String] = []
        var terminationError: Error?

        session.messageHandler = { message in
            let dictionary = message as? [String: String]
            events.append("message:\(dictionary?["type"] ?? "?")")
        }
        session.terminationHandler = { error in
            terminationError = error
            events.append("termination")
            finished.fulfill()
        }

        try session.start()

        wait(for: [finished], timeout: 10)
        XCTAssertEqual(events, ["message:disconnected", "termination"])
        XCTAssertNil(terminationError)
    }

    /// A pipe hands over whatever the host has written so far, which can be several messages at
    /// once or part of one.
    func testWhenHostWritesMessagesTogetherAndInPiecesThenTheSessionDeliversEachOnce() throws {
        let executable = try makeHost(named: "chunked-host", script: Self.chunkedHostScript)
        let session = makeSession(executable: executable)

        let finished = expectation(description: "session finished")
        var indices: [Int] = []
        session.messageHandler = { message in
            if let index = (message as? [String: Int])?["index"] {
                indices.append(index)
            }
        }
        session.terminationHandler = { error in
            XCTAssertNil(error)
            finished.fulfill()
        }

        try session.start()

        wait(for: [finished], timeout: 10)
        XCTAssertEqual(indices, [1, 2, 3])
    }

    func testWhenHostWritesAMessageAndThenGarbageTogetherThenTheMessageArrivesBeforeTheError() throws {
        let executable = try makeHost(named: "garbage-host", script: Self.garbageHostScript)
        let session = makeSession(executable: executable)

        let finished = expectation(description: "session finished")
        var events: [String] = []
        session.messageHandler = { message in
            events.append("message:\((message as? [String: Int])?["index"] ?? -1)")
        }
        session.terminationHandler = { error in
            events.append(error == nil ? "termination" : "error")
            finished.fulfill()
        }

        try session.start()

        wait(for: [finished], timeout: 10)
        XCTAssertEqual(events, ["message:1", "error"])
    }

    /// A host that fails has to be told apart from one that ended normally, and the exit
    /// status is the only sign. The output pipe reaches EOF at about the same moment, so this
    /// also guards the race between the two.
    func testWhenHostExitsWithFailureThenTerminationReportsHostEnded() throws {
        let executable = try makeHost(named: "failing-host", script: Self.failingHostScript)
        let session = makeSession(executable: executable)

        let finished = expectation(description: "session finished")
        var terminationError: Error?
        session.messageHandler = { _ in XCTFail("The host sends nothing") }
        session.terminationHandler = { error in
            terminationError = error
            finished.fulfill()
        }

        try session.start()

        wait(for: [finished], timeout: 10)
        guard let sessionError = terminationError as? NativeMessagingHostSession.SessionError,
              case .hostEnded = sessionError else {
            return XCTFail("Expected hostEnded, got \(String(describing: terminationError))")
        }
    }

    func testWhenHostExitsButLeavesOutputOpenThenTheStallBackstopFinishesTheSession() throws {
        let executable = try makeHost(named: "leaky-host", script: Self.leakyHostScript)
        let session = makeSession(executable: executable)

        let finished = expectation(description: "session finished")
        var terminationError: Error?
        session.terminationHandler = { error in
            terminationError = error
            finished.fulfill()
        }

        try session.start()

        // The pipe never reaches EOF, so only the two-second backstop can end this.
        wait(for: [finished], timeout: 5)
        XCTAssertNil(terminationError)
    }

    func testWhenHostDeclaresAnOversizedMessageThenTerminationReportsAFramingError() throws {
        let executable = try makeHost(named: "oversized-host", script: Self.oversizedHostScript)
        let session = makeSession(executable: executable)

        let finished = expectation(description: "session finished")
        var terminationError: Error?
        session.messageHandler = { _ in XCTFail("The host sends no valid message") }
        session.terminationHandler = { error in
            terminationError = error
            finished.fulfill()
        }

        try session.start()

        wait(for: [finished], timeout: 10)
        XCTAssertEqual(terminationError as? NativeMessagingFramingError,
                       .messageTooLarge(length: 100 * 1024 * 1024))
    }

    /// An extension may retry a port for as long as its companion app stays away, so a refused
    /// connection happens over and over. Every attempt has to end on its own and leave nothing behind.
    func testWhenTheSameHostIsConnectedRepeatedlyThenEverySessionFinishesAndLeavesNoProcess() throws {
        let executable = try makeHost(named: "farewell-host", script: Self.farewellHostScript)

        for attempt in 1...5 {
            let session = makeSession(executable: executable)
            let finished = expectation(description: "session \(attempt) finished")
            var messageCount = 0

            session.messageHandler = { _ in messageCount += 1 }
            session.terminationHandler = { error in
                XCTAssertNil(error, "Attempt \(attempt) ended with \(String(describing: error))")
                finished.fulfill()
            }

            try session.start()
            wait(for: [finished], timeout: 10)
            XCTAssertEqual(messageCount, 1, "Attempt \(attempt) lost the host's last message")

            session.stop()
        }

        XCTAssertTrue(waitForNoRunningHosts(), "A host process survived the reconnect loop")
    }

    // MARK: - One-shot exchange

    @available(macOS 15.4, *)
    func testWhenHostNeverAnswersThenExchangeTimesOutAndStopsTheHost() async throws {
        let executable = try makeHost(named: "silent-host", script: Self.silentHostScript)
        let session = makeSession(executable: executable)

        let start = Date()
        do {
            _ = try await NativeMessagingHandler.exchange(["command": "ping"],
                                                          with: session,
                                                          hostName: "com.duckduckgo.test.host",
                                                          timeout: 0.5)
            XCTFail("Expected the exchange to time out")
        } catch NativeMessagingHandler.HandlerError.timedOut(let host) {
            XCTAssertEqual(host, "com.duckduckgo.test.host")
        }

        XCTAssertLessThan(Date().timeIntervalSince(start), 5)
        XCTAssertTrue(waitForNoRunningHosts(), "The host process outlived the timeout")
    }

    @available(macOS 15.4, *)
    func testWhenHostAnswersThenExchangeReturnsTheReplyAndStopsTheHost() async throws {
        let executable = try makeHost(named: "echo-host", script: Self.echoHostScript)
        let session = makeSession(executable: executable)

        let reply = try await NativeMessagingHandler.exchange(["command": "ping"],
                                                              with: session,
                                                              hostName: "com.duckduckgo.test.host",
                                                              timeout: 5)

        XCTAssertEqual(reply as? [String: String], ["command": "ping"])
        XCTAssertTrue(waitForNoRunningHosts(), "The host process outlived the exchange")
    }

    // MARK: - Errors the extension sees

    /// Extensions tell failures apart by Chrome's messages. Proton Pass says its desktop app is not
    /// installed only when the message contains "not found".
    @available(macOS 15.4, *)
    func testWhenTheHostIsNotFoundThenTheExtensionSeesChromesNotFoundMessage() {
        let error = NativeMessagingHandler.HandlerError.hostUnavailable(
            host: "me.proton.pass.nm",
            underlying: NativeMessagingHostManifestLocator.LocatorError.notFound(name: "me.proton.pass.nm"))

        XCTAssertEqual(extensionMessage(for: error),
                       "Specified native messaging host not found.")
    }

    @available(macOS 15.4, *)
    func testWhenAHostFailsThenTheExtensionSeesChromesMessageForThatFailure() {
        typealias HandlerError = NativeMessagingHandler.HandlerError
        typealias SessionError = NativeMessagingHostSession.SessionError
        typealias LocatorError = NativeMessagingHostManifestLocator.LocatorError
        let cases: [(Error, String)] = [
            (HandlerError.hostUnavailable(host: "x", underlying: LocatorError.executableMissing(path: "/x")),
             "Specified native messaging host not found."),
            (HandlerError.hostUnavailable(host: "X", underlying: LocatorError.invalidName(name: "X")),
             "Invalid native messaging host name specified."),
            (HandlerError.containingApplicationRoute, "Invalid native messaging host name specified."),
            (HandlerError.permissionMissing(host: "x"), "Access to the specified native messaging host is forbidden."),
            (HandlerError.originNotAllowed(host: "x", origin: nil), "Access to the specified native messaging host is forbidden."),
            (HandlerError.originMismatch(host: "x", manifestOrigin: "a", webStoreOrigin: "b"),
             "Access to the specified native messaging host is forbidden."),
            (SessionError.launchFailed(underlying: CocoaError(.fileNoSuchFile)), "Failed to start native messaging host."),
            (SessionError.hostEnded, "Native host has exited."),
            (HandlerError.timedOut(host: "x"), "Error when communicating with the native messaging host."),
            (NativeMessagingFramingError.messageTooLarge(length: 1), "Error when communicating with the native messaging host."),
        ]

        for (error, message) in cases {
            XCTAssertEqual(extensionMessage(for: error), message, "\(error)")
        }
    }

    /// WebKit passes the message to the extension only for a port whose opening fails, so a missing host
    /// has to fail there.
    @available(macOS 15.4, *)
    func testWhenTheHostIsNotInstalledThenTheConnectionIsRefusedWithChromesNotFoundMessage() async throws {
        let extensionDirectory = directory.appendingPathComponent("extension")
        try FileManager.default.createDirectory(at: extensionDirectory, withIntermediateDirectories: true)
        let manifest: [String: Any] = ["manifest_version": 3, "name": "Native Messaging Test", "version": "1.0",
                                       "permissions": ["nativeMessaging"]]
        try JSONSerialization.data(withJSONObject: manifest).write(to: extensionDirectory.appendingPathComponent("manifest.json"))
        let context = WKWebExtensionContext(for: try await WKWebExtension(resourceBaseURL: extensionDirectory))
        context.setPermissionStatus(.grantedExplicitly, for: .nativeMessaging)
        let handler = NativeMessagingHandler(hostsDirectories: [])

        do {
            try handler.validateConnection(applicationIdentifier: "com.duckduckgo.test.not_installed", for: context)
            XCTFail("Expected the connection to be refused")
        } catch {
            XCTAssertEqual(extensionMessage(for: error), "Specified native messaging host not found.")
        }
    }

    @available(macOS 15.4, *)
    func testWhenAHostExitsWithFailureThenTheExtensionSeesThatTheHostExited() throws {
        let executable = try makeHost(named: "failing-host", script: Self.failingHostScript)
        let session = makeSession(executable: executable)

        let finished = expectation(description: "session finished")
        var terminationError: Error?
        session.terminationHandler = { error in
            terminationError = error
            finished.fulfill()
        }

        try session.start()

        wait(for: [finished], timeout: 10)
        let error = try XCTUnwrap(terminationError)
        XCTAssertEqual(extensionMessage(for: error), "Native host has exited.")
    }

    // MARK: - Helpers

    /// The message WebKit gives the extension, which is the error's real `localizedDescription`. Unit tests
    /// replace that description with debug details (see `NSErrorAdditionalInfo.swift`), so this turns it off.
    @available(macOS 15.4, *)
    private func extensionMessage(for error: Error) -> String {
        NSError.disableSwizzledDescription = true
        defer { NSError.disableSwizzledDescription = false }
        return (NativeMessagingHandler.ExtensionFacingError(error) as NSError).localizedDescription
    }

    private func makeSession(executable: URL) -> NativeMessagingHostSession {
        NativeMessagingHostSession(hostName: "com.duckduckgo.test.host",
                                   extensionIdentifier: "test-extension",
                                   executable: executable,
                                   callerOrigin: Self.callerOrigin)
    }

    private func makeHost(named name: String, script: String) throws -> URL {
        let url = directory.appendingPathComponent(name)
        try Data(script.utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url
    }

    /// Polls until no fake host of this test's directory is running, pumping the run loop so
    /// the session's own main-actor work keeps going.
    private func waitForNoRunningHosts(timeout: TimeInterval = 5) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if !isAnyHostRunning() {
                return true
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        } while Date() < deadline
        return !isAnyHostRunning()
    }

    private func isAnyHostRunning() -> Bool {
        let pgrep = Process()
        pgrep.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        pgrep.arguments = ["-f", directory.path]
        let output = Pipe()
        pgrep.standardOutput = output
        pgrep.standardError = Pipe()

        do {
            try pgrep.run()
        } catch {
            XCTFail("pgrep failed to run: \(error)")
            return false
        }

        let data = (try? output.fileHandleForReading.readToEnd()) ?? Data()
        pgrep.waitUntilExit()
        return !data.isEmpty
    }

    // MARK: - Fake hosts

    private static let framingPreamble = """
    #!/usr/bin/env python3
    import struct, sys

    def read_frame():
        prefix = sys.stdin.buffer.read(4)
        if len(prefix) < 4:
            return None
        length = struct.unpack('<I', prefix)[0]
        return sys.stdin.buffer.read(length)

    def write_frame(payload):
        sys.stdout.buffer.write(struct.pack('<I', len(payload)))
        sys.stdout.buffer.write(payload)
        sys.stdout.buffer.flush()

    """

    /// Answers every message with the same message, and stays up like a host with a companion
    /// app behind it.
    private static let echoHostScript = NativeMessagingHostSessionTests.framingPreamble + """
    while True:
        payload = read_frame()
        if payload is None:
            break
        write_frame(payload)
    """

    /// Says why it is leaving, and leaves at once, as a proxy does when its companion app is
    /// absent. The message is the only explanation the browser gets.
    private static let farewellHostScript = NativeMessagingHostSessionTests.framingPreamble + """
    write_frame(b'{"type":"disconnected"}')
    sys.exit(0)
    """

    /// Writes two messages in one go, then a third in two pieces with a pause between them.
    private static let chunkedHostScript = NativeMessagingHostSessionTests.framingPreamble + """
    import time

    def frame(payload):
        return struct.pack('<I', len(payload)) + payload

    sys.stdout.buffer.write(frame(b'{"index":1}') + frame(b'{"index":2}'))
    sys.stdout.buffer.flush()
    third = frame(b'{"index":3}')
    sys.stdout.buffer.write(third[:6])
    sys.stdout.buffer.flush()
    time.sleep(0.3)
    sys.stdout.buffer.write(third[6:])
    sys.stdout.buffer.flush()
    """

    /// Writes a message and a frame that isn't JSON in one go, then stays up.
    private static let garbageHostScript = NativeMessagingHostSessionTests.framingPreamble + """
    import time

    def frame(payload):
        return struct.pack('<I', len(payload)) + payload

    sys.stdout.buffer.write(frame(b'{"index":1}') + frame(b'not json'))
    sys.stdout.buffer.flush()
    time.sleep(5)
    """

    /// Reads its input and never answers.
    private static let silentHostScript = NativeMessagingHostSessionTests.framingPreamble + """
    while read_frame() is not None:
        pass
    """

    /// Fails without a word.
    private static let failingHostScript = NativeMessagingHostSessionTests.framingPreamble + """
    sys.exit(1)
    """

    /// Exits while a child of its own holds the output pipe open, so the pipe never reaches
    /// EOF and only the stall backstop can end the session.
    private static let leakyHostScript = NativeMessagingHostSessionTests.framingPreamble + """
    import subprocess
    subprocess.Popen(['/bin/sleep', '5'])
    sys.exit(0)
    """

    /// Declares a message larger than the framing allows.
    private static let oversizedHostScript = NativeMessagingHostSessionTests.framingPreamble + """
    sys.stdout.buffer.write(struct.pack('<I', 100 * 1024 * 1024))
    sys.stdout.buffer.flush()
    import time
    time.sleep(5)
    """
}
