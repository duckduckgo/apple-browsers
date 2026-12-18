import AppKit
import ScreenCaptureKit

func fail(_ reason: String) -> Never {
    FileHandle.standardError.write(Data((reason + "\n").utf8))
    exit(2)
}

@available(macOS 15, *)
final class Recording: NSObject, SCRecordingOutputDelegate, SCStreamDelegate, SCStreamOutput {
    private var frame: CVPixelBuffer?

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sample.isValid, let buffer = sample.imageBuffer,
              let info = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let status = info.first?[.status] as? Int, status == SCFrameStatus.complete.rawValue else { return }
        frame = buffer
    }

    private func snapshot(to url: URL) {
        guard let frame else { fail("No completed frame for screenshot") }
        let image = CIImage(cvPixelBuffer: frame)
        guard let data = CIContext().pngRepresentation(of: image, format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB()) else {
            fail("Cannot encode screenshot")
        }
        do { try data.write(to: url, options: .atomic) } catch { fail(error.localizedDescription) }
    }

    enum Event { case started, stop, finished }
    let events = AsyncThrowingStream<Event, Error>.makeStream()

    func recordingOutputDidStartRecording(_ recordingOutput: SCRecordingOutput) {
        events.continuation.yield(.started)
    }

    func recordingOutputDidFinishRecording(_ recordingOutput: SCRecordingOutput) {
        events.continuation.yield(.finished)
    }

    func recordingOutput(_ recordingOutput: SCRecordingOutput, didFailWithError error: Error) {
        events.continuation.finish(throwing: error)
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        events.continuation.finish(throwing: error)
    }

    func record(filter: SCContentFilter, config: SCStreamConfiguration, to url: URL) async throws {
        signal(SIGINT, SIG_IGN)
        let interrupt = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
        interrupt.setEventHandler { [events] in events.continuation.yield(.stop) }
        interrupt.resume()
        defer { interrupt.cancel() }

        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: .main)
        signal(SIGUSR1, SIG_IGN)
        let request = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: .main)
        request.setEventHandler { self.snapshot(to: url.deletingLastPathComponent().appendingPathComponent(".frame.png")) }
        request.resume()
        defer { request.cancel() }
        let settings = SCRecordingOutputConfiguration()
        settings.outputURL = url
        settings.outputFileType = .mov
        let output = SCRecordingOutput(configuration: settings, delegate: self)
        try stream.addRecordingOutput(output)
        try await stream.startCapture()
        var stopping = false
        for try await event in events.stream {
            switch event {
            case .started:
                FileHandle.standardOutput.write(Data("started\n".utf8))
            case .stop:
                if stopping { continue }
                stopping = true
                try await stream.stopCapture()
            case .finished:
                guard stopping else { fail("Recording ended before stop") }
                FileHandle.standardOutput.write(Data("finished\n".utf8))
                return
            }
        }
    }
}

let args = CommandLine.arguments
guard #available(macOS 15, *) else { fail("Built-in display capture requires macOS 15 or later") }
guard args.count == 4, let pid = pid_t(args[1]), let id = CGWindowID(args[2]) else {
    fail("Expected app PID, window ID and destination")
}
do {
    let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
    guard let window = content.windows.first(where: { $0.windowID == id && $0.windowLayer == 0 }),
          let app = window.owningApplication, app.processID == pid,
          let display = content.displays.first(where: { CGDisplayIsBuiltin($0.displayID) != 0 }),
          display.frame.contains(window.frame), !window.frame.isEmpty else {
        fail("OFF DISPLAY: No matching app window on the built-in display")
    }
    let filter = SCContentFilter(display: display, including: [app], exceptingWindows: [])
    filter.includeMenuBar = false
    let config = SCStreamConfiguration()
    config.sourceRect = window.frame.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
    config.width = Int(window.frame.width)
    config.height = Int(window.frame.height)
    config.showsCursor = false
    config.capturesAudio = false
    config.ignoreShadowsDisplay = true
    let destination = URL(fileURLWithPath: args[3])
    if destination.pathExtension == "png" {
        let frame: CGImage = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        guard let data = NSBitmapImageRep(cgImage: frame).representation(using: .png, properties: [:]) else {
            fail("Cannot encode screenshot")
        }
        try data.write(to: destination, options: .atomic)
    } else {
        try await Recording().record(filter: filter, config: config, to: destination)
    }
} catch {
    fail(error.localizedDescription)
}
