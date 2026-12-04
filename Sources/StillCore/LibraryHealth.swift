import AVFoundation
import Foundation

public enum LibraryHealth {
    public enum Issue: String, Sendable {
        case unavailable = "File is missing or cannot be opened"
        case incomplete = "File ends before its declared length"
        case unreadableAudio = "Audio could not be decoded"
        case decodeInterrupted = "Audio decoding stopped before the end"
        case decoderUnavailable = "Audio decoder is unavailable"
    }

    public static func issue(for url: URL) async throws -> Issue? {
        try Task.checkCancellation()
        let resolved = url.resolvingSymlinksInPath()
        guard (try? resolved.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
            let handle = try? FileHandle(forReadingFrom: url)
        else { return .unavailable }
        defer { try? handle.close() }

        do {
            if try hasTruncatedContainer(handle) { return .incomplete }
            if ExtendedAudio.extensions.contains(url.pathExtension.lowercased()) {
                guard FileManager.default.isExecutableFile(atPath: ExtendedAudio.executable.path) else {
                    return .decoderUnavailable
                }
                let decoder = try StreamingAudio(source: url, strictDecoding: true)
                defer { decoder.cancel() }
                var hasAudio = false
                while try await decoder.read() != nil {
                    hasAudio = true
                }
                return hasAudio ? nil : .unreadableAudio
            }

            return try checkNativeAudio(ExtendedAudio.readyFile(url))
        } catch {
            try Task.checkCancellation()
            return .unreadableAudio
        }
    }

    private static func checkNativeAudio(_ file: AVAudioFile) throws -> Issue? {
        let reportedFrames = file.length
        let expectedFrames = mp4FLACFrameCount(file.fileFormat, roundedLength: reportedFrames) ?? reportedFrames
        guard expectedFrames > 0,
            let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 16_384)
        else { return .unreadableAudio }

        var decodedFrames: AVAudioFramePosition = 0
        do {
            while decodedFrames < expectedFrames {
                try Task.checkCancellation()
                let requested = min(AVAudioFramePosition(buffer.frameCapacity), expectedFrames - decodedFrames)
                try file.read(into: buffer, frameCount: AVAudioFrameCount(requested))
                if buffer.frameLength == 0 { break }
                decodedFrames += AVAudioFramePosition(buffer.frameLength)
            }
        } catch let error as NSError
            where error.domain == NSOSStatusErrorDomain && error.code == Int(kAudioFileEndOfFileError)
        {
            // Core Audio can signal an unexpected early EOF with an error.
        } catch {
            try Task.checkCancellation()
            return decodedFrames > 0 ? .decodeInterrupted : .unreadableAudio
        }
        if decodedFrames == expectedFrames { return nil }
        return decodedFrames > 0 ? .incomplete : .unreadableAudio
    }

    /// Core Audio can count the final, shorter FLAC block as a full packet in MP4.
    /// Use the exact STREAMINFO count when the container length matches that rounding.
    private static func mp4FLACFrameCount(
        _ format: AVAudioFormat, roundedLength: AVAudioFramePosition
    ) -> AVAudioFramePosition? {
        guard format.streamDescription.pointee.mFormatID == kAudioFormatFLAC,
            let cookie = format.magicCookie, cookie.count >= 50,
            cookie[4..<8].elementsEqual("dfLa".utf8), cookie[8] == 0,
            cookie[12] & 0x7f == 0, cookie[13..<16].elementsEqual([0, 0, 34])
        else { return nil }

        // STREAMINFO contains the fixed block size and a packed 36-bit sample count.
        let blockSize = AVAudioFramePosition(cookie[18]) << 8 | AVAudioFramePosition(cookie[19])
        guard blockSize > 0, cookie[16..<18].elementsEqual(cookie[18..<20]),
            roundedLength.isMultiple(of: blockSize)
        else { return nil }
        let sampleCount = cookie[30..<34].reduce(AVAudioFramePosition(cookie[29] & 0x0f)) {
            ($0 << 8) | AVAudioFramePosition($1)
        }
        guard sampleCount > 0, sampleCount < roundedLength, roundedLength - sampleCount < blockSize else { return nil }
        return sampleCount
    }

    // Core Audio can silently shorten PCM playback to fit a truncated container.
    private static func hasTruncatedContainer(_ file: FileHandle) throws -> Bool {
        guard let header = try file.read(upToCount: 12), header.count == 12 else { return false }
        let signature = String(decoding: header.prefix(4), as: UTF8.self)
        let format = String(decoding: header.suffix(4), as: UTF8.self)
        let sizeBytes: [UInt8]
        switch (signature, format) {
        case ("RIFF", "WAVE"): sizeBytes = Array(header[4..<8].reversed())
        case ("RIFX", "WAVE"), ("FORM", "AIFF"), ("FORM", "AIFC"): sizeBytes = Array(header[4..<8])
        default: return false
        }
        let declaredSize = sizeBytes.reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
        // Some encoders use a sentinel for an unspecified length.
        guard declaredSize != UInt64(UInt32.max) else { return false }
        return try file.seekToEnd() < declaredSize + 8
    }
}
