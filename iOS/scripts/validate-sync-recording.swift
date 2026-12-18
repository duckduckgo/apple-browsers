import AVFoundation
import CoreMedia
import CoreVideo
import Foundation

@main
struct ValidateSyncRecording {

    static func main() async {
        guard CommandLine.arguments.count == 2 else {
            fputs("Usage: validate-sync-recording <recording.mp4>\n", stderr)
            exit(EXIT_FAILURE)
        }

        do {
            let asset = AVURLAsset(url: URL(fileURLWithPath: CommandLine.arguments[1]))
            let duration = try await asset.load(.duration)
            guard let videoTrack = try await asset.loadTracks(withMediaType: .video).first else {
                throw RecordingValidationError.noVideoTrack
            }

            let reader = try AVAssetReader(asset: asset)
            let output = AVAssetReaderTrackOutput(
                track: videoTrack,
                outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
            guard reader.canAdd(output) else {
                throw RecordingValidationError.cannotDecodeVideoTrack
            }

            reader.add(output)
            guard reader.startReading() else {
                throw reader.error ?? RecordingValidationError.cannotDecodeVideoTrack
            }
            var sampleCount = 0
            while output.copyNextSampleBuffer() != nil {
                sampleCount += 1
            }
            guard reader.status == .completed, sampleCount > 1, duration.isNumeric, duration.seconds >= 2 else {
                throw reader.error ?? RecordingValidationError.cannotDecodeVideoTrack
            }
            reader.cancelReading()
            print("Recording contains a complete video track with \(sampleCount) decoded frames.")
        } catch {
            fputs("Recording validation failed: \(error.localizedDescription)\n", stderr)
            exit(EXIT_FAILURE)
        }
    }
}

private enum RecordingValidationError: LocalizedError {
    case noVideoTrack
    case cannotDecodeVideoTrack

    var errorDescription: String? {
        switch self {
        case .noVideoTrack:
            "Recording contains no video track."
        case .cannotDecodeVideoTrack:
            "Recording has no complete video track with multiple decoded frames or is shorter than two seconds."
        }
    }
}
