import AVFoundation
import Foundation
import Darwin

/// A bounded pipe applies back pressure to the decoder; no decoded song is stored on disk.
public final class StreamingAudio: @unchecked Sendable {
    public let format: AVAudioFormat
    private let process = Process()
    private let pipe = Pipe()
    private let worker = DispatchQueue(label: "Still.decoder-reader", qos: .userInitiated)
    private let errorDrain = DispatchGroup()
    private let processExit = DispatchGroup()
    private let lock = NSLock()
    private var reportedError = false
    private var cancelled = false
    private var timedOut = false
    public convenience init(source: URL, seconds: Double = 0) throws {
        try self.init(source: source, seconds: seconds, strictDecoding: false)
    }
    init(source: URL, seconds: Double = 0, strictDecoding: Bool) throws {
        let rate = Double(FileMetadata.read("_RATE", from: source) ?? "") ?? 0
        let channels = UInt32(FileMetadata.read("_CHANNELS", from: source) ?? "") ?? 0
        guard rate > 0, channels > 0, channels <= 32,
            let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: channels)
        else {
            throw NSError(
                domain: "StillDecoder", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid audio format."])
        }
        self.format = format
        process.executableURL = ExtendedAudio.executable
        let errorOptions = strictDecoding ? ["-xerror", "-err_detect", "explode"] : []
        process.arguments = ["-nostdin", "-v", "error"] + errorOptions + [
            "-ss", String(max(0, seconds)), "-i", source.path,
            "-map", "0:a:0", "-vn", "-ar", String(Int(rate)), "-ac", String(channels),
            "-c:a", "pcm_f32le", "-f", "f32le", "pipe:1",
        ]
        process.standardOutput = pipe
        let errorPipe = strictDecoding ? Pipe() : nil
        if let errorPipe {
            process.standardError = errorPipe
        } else {
            process.standardError = FileHandle.nullDevice
        }
        let exit = processExit
        exit.enter()
        process.terminationHandler = { _ in exit.leave() }
        do {
            try process.run()
        } catch {
            process.terminationHandler = nil
            exit.leave()
            throw error
        }
        try? pipe.fileHandleForWriting.close()
        if let errorPipe {
            try? errorPipe.fileHandleForWriting.close()
            let errors = errorPipe.fileHandleForReading
            // Some demuxers log damage but still exit successfully. Drain diagnostics
            // concurrently so even a noisy decoder can finish writing its audio.
            DispatchQueue.global(qos: .utility).async(group: errorDrain) { [weak self] in
                defer { try? errors.close() }
                var foundError = false
                do {
                    while let bytes = try errors.read(upToCount: 4096), !bytes.isEmpty {
                        foundError = true
                    }
                } catch { foundError = true }
                guard let self else { return }
                self.lock.lock()
                self.reportedError = foundError
                self.lock.unlock()
            }
        }
    }
    public func cancel() {
        lock.lock()
        guard !cancelled else {
            lock.unlock()
            return
        }
        cancelled = true
        if process.isRunning {
            process.terminate()
            let child = process
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.5) {
                if child.isRunning { kill(child.processIdentifier, SIGKILL) }
            }
        }
        lock.unlock()
    }
    public func read() async throws -> AVAudioPCMBuffer? {
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                worker.async { [self] in
                    do {
                        self.lock.lock()
                        let cancelled = self.cancelled
                        self.lock.unlock()
                        if cancelled { throw CancellationError() }
                        let frameBytes = Int(self.format.channelCount) * 4
                        let wanted = 16384 * frameBytes
                        var data = Data()
                        // A stalled/corrupt decoder cannot leave playback waiting indefinitely.
                        let timeout = DispatchWorkItem { [weak self] in
                            guard let self else { return }
                            self.lock.lock()
                            self.timedOut = true
                            self.lock.unlock()
                            self.cancel()
                        }
                        let deadline = DispatchTime.now() + 15
                        DispatchQueue.global().asyncAfter(deadline: deadline, execute: timeout)
                        defer { timeout.cancel() }
                        while data.count < wanted {
                            let chunk =
                                try self.pipe.fileHandleForReading.read(upToCount: wanted - data.count) ?? Data()
                            if chunk.isEmpty { break }
                            data.append(chunk)
                        }
                        self.lock.lock()
                        let stopped = self.cancelled
                        let timedOut = self.timedOut
                        self.lock.unlock()
                        if timedOut {
                            throw NSError(
                                domain: "StillDecoder", code: 3,
                                userInfo: [NSLocalizedDescriptionKey: "The audio decoder stopped responding."])
                        }
                        if stopped { throw CancellationError() }
                        guard !data.isEmpty else {
                            // Foundation's synchronous wait can stall on the reader's run loop
                            // after a child launched on a Swift executor has exited.
                            guard self.processExit.wait(timeout: deadline) == .success,
                                self.errorDrain.wait(timeout: deadline) == .success
                            else {
                                self.cancel()
                                throw NSError(
                                    domain: "StillDecoder", code: 3,
                                    userInfo: [NSLocalizedDescriptionKey: "The audio decoder stopped responding."])
                            }
                            self.lock.lock()
                            let cancelled = self.cancelled
                            self.lock.unlock()
                            if cancelled { throw CancellationError() }
                            self.lock.lock()
                            let reportedError = self.reportedError
                            self.lock.unlock()
                            guard self.process.terminationStatus == 0, !reportedError else {
                                throw NSError(
                                    domain: "StillDecoder", code: 2,
                                    userInfo: [
                                        NSLocalizedDescriptionKey: "The audio decoder could not finish this file."
                                    ])
                            }
                            continuation.resume(returning: nil)
                            return
                        }
                        guard data.count % frameBytes == 0,
                            let buffer = AVAudioPCMBuffer(
                                pcmFormat: self.format, frameCapacity: AVAudioFrameCount(data.count / frameBytes))
                        else { throw RateError.status(-50) }
                        buffer.frameLength = buffer.frameCapacity
                        data.withUnsafeBytes { bytes in
                            for frame in 0..<Int(buffer.frameLength) {
                                for channel in 0..<Int(self.format.channelCount) {
                                    buffer.floatChannelData![channel][frame] = Float(
                                        bitPattern: UInt32(
                                            littleEndian: bytes.loadUnaligned(
                                                fromByteOffset: frame * frameBytes + channel * 4, as: UInt32.self)))
                                }
                            }
                        }
                        continuation.resume(returning: buffer)
                    } catch { continuation.resume(throwing: error) }
                }
            }
        } onCancel: {
            self.cancel()
        }
    }
    deinit {
        cancel()
        try? pipe.fileHandleForReading.close()
    }
}

@MainActor public protocol AudioPlayback: AnyObject {
    var onNeedsNext: (() -> Void)? { get set }
    var onAdvance: ((UUID) -> Void)? { get set }
    var onCompletion: (() -> Void)? { get set }
    var onConfigurationChange: (() -> Void)? { get set }
    var currentTime: Double { get }
    var duration: Double { get }
    var outputRate: Double { get }
    var volume: Float { get set }
    var upcomingEntryID: UUID? { get }
    func updateEqualizer(_ settings: EqualizerSettings) -> Bool
    func clearNext()
    func synchronizeQueueBoundary()
    func preload(_ file: AVAudioFile, id: UUID) -> Bool
    func playWithFade(from seconds: Double) async throws
    func fadeOutAndStop() async
    func stop()
}
extension EnginePlayback: AudioPlayback {}

@MainActor public final class StreamPlayback: AudioPlayback {
    public var onNeedsNext: (() -> Void)?
    public var onAdvance: ((UUID) -> Void)?
    public var onCompletion: (() -> Void)?
    public var onConfigurationChange: (() -> Void)?
    public var onFailure: ((Error) -> Void)?
    public let duration: Double
    public let outputRate: Double
    public var volume: Float = 1 { didSet { node.volume = volume } }
    public var upcomingEntryID: UUID? { nil }
    private let decoder: StreamingAudio
    private var first: AVAudioPCMBuffer?
    private let engine: AVAudioEngine
    private let node = AVAudioPlayerNode()
    private var pump: Task<Void, Never>?
    private var observer: NSObjectProtocol?
    private var queued = 0
    private var ended = false
    private var stopped = false
    private var offset: Double = 0
    public func updateEqualizer(_ settings: EqualizerSettings) -> Bool {
        PlaybackGraph.updateEqualizer(engine, settings: settings)
    }
    public var currentTime: Double {
        guard let render = node.lastRenderTime, let time = node.playerTime(forNodeTime: render) else { return offset }
        return min(duration, max(0, offset + Double(time.sampleTime) / time.sampleRate))
    }
    public init(
        decoder: StreamingAudio, first: AVAudioPCMBuffer?, duration: Double, engine: AVAudioEngine = AVAudioEngine(),
        equalizer: EqualizerSettings = .init(), monoAudio: Bool = false
    ) throws {
        self.engine = engine
        self.decoder = decoder
        self.first = first
        self.duration = duration
        let output =
            engine.isInManualRenderingMode ? engine.manualRenderingFormat : engine.outputNode.inputFormat(forBus: 0)
        guard output.sampleRate > 0, output.channelCount > 0 else { throw RateError.deviceChanged }
        outputRate = output.sampleRate
        engine.attach(node)
        PlaybackGraph.connect(engine, sources: [node], format: decoder.format, equalizer: equalizer, monoAudio: monoAudio)
        if !engine.isInManualRenderingMode {
            engine.connect(engine.mainMixerNode, to: engine.outputNode, format: output)
        }
        observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.onConfigurationChange?() }
        }
    }
    public func clearNext() {}
    public func synchronizeQueueBoundary() {}
    public func preload(_ file: AVAudioFile, id: UUID) -> Bool { false }
    private func schedule(_ buffer: AVAudioPCMBuffer) {
        queued += 1
        node.scheduleBuffer(
            buffer, completionCallbackType: engine.isInManualRenderingMode ? .dataRendered : .dataPlayedBack
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, !self.stopped, self.engine.isRunning else { return }
                self.queued -= 1
                if self.ended && self.queued == 0 { self.onCompletion?() } else { self.fill() }
            }
        }
    }
    private func fill() {
        guard pump == nil, !ended, !stopped else { return }
        pump = Task { [weak self] in
            guard let self else { return }
            defer { self.pump = nil }
            do {
                while self.queued < 4 && !self.stopped {
                    guard let buffer = try await self.decoder.read() else {
                        self.ended = true
                        if self.queued == 0 { self.onCompletion?() }
                        return
                    }
                    try Task.checkCancellation()
                    self.schedule(buffer)
                }
            } catch {
                if !self.stopped { self.onFailure?(error) }
            }
        }
    }
    public func play(from seconds: Double) async throws {
        offset = seconds
        if let first {
            schedule(first)
            self.first = nil
        }
        while queued < 3 {
            guard let buffer = try await decoder.read() else {
                ended = true
                break
            }
            try Task.checkCancellation()
            schedule(buffer)
        }
        try Task.checkCancellation()
        guard queued > 0 else { throw RateError.status(-50) }
        engine.prepare()
        try engine.start()
        node.play()
        fill()
        onNeedsNext?()
    }
    public func playWithFade(from seconds: Double) async throws {
        engine.mainMixerNode.outputVolume = 0
        try await play(from: seconds)
        for step in 1...8 {
            try Task.checkCancellation()
            engine.mainMixerNode.outputVolume = Float(step) / 8
            try await Task.sleep(nanoseconds: 1_000_000)
        }
    }
    public func fadeOutAndStop() async {
        guard !stopped else { return }
        cancelDecoding()
        let initial = engine.mainMixerNode.outputVolume
        for step in 1...8 where engine.isRunning {
            engine.mainMixerNode.outputVolume = initial * (1 - Float(step) / 8)
            await withCheckedContinuation { continuation in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.001) { continuation.resume() }
            }
        }
        stop()
    }
    public func stop() {
        cancelDecoding()
        node.stop()
        engine.stop()
    }
    private func cancelDecoding() {
        stopped = true
        pump?.cancel()
        decoder.cancel()
    }
    deinit {
        pump?.cancel()
        decoder.cancel()
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }
}
