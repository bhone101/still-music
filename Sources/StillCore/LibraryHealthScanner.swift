import Foundation

public actor LibraryHealthScanner {
    public struct Progress: Sendable {
        public fileprivate(set) var checked = 0
        public fileprivate(set) var reused = 0
    }

    public struct Finding: Identifiable, Sendable {
        public let track: Track
        public let issue: LibraryHealth.Issue
        public var id: String { track.id }
    }

    public struct Report: Sendable {
        public let findings: [Finding]
        public let progress: Progress
    }

    private struct Fingerprint: Codable, Equatable, Sendable {
        let device: UInt64
        let inode: UInt64
        let size: UInt64
        let modified: Date

        static func read(_ url: URL) -> Self? {
            let path = url.resolvingSymlinksInPath().path
            let files = FileManager.default
            guard let attributes = try? files.attributesOfItem(atPath: path),
                attributes[.type] as? FileAttributeType == .typeRegular,
                let device = attributes[.systemNumber] as? NSNumber,
                let inode = attributes[.systemFileNumber] as? NSNumber,
                let size = attributes[.size] as? NSNumber,
                let modified = attributes[.modificationDate] as? Date,
                files.isReadableFile(atPath: path)
            else { return nil }
            return Self(device: device.uint64Value, inode: inode.uint64Value, size: size.uint64Value, modified: modified)
        }
    }

    private struct Cache: Codable {
        // Increment when changes to the decode check invalidate earlier passes.
        static let currentVersion = 1
        let version: Int
        let files: [String: Fingerprint]
    }

    private struct CheckedFile: Sendable {
        let index: Int
        let issue: LibraryHealth.Issue?
        let fingerprint: Fingerprint?
        let reused: Bool
    }

    private let cacheURL: URL
    private var pendingScan: (id: UUID, task: Task<Report, Error>)?

    public init(cacheURL: URL) { self.cacheURL = cacheURL }

    public func scan(
        _ tracks: [Track], fullRescan: Bool = false,
        onProgress: @escaping @Sendable (Progress) async -> Void = { _ in }
    ) async throws -> Report {
        try Task.checkCancellation()
        let previous = pendingScan?.task
        let id = UUID()
        let task = Task(priority: .utility) {
            // Let a canceled scan finish releasing its decoders before starting another.
            _ = await previous?.result
            try Task.checkCancellation()
            return try await run(tracks, fullRescan: fullRescan, onProgress: onProgress)
        }
        pendingScan = (id, task)
        defer {
            if pendingScan?.id == id { pendingScan = nil }
        }
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }

    private func run(
        _ tracks: [Track], fullRescan: Bool, onProgress: @Sendable (Progress) async -> Void
    ) async throws -> Report {
        let previous = loadCache()
        let paths = Set(tracks.map(\.id))
        var cache = previous.filter { paths.contains($0.key) }
        defer {
            if cache != previous { saveCache(cache) }
        }

        var progress = Progress()
        var findings: [Int: Finding] = [:]
        try await withThrowingTaskGroup(of: CheckedFile.self) { group in
            func enqueue(_ index: Int, into group: inout ThrowingTaskGroup<CheckedFile, Error>) {
                let track = tracks[index]
                let cached = fullRescan ? nil : previous[track.id]
                _ = group.addTaskUnlessCancelled {
                    try Task.checkCancellation()
                    let before = Fingerprint.read(track.url)
                    if let before, before == cached {
                        return CheckedFile(index: index, issue: nil, fingerprint: before, reused: true)
                    }
                    let issue = try await LibraryHealth.issue(for: track.url)
                    let stable = issue == nil && before != nil && before == Fingerprint.read(track.url)
                    return CheckedFile(index: index, issue: issue, fingerprint: stable ? before : nil, reused: false)
                }
            }

            var indices = tracks.indices.makeIterator()
            // Two simultaneous decoders leave room for playback and other app activity.
            for _ in 0..<2 {
                if let index = indices.next() { enqueue(index, into: &group) }
            }
            while let result = try await group.next() {
                let track = tracks[result.index]
                cache[track.id] = result.fingerprint
                if let issue = result.issue {
                    findings[result.index] = Finding(track: track, issue: issue)
                }
                progress.checked += 1
                if result.reused { progress.reused += 1 }
                if let index = indices.next() { enqueue(index, into: &group) }
                await onProgress(progress)
            }
        }
        try Task.checkCancellation()
        return Report(findings: findings.keys.sorted().compactMap { findings[$0] }, progress: progress)
    }

    private func loadCache() -> [String: Fingerprint] {
        guard let data = try? Data(contentsOf: cacheURL),
            let cache = try? JSONDecoder().decode(Cache.self, from: data),
            cache.version == Cache.currentVersion
        else { return [:] }
        return cache.files
    }

    private func saveCache(_ files: [String: Fingerprint]) {
        do {
            try FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let cache = Cache(version: Cache.currentVersion, files: files)
            try JSONEncoder().encode(cache).write(to: cacheURL, options: .atomic)
        } catch {
            // A cache write failure costs a later decode and leaves the current report valid.
        }
    }
}
