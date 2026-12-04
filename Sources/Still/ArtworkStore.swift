import AppKit
import ImageIO
import CryptoKit
import StillCore

@MainActor
final class ArtworkStore {
    static let shared = ArtworkStore()
    private final class Entry: NSObject {
        let image: NSImage?
        init(_ image: NSImage?) { self.image = image }
    }
    private let cache = NSCache<NSString, Entry>()
    private var pending: [String: Task<NSImage?, Never>] = [:]

    // Bound disk reads/decodes during fast scrolling without blocking the main thread.
    private var activeLoads = 0
    private var waitingLoads: [CheckedContinuation<Void, Never>] = []

    private func acquireLoadSlot() async {
        if activeLoads < 4 { activeLoads += 1; return }
        await withCheckedContinuation { waitingLoads.append($0) }
    }

    private func releaseLoadSlot() {
        if waitingLoads.isEmpty { activeLoads -= 1 }
        else { waitingLoads.removeFirst().resume() }
    }

    func cachedImage(for url: URL, maxPixelSize: Int) -> NSImage? {
        let pixels = max(1, min(512, maxPixelSize))
        return cache.object(forKey: (url.path + "\u{0}" + String(pixels)) as NSString)?.image
    }

    private var generation = 0
    private var albumFiles: [String: URL] = [:]

    private var albumKeys: [String: String] = [:]
    private var coverRoot: URL?
    func configure(tracks: [Track], root: URL) {
        var changed = coverRoot != root
        if coverRoot != root {
            albumFiles.removeAll()
            albumKeys.removeAll()
            coverRoot = root
        }
        let retained = Set(tracks.map(\.id))
        for id in Array(albumFiles.keys) where !retained.contains(id) {
            changed = true
            albumFiles[id] = nil
            albumKeys[id] = nil
            cache.removeObject(forKey: id as NSString)
        }
        for track in tracks {
            let key = track.album.isEmpty ? track.id : track.album + "\u{001f}" + track.displayAlbumArtist
            guard albumKeys[track.id] != key else { continue }
            changed = true
            let hash = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
            albumFiles[track.id] = root.appendingPathComponent(hash + ".cover")
            albumKeys[track.id] = key
            cache.removeObject(forKey: track.id as NSString)
        }
        if changed { clear() }
    }
    func setCover(_ data: Data, tracks: [Track]) throws {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
            CGImageSourceCreateThumbnailAtIndex(
                source, 0,
                [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceThumbnailMaxPixelSize: 1024, kCGImageSourceCreateThumbnailWithTransform: true,
                ] as CFDictionary) != nil
        else {
            throw FLACArtworkWriter.WriteError.invalidImage
        }
        for url in Set(tracks.compactMap { albumFiles[$0.id] }) {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
        }
        clear()
    }

    private init() {

        cache.totalCostLimit = 64 * 1024 * 1024
        cache.countLimit = 400
    }

    func image(for url: URL, maxPixelSize: Int = 512) async -> NSImage? {
        let pixels = max(1, min(512, maxPixelSize))
        let key = url.path + "\u{0}" + String(pixels)
        if let entry = cache.object(forKey: key as NSString) { return entry.image }
        if let task = pending[key] { return await task.value }
        let generation = generation
        let albumFile = albumFiles[url.path]
        let task = Task {
            await self.acquireLoadSlot()
            defer { self.releaseLoadSlot() }
            guard !Task.isCancelled else { return nil as NSImage? }
            let worker = Task.detached(priority: .utility) { () -> CGImage? in
                let selected = albumFile.flatMap { try? Data(contentsOf: $0) }
                let data: Data?
                if let selected { data = selected } else { data = await Track.artwork(for: url) }
                guard !Task.isCancelled, let data,
                    let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
                // Thumbnails use aspect-fill: keep the short edge sharp for rectangular covers too.
                let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
                let width = (properties?[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue ?? 1
                let height = (properties?[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue ?? 1
                let ratio = max(width, height) / max(1, min(width, height))
                let decodeSize = Int(min(512, ceil(Double(pixels) * ratio)))
                let options: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceThumbnailMaxPixelSize: decodeSize, kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceShouldCacheImmediately: true,
                ]
                return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
            }
            let thumbnail = await withTaskCancellationHandler {
                await worker.value
            } onCancel: {
                worker.cancel()
            }
            return thumbnail.map { NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height)) }
        }
        pending[key] = task
        let image = await task.value
        if self.generation == generation {
            let cost = image.map { Int($0.size.width * $0.size.height) * 4 } ?? 1
            cache.setObject(Entry(image), forKey: key as NSString, cost: cost)
            pending[key] = nil
        }
        return image
    }

    func clear() {
        generation += 1
        for task in pending.values { task.cancel() }
        pending.removeAll()
        cache.removeAllObjects()
    }
}
