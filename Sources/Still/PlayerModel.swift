import AppKit
import AVFoundation
import MediaPlayer
import StillCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class PlaybackClock: ObservableObject { @Published var position: Double = 0 }

@MainActor
final class PlaybackSleepTimer: ObservableObject {
    @Published private(set) var deadline: ContinuousClock.Instant?
    private let clock = ContinuousClock()
    private var task: Task<Void, Never>?

    func start(for duration: Duration, onExpire: @escaping @MainActor () -> Void) {
        task?.cancel()
        let deadline = clock.now.advanced(by: duration)
        self.deadline = deadline
        let clock = clock
        task = Task { [weak self] in
            do { try await clock.sleep(until: deadline) } catch { return }
            guard let self, !Task.isCancelled else { return }
            self.task = nil
            self.deadline = nil
            onExpire()
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        deadline = nil
    }

    deinit { task?.cancel() }
}

@MainActor
final class MetadataProgress: ObservableObject {
    @Published var completed = 0
    @Published var total = 0
    @Published var failureCount = 0
    @Published var cancellationRequested = false
}

@MainActor
final class PlayerModel: NSObject, ObservableObject {
    @Published private(set) var tracks: [Track] = [] {
        didSet {
            libraryDirty = true
            trackIndex = Dictionary(tracks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            invalidateLibraryViews()
            if selectedGroupID != nil && selectedGroup == nil {
                closeGroup()
            }
            ArtworkStore.shared.configure(
                tracks: tracks, root: storageURL.deletingPathExtension().appendingPathExtension("covers"))
        }
    }
    @Published var findLyricsOnline = UserDefaults.standard.bool(forKey: "StillFindLyricsOnline") {
        didSet {
            UserDefaults.standard.set(findLyricsOnline, forKey: "StillFindLyricsOnline")
            if let current { loadLyrics(current) }
        }
    }
    @Published var writeCoversIntoFiles = UserDefaults.standard.bool(forKey: "StillWriteCoversIntoFiles") {
        didSet { UserDefaults.standard.set(writeCoversIntoFiles, forKey: "StillWriteCoversIntoFiles") }
    }
    @Published private(set) var equalizer: EqualizerSettings = {
        guard let data = UserDefaults.standard.data(forKey: "StillEqualizer"),
              let settings = try? JSONDecoder().decode(EqualizerSettings.self, from: data) else { return .init() }
        return settings.normalized
    }()

    func applyEqualizer(_ settings: EqualizerSettings) {
        let value = settings.normalized
        guard value != equalizer else { return }
        let wasEnabled = equalizer.enabled
        equalizer = value
        if let data = try? JSONEncoder().encode(value) { UserDefaults.standard.set(data, forKey: "StillEqualizer") }
        if !wasEnabled && !value.enabled { return }
        if player?.updateEqualizer(value) == true { return }
        guard let track = current else { return }
        let resume = isPlaying || preparingPlayback
        let position = player?.currentTime ?? self.position
        select(track, autoplay: resume, startAt: position, continuingListen: true)
    }

    func browseCurrentAlbum() {
        guard let track = current else { return }
        if section != .albums { section = .albums }
        if let album = groups.first(where: { $0.tracks.contains { $0.id == track.id } }) {
            openGroup(album.id)
        }
    }

    func browseArtist(_ artist: ArtistCredit) {
        if section != .artists { section = .artists }
        openGroup(artist.id)
    }

    @Published private(set) var savingCover = false
    private var choosingCover = false
    private let onlineMetadata = OnlineMetadata()

    @Published private(set) var currentID: String? { didSet { libraryDirty = true } }
    @Published private(set) var isPlaying = false
    @Published private(set) var repeatsCurrentSong = false
    private let repeatEntryID = UUID()
    let clock = PlaybackClock()
    let sleepTimer = PlaybackSleepTimer()
    var position: Double {
        get { clock.position }
        set { clock.position = newValue }
    }
    var livePlaybackPosition: Double { isPlaying ? (player?.currentTime ?? position) : position }
    @Published private(set) var artwork: NSImage?
    @Published private(set) var lyrics = Lyrics()
    @Published private(set) var loadingLyrics = false
    @Published private(set) var savingLyrics = false
    @Published private(set) var uploadingLyrics = false
    @Published private(set) var canDeleteLyrics = false
    @Published private(set) var hasUnsavedLyrics = false
    private var importedLyricsRoot: URL { storageURL.deletingPathExtension().appendingPathExtension("lyrics") }
    @Published private(set) var importing = false
    @Published var message: String?
    let songSelection = SongSelection()
    var selectedSongIDs: Set<String> {
        get { songSelection.ids }
        set { songSelection.ids = newValue }
    }
    var hasSelectedVisibleSongs: Bool {
        let ids = selectedSongIDs
        return !ids.isEmpty && visibleTracks.contains { ids.contains($0.id) }
    }
    private var cachedSelectedSongs: [Track]?
    private var cachedSelectionIDs: Set<String> = []
    var selectedSongs: [Track] {
        if selectedSongIDs.isEmpty { return [] }
        if let cachedSelectedSongs, cachedSelectionIDs == selectedSongIDs { return cachedSelectedSongs }
        let result = visibleTracks.filter { selectedSongIDs.contains($0.id) }
        cachedSelectionIDs = selectedSongIDs
        cachedSelectedSongs = result
        return result
    }
    private var albumListSearch = ""
    @Published var search = "" {
        didSet {
            if section == .albums && selectedGroupID == nil { albumListSearch = search }
            if section != .albums || selectedGroupID == nil { cachedVisibleGroups = nil }
            cachedVisibleTracks = nil
            cachedSelectedSongs = nil
        }
    }
    @Published var section: LibrarySection = .songs {
        didSet {
            selectedSongIDs.removeAll()
            selectedGroupID = nil
            selectedPlaylistID = nil
            albumListSearch = ""
            search = ""
            invalidateLibraryViews()
        }
    }
    @Published var selectedGroupID: String? {
        didSet {
            selectedSongIDs.removeAll()
            cachedVisibleTracks = nil
            cachedSelectedSongs = nil
            cachedSortedTracks = nil
            cachedVisibleGroups = nil
            cachedSortedGroups = nil
        }
    }

    func openGroup(_ id: String) {
        selectedGroupID = id
        search = ""
    }

    func closeGroup() {
        selectedGroupID = nil
        search = section == .albums ? albumListSearch : ""
    }

    @Published private(set) var playlists: [MusicPlaylist] = [] {
        didSet {
            cachedVisibleTracks = nil
            cachedSelectedSongs = nil
            cachedSortedTracks = nil
        }
    }
    @Published private(set) var selectedPlaylistID: UUID? {
        didSet {
            selectedSongIDs.removeAll()
            cachedVisibleTracks = nil
            cachedSelectedSongs = nil
            cachedSortedTracks = nil
        }
    }
    private var playlistsReadable = true
    private var playlistsURL: URL { storageURL.deletingPathExtension().appendingPathExtension("playlists.json") }
    var selectedPlaylist: MusicPlaylist? { playlists.first { $0.id == selectedPlaylistID } }
    // MARK: - Playlists

    func openPlaylist(_ id: UUID) {
        section = .playlist
        selectedPlaylistID = id
    }
    private func commitPlaylists(_ updated: [MusicPlaylist]) throws {
        guard playlistsReadable else {
            throw NSError(
                domain: "StillPlaylists", code: 1,
                userInfo: [
                    NSLocalizedDescriptionKey:
                        "The saved playlists could not be read. Restore the playlist file before editing it."
                ])
        }
        try PlaylistStorage.save(updated, to: playlistsURL)
        playlists = updated
    }
    func editPlaylistName(_ name: String, id: UUID? = nil, adding songs: [Track] = []) throws {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else {
            throw NSError(
                domain: "StillPlaylists", code: 2, userInfo: [NSLocalizedDescriptionKey: "Enter a playlist name."])
        }
        guard !playlists.contains(where: { $0.id != id && $0.name.caseInsensitiveCompare(clean) == .orderedSame })
        else {
            throw NSError(
                domain: "StillPlaylists", code: 3,
                userInfo: [NSLocalizedDescriptionKey: "A playlist with that name already exists."])
        }
        var updated = playlists
        if let id {
            guard let index = updated.firstIndex(where: { $0.id == id }) else { return }
            updated[index].name = clean
            try commitPlaylists(updated)
        } else {
            let playlist = MusicPlaylist(name: clean, trackIDs: songs.map(\.id))
            updated.append(playlist)
            try commitPlaylists(updated)
            openPlaylist(playlist.id)
        }
    }
    func deletePlaylist(_ id: UUID) {
        do {
            try commitPlaylists(playlists.filter { $0.id != id })
            if selectedPlaylistID == id { section = .favorites }
        } catch { message = "Couldn’t delete playlist. \(error.localizedDescription)" }
    }
    func updatePlaylistSongs(_ id: UUID, selected: Set<String>) throws {
        guard let index = playlists.firstIndex(where: { $0.id == id }), playlists[index].smartRules == nil else { return }
        var updated = playlists
        updated[index].trackIDs.removeAll { !selected.contains($0) }
        for track in tracks where selected.contains(track.id) { updated[index].add(track.id) }
        try commitPlaylists(updated)
    }
    func addToPlaylist(_ track: Track, id: UUID) { addToPlaylist([track], id: id) }
    func addToPlaylist(_ songs: [Track], id: UUID) {
        guard let index = playlists.firstIndex(where: { $0.id == id }), playlists[index].smartRules == nil else { return }
        var updated = playlists
        for song in songs { updated[index].add(song.id) }
        do { try commitPlaylists(updated) } catch {
            message = "Couldn’t add song to playlist. \(error.localizedDescription)"
        }
    }
    func removeFromPlaylist(_ songs: [Track], id: UUID) {
        guard let index = playlists.firstIndex(where: { $0.id == id }), playlists[index].smartRules == nil else { return }
        var updated = playlists
        for song in songs { updated[index].remove(song.id) }
        do { try commitPlaylists(updated) } catch {
            message = "Couldn’t update playlist. \(error.localizedDescription)"
        }
    }
    func movePlaylistSong(_ track: Track, by offset: Int) {
        guard let index = playlists.firstIndex(where: { $0.id == selectedPlaylistID }), playlists[index].smartRules == nil else { return }
        var updated = playlists
        updated[index].move(track.id, by: offset)
        do { try commitPlaylists(updated) } catch {
            message = "Couldn’t reorder playlist. \(error.localizedDescription)"
        }
    }
    @Published private var sortPreferences: [String: LibrarySort] = [:] {
        didSet {
            libraryDirty = true
            invalidateLibraryViews()
        }
    }
    @Published private(set) var favoriteIDs: Set<String> = [] {
        didSet {
            libraryDirty = true
            cachedVisibleTracks = nil
            cachedSelectedSongs = nil
            cachedSortedTracks = nil
        }
    }
    @Published private(set) var refreshing = false
    @Published private(set) var artworkRevision = 0
    @Published var theme = "system" {
        didSet {
            libraryDirty = true
            save()
        }
    }

    @Published private(set) var preparingPlayback = false
    let volumeControl = PlayerVolume()
    var volume: Double {
        get { volumeControl.value }
        set { volumeControl.value = newValue.isFinite ? min(1, max(0, newValue)) : 1 }
    }
    private var volumeSaveTask: Task<Void, Never>?
    @Published var matchOutputRate = UserDefaults.standard.object(forKey: "StillMatchOutputSampleRate") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(matchOutputRate, forKey: "StillMatchOutputSampleRate")
            guard let track = current else { return }
            let resume = isPlaying || preparingPlayback
            select(track, autoplay: resume, startAt: player?.currentTime ?? position, continuingListen: true)
        }
    }
    @Published var monoAudio = UserDefaults.standard.bool(forKey: "StillMonoAudio") {
        didSet {
            guard monoAudio != oldValue else { return }
            UserDefaults.standard.set(monoAudio, forKey: "StillMonoAudio")
            guard isPlaying || preparingPlayback else { return }
            player?.synchronizeQueueBoundary()
            guard let track = current else { return }
            select(track, startAt: player?.currentTime ?? position, continuingListen: true)
        }
    }
    private var retiringPlayers: [any AudioPlayback] = []
    private var deviceMonitor: OutputDeviceMonitor?
    private var sleepObservers: [NSObjectProtocol] = []
    private var shuttingDown = false
    private var systemSleeping = false
    private var player: (any AudioPlayback)?
    private let diagnostics: AudioDiagnostics
    private let outputRate: OutputSampleRate
    private var audioOperation: Task<Void, Never>?

    // MARK: - Audio lifecycle

    private func enqueueAudioOperation(_ operation: @escaping @MainActor () async -> Void) {
        let previous = audioOperation
        previous?.cancel()
        audioOperation = Task {
            await previous?.value
            guard !Task.isCancelled else { return }
            await self.drainPlayers()
            guard !Task.isCancelled else { return }
            await operation()
        }
    }
    private func stopRendering() {
        listenSession.interrupt()
        position = player?.currentTime ?? position
        if let player {
            player.onConfigurationChange = nil
            player.onCompletion = nil
            player.onAdvance = nil
            player.onNeedsNext = nil
            retiringPlayers.append(player)
        }
        player = nil
        isPlaying = false
        preparingPlayback = false
    }
    private func drainPlayers() async {
        while let audio = retiringPlayers.first {
            await audio.fadeOutAndStop()
            retiringPlayers.removeFirst()
        }
    }
    private func restoreOutputRate() async { try? await outputRate.restore() }

    private func systemWillSleep() {
        guard !shuttingDown, !systemSleeping else { return }
        systemSleeping = true
        player?.synchronizeQueueBoundary()
        let resume = isPlaying || preparingPlayback
        let time = max(position, player?.currentTime ?? position)
        if resume { audioOperation?.cancel() }
        cancelPrefetch()
        stopRendering()
        // A pending gapless song also has a scheduled start time. Stop both
        // nodes before sleep so neither can render against a stale clock.
        for audio in retiringPlayers { audio.stop() }
        position = time
        preparingPlayback = resume
        updateNowPlaying()
        save()
    }

    private func systemDidWake() {
        guard !shuttingDown, systemSleeping else { return }
        systemSleeping = false
        guard preparingPlayback else { return }
        if let deadline = sleepTimer.deadline, deadline <= ContinuousClock().now {
            pause()
            return
        }
        recoverPlayback(matchRate: true)
    }

    private func outputDeviceChanged(matchRate: Bool = true) {
        guard !shuttingDown, !systemSleeping else { return }
        diagnostics.record(matchRate ? .deviceChanged : .engineConfigurationChanged)
        recoverPlayback(matchRate: matchRate)
    }

    private func recoverPlayback(matchRate: Bool) {
        let resume = isPlaying || preparingPlayback
        // A configuration change can invalidate the engine's render timeline.
        // Keep the last observed position if its clock has already reset.
        let time = matchRate ? (player?.currentTime ?? position) : max(position, player?.currentTime ?? position)
        stopRendering()
        position = time
        preparingPlayback = resume
        enqueueAudioOperation { [weak self] in
            guard let self else { return }
            try? await self.outputRate.restorePreviousDevices()
            guard !Task.isCancelled else { return }
            if resume, let track = self.current { await self.startPlayback(track, at: time, matchRate: matchRate) }
        }
    }
    func shutdown() async {
        shuttingDown = true
        for observer in sleepObservers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        sleepObservers.removeAll()
        sleepTimer.cancel()
        volumeSaveTask?.cancel()
        folderScanTimer?.invalidate()
        folderScanTask?.cancel()
        deviceMonitor = nil
        stopRendering()
        audioOperation?.cancel()
        await audioOperation?.value
        await drainPlayers()
        await restoreOutputRate()
        diagnostics.record(.playbackStopped)
        await diagnostics.flush()
        cancelPrefetch()
        save()
        await persistence.flush()
    }
    private var watchedFolders = WatchedFolders()
    @Published private(set) var scanningFolders = false
    private var folderScanTask: Task<Void, Never>?
    private var folderScanTimer: Timer?
    private var lastFolderScan = Date.distantPast
    private var foldersURL: URL { storageURL.deletingPathExtension().appendingPathExtension("folders.json") }
    private var timer: Timer?
    private var artworkTask: Task<Void, Never>?
    private var lyricsTask: Task<Void, Never>?
    private let storageURL: URL
    let libraryHealthScanner: LibraryHealthScanner
    private let persistence: LibraryPersistence
    private var listeningHistory = ListeningHistory()
    private var listenSession = ListenSession()
    private var historyRefreshTicks = 0
    private var libraryDirty = true
    private var loadingLibrary = true
    private var libraryReadable = true
    private var ticks = 0
    struct QueueFeedback: Identifiable {
        let id = UUID()
        let message: String
        fileprivate let previousQueue: PlaybackQueue
    }

    @Published private(set) var queueFeedback: QueueFeedback?
    @Published private(set) var queue = PlaybackQueue() {
        didSet {
            libraryDirty = true
            // Once playback advances or the queue is edited, an old snapshot is no longer safe to restore.
            if queueFeedback != nil, oldValue != queue { queueFeedback = nil }
        }
    }
    private var choosingFiles = false
    private var trackIndex: [String: Track] = [:]
    private var cachedGroups: [LibraryGroup]?
    private var cachedVisibleGroups: [LibraryGroup]?
    private var cachedVisibleTracks: [Track]?
    private var cachedSortedTracks: [Track]?
    private var cachedSortedGroups: [LibraryGroup]?
    // MARK: - Library browsing and sorting

    private func invalidateLibraryViews() {
        cachedGroups = nil
        cachedVisibleGroups = nil
        cachedVisibleTracks = nil
        cachedSelectedSongs = nil
        cachedSortedTracks = nil
        cachedSortedGroups = nil
    }
    var current: Track? { currentID.flatMap { trackIndex[$0] } }
    var groups: [LibraryGroup] {
        if let cachedGroups { return cachedGroups }
        let result = LibraryGrouping.groups(tracks, by: section)
        cachedGroups = result
        return result
    }
    var selectedGroup: LibraryGroup? { groups.first { $0.id == selectedGroupID } }
    private var sortKey: String { section.rawValue + (selectedGroupID == nil ? "" : ".tracks") }
    var sortOptions: [LibrarySortField] { LibrarySortField.options(for: section, inGroup: selectedGroupID != nil) }
    private var groupListSort: LibrarySort {
        sortPreferences[section.rawValue] ?? LibrarySort(field: section == .albums ? .title : .name)
    }
    var librarySort: LibrarySort {
        if section.isGrouped && selectedGroupID == nil { return groupListSort }
        return sortPreferences[sortKey] ?? LibrarySort(field: section == .albums ? .trackNumber : .dateAdded)
    }
    func setSortField(_ field: LibrarySortField) {
        guard sortOptions.contains(field) else { return }
        sortPreferences[sortKey] = LibrarySort(field: field, ascending: librarySort.ascending)
        save()
    }
    func setSortAscending(_ ascending: Bool) {
        sortPreferences[sortKey] = LibrarySort(field: librarySort.field, ascending: ascending)
        save()
    }
    var visibleGroups: [LibraryGroup] {
        if let cachedVisibleGroups { return cachedVisibleGroups }
        if cachedSortedGroups == nil { cachedSortedGroups = groupListSort.groups(groups) }
        let query = section == .albums ? albumListSearch : search
        let result = cachedSortedGroups!.filter {
            query.isEmpty || "\($0.title) \($0.subtitle)".localizedCaseInsensitiveContains(query)
                || $0.tracks.contains { matchesSearch($0, query: query) }
        }
        cachedVisibleGroups = result
        return result
    }
    private func matchesSearch(_ track: Track) -> Bool {
        matchesSearch(track, query: search)
    }
    private func matchesSearch(_ track: Track, query: String) -> Bool {
        query.isEmpty
            || "\(track.title) \(track.artist) \(track.album) \(track.albumArtist ?? "") \(track.genre ?? "") \(track.composer ?? "")"
                .localizedCaseInsensitiveContains(query)
    }
    var visibleTracks: [Track] {
        if let cachedVisibleTracks { return cachedVisibleTracks }
        if section == .onRepeat {
            let result = listeningHistory.rankedIDs(available: Set(trackIndex.keys)).compactMap { trackIndex[$0] }
                .filter(matchesSearch)
            cachedVisibleTracks = result
            return result
        }
        if section.isDiscovery {
            let result = LocalDiscovery.tracks(in: section, tracks: tracks, favorites: favoriteIDs, history: listeningHistory).filter(matchesSearch)
            cachedVisibleTracks = result
            return result
        }
        if section == .playlist {
            let base = selectedPlaylist?.smartRules.map { rules in
                tracks.filter { rules.matches($0, favorites: favoriteIDs, history: listeningHistory) }
            } ?? (selectedPlaylist?.trackIDs ?? []).compactMap { trackIndex[$0] }
            let result = base.filter(matchesSearch)
            cachedVisibleTracks = result
            return result
        }
        // Search only filters the stable sorted order; typing does not sort the library again.
        if cachedSortedTracks == nil {
            let base: [Track]
            if section.isGrouped {
                base = selectedGroup?.tracks ?? []
            } else if section == .favorites {
                base = tracks.filter { favoriteIDs.contains($0.id) }
            } else {
                base = tracks
            }
            cachedSortedTracks = librarySort.tracks(base, library: tracks)
        }
        let result = search.isEmpty ? cachedSortedTracks! : cachedSortedTracks!.filter(matchesSearch)
        cachedVisibleTracks = result
        return result
    }
    func saveSmartPlaylist(name: String, rules: SmartPlaylistRules, id: UUID?) throws {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, !playlists.contains(where: { $0.id != id && $0.name.caseInsensitiveCompare(clean) == .orderedSame }) else {
            throw NSError(domain: "StillPlaylists", code: 4, userInfo: [NSLocalizedDescriptionKey: "Enter a unique playlist name."])
        }
        var updated = playlists
        if let id, let index = updated.firstIndex(where: { $0.id == id }) {
            updated[index].name = clean
            updated[index].smartRules = rules
        } else {
            var playlist = MusicPlaylist(name: clean)
            playlist.smartRules = rules
            updated.append(playlist)
        }
        try commitPlaylists(updated)
        if let saved = updated.first(where: { $0.name == clean }) { openPlaylist(saved.id) }
    }

    // MARK: - Queue and playback commands

    func play(_ track: Track) {
        queue.reset(visibleTracks.map(\.id), startingAt: track.id)
        select(track)
    }
    func enqueue(_ track: Track, next: Bool) { enqueue([track], next: next) }
    func enqueue(_ songs: [Track], next: Bool) {
        guard let first = songs.first else { return }
        player?.synchronizeQueueBoundary()
        let previousQueue = queue
        var updatedQueue = queue
        if let current, updatedQueue.current?.trackID != current.id {
            updatedQueue.reset(tracks.map(\.id), startingAt: current.id)
        }
        // Inserting next repeatedly reverses order, so visit the selection backwards.
        for song in next ? Array(songs.reversed()) : songs { updatedQueue.enqueue(song.id, next: next) }
        queue = updatedQueue
        let description = songs.count == 1 ? first.title : songCountLabel(songs.count)
        let message = next ? "Playing next · \(description)" : "Added to queue · \(description)"
        queueFeedback = QueueFeedback(message: message, previousQueue: previousQueue)
        refreshScheduledNext()
    }
    func toggleShuffle() {
        player?.synchronizeQueueBoundary()
        queue.toggleShuffle()
        refreshScheduledNext()
    }
    func toggleRepeatSong() {
        guard current != nil else { return }
        player?.synchronizeQueueBoundary()
        repeatsCurrentSong.toggle()
        if let player, isPlaying || preparingPlayback { preloadNext(on: player) }
    }
    func removeQueueEntry(_ id: UUID) {
        player?.synchronizeQueueBoundary()
        queue.removeUpcoming(id)
        refreshScheduledNext()
    }
    func clearQueue() {
        player?.synchronizeQueueBoundary()
        let count = queue.upcomingCount
        guard count > 0 else { return }
        let previousQueue = queue
        queue.clearUpcoming()
        queueFeedback = QueueFeedback(
            message: "Cleared \(songCountLabel(count)) from Up Next", previousQueue: previousQueue)
        refreshScheduledNext()
    }

    func undoQueueEdit(_ id: UUID) {
        player?.synchronizeQueueBoundary()
        guard let feedback = queueFeedback, feedback.id == id else { return }
        queueFeedback = nil
        queue = feedback.previousQueue
        refreshScheduledNext()
    }

    func dismissQueueFeedback(_ id: UUID) {
        if queueFeedback?.id == id { queueFeedback = nil }
    }
    func moveQueueEntries(from offsets: IndexSet, to destination: Int) {
        // Capture stable IDs before a just-rendered boundary advances the queue.
        let upcoming = queue.upcoming
        let ids = offsets.compactMap { upcoming.indices.contains($0) ? upcoming[$0].id : nil }
        let target = upcoming.indices.contains(destination) ? upcoming[destination].id : nil
        player?.synchronizeQueueBoundary()
        queue.moveUpcoming(ids, before: target)
        refreshScheduledNext()
    }
    func playQueueEntry(_ id: UUID) {
        if let trackID = queue.jump(to: id), let track = trackIndex[trackID] { select(track) }
    }
    private var prefetch: (url: URL, task: Task<(StreamingAudio, AVAudioPCMBuffer?), Error>)?
    private func cancelPrefetch() {
        prefetch?.task.cancel()
        prefetch = nil
    }
    private func preloadNext(on audio: any AudioPlayback) {
        let target: (id: UUID, track: Track)?
        if repeatsCurrentSong {
            target = current.map { (repeatEntryID, $0) }
        } else {
            target = queue.nextEntry.flatMap { entry in trackIndex[entry.trackID].map { (entry.id, $0) } }
        }
        guard let (id, track) = target else {
            audio.clearNext()
            cancelPrefetch()
            return
        }
        if ExtendedAudio.extensions.contains(track.url.pathExtension.lowercased()) {
            audio.clearNext()
            guard prefetch?.url != track.url else { return }
            cancelPrefetch()
            prefetch = (
                track.url,
                Task {
                    let decoder = try StreamingAudio(source: track.url)
                    do {
                        let first = try await decoder.read()
                        try Task.checkCancellation()
                        return (decoder, first)
                    } catch {
                        decoder.cancel()
                        throw error
                    }
                }
            )
            return
        }
        cancelPrefetch()
        guard audio.upcomingEntryID != id else { return }
        guard let file = try? ExtendedAudio.readyFile(track.url) else {
            audio.clearNext()
            return
        }
        _ = audio.preload(file, id: id)
    }
    private func refreshScheduledNext() {
        save()
        guard let player, isPlaying || preparingPlayback else { return }
        preloadNext(on: player)
        diagnostics.record(.queueEdited)
    }

    func exportAudioDiagnostics() {
        let panel = NSSavePanel()
        panel.title = "Export Audio Diagnostics"
        panel.nameFieldStringValue = "Still-Music-audio-diagnostics.json"
        panel.allowedContentTypes = [.json]
        panel.message =
            "Contains recent audio events and numeric device/rate information. No song names or file paths. Nothing is uploaded."
        panel.begin { [weak self] response in
            guard response == .OK, let self, let url = panel.url else { return }
            do { try self.diagnostics.exportData().write(to: url, options: .atomic) } catch {
                self.message = "Couldn’t export audio diagnostics. \(error.localizedDescription)"
            }
        }
    }

    func toggleFavorite(_ track: Track) {
        if favoriteIDs.contains(track.id) { favoriteIDs.remove(track.id) } else { favoriteIDs.insert(track.id) }
        save()
    }

    // MARK: - Metadata refresh

    func refreshMetadata(onlyUnindexed: Bool = false) {
        guard !refreshing, !editingMetadata else { return }
        let candidates = tracks.filter { !onlyUnindexed || $0.metadataVersion != 3 }
        guard !candidates.isEmpty else { return }
        refreshing = true
        Task {
            let updated = await Task.detached(priority: .utility) {
                var results: [String: Track] = [:]
                for track in candidates {
                    if let refreshed = try? await Track.read(track.url) { results[track.id] = refreshed }
                }
                return results
            }.value
            tracks = tracks.map { updated[$0.id] ?? $0 }
            ArtworkStore.shared.clear()
            artworkRevision += 1
            if let current { loadArtwork(current) }
            refreshing = false
            if !onlyUnindexed, updated.count < candidates.count {
                message = "Updated \(updated.count) songs. Some files are unavailable; their saved details were kept."
            }
            updateNowPlaying()
            save()
        }
    }

    override init() {
        if let override = ProcessInfo.processInfo.environment["STILL_LIBRARY_PATH"] {
            storageURL = URL(fileURLWithPath: override)
        } else {
            // Preserve the original storage location across the Still Music rename.
            storageURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("Still/library.json")
        }
        libraryHealthScanner = LibraryHealthScanner(
            cacheURL: storageURL.deletingPathExtension().appendingPathExtension("health-cache.json"))
        persistence = LibraryPersistence(url: storageURL)
        diagnostics = AudioDiagnostics(
            storageURL: storageURL.deletingPathExtension().appendingPathExtension("audio-diagnostics.json"))
        outputRate = OutputSampleRate(diagnostics: diagnostics)
        super.init()
        volumeControl.onChange = { [weak self] value in
            guard let self else { return }
            self.player?.volume = Float(value)
            self.libraryDirty = true
            self.volumeSaveTask?.cancel()
            self.volumeSaveTask = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
                self?.save()
            }
        }
        diagnostics.record(.sessionStarted)
        do { playlists = try PlaylistStorage.load(from: playlistsURL) } catch {
            playlistsReadable = false
            message = "Your playlists couldn’t be opened. \(error.localizedDescription)"
        }
        do {
            var saved = try LibraryStorage.load(from: storageURL)
            if let resume = try? PlaybackPosition.load(beside: storageURL), resume.currentID == saved.currentID {
                saved.position = resume.position
            }
            listeningHistory = saved.listeningHistory ?? ListeningHistory()
            listeningHistory.prune()
            tracks = saved.tracks
            queue = saved.queue ?? PlaybackQueue()
            sortPreferences = saved.sortPreferences ?? [:]
            favoriteIDs = saved.favoriteIDs ?? []
            theme = ["system", "light", "black"].contains(saved.theme ?? "") ? saved.theme! : "system"
            volume = saved.volume.isFinite ? Double(min(1, max(0, saved.volume))) : 1
            if let track = tracks.first(where: { $0.id == saved.currentID }) ?? tracks.first {
                select(track, autoplay: false, startAt: saved.currentID == track.id ? saved.position : 0)
            }
        } catch {
            libraryReadable = false
            message = "Your saved library couldn’t be opened. \(error.localizedDescription)"
        }
        loadingLibrary = false
        save()
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        if FileManager.default.fileExists(atPath: foldersURL.path) {
            watchedFolders = (try? WatchedFolders.load(from: foldersURL)) ?? WatchedFolders()
        } else {
            watchedFolders.include(tracks.map(\.url))
            try? watchedFolders.save(to: foldersURL)
        }
        rescanFoldersIfNeeded()
        folderScanTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.rescanFoldersIfNeeded() }
        }
        folderScanTimer?.tolerance = 15
        deviceMonitor = OutputDeviceMonitor { [weak self] in self?.outputDeviceChanged() }
        let workspaceNotifications = NSWorkspace.shared.notificationCenter
        sleepObservers = [
            workspaceNotifications.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) {
                [weak self] _ in MainActor.assumeIsolated { self?.systemWillSleep() }
            },
            workspaceNotifications.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) {
                [weak self] _ in MainActor.assumeIsolated { self?.systemDidWake() }
            },
        ]
        configureRemoteCommands()
        refreshMetadata(onlyUnindexed: true)
    }

    // MARK: - Folder scanning and import

    func rescanFoldersIfNeeded(force: Bool = false) {
        guard !shuttingDown, !importing, folderScanTask == nil,
            (force || Date().timeIntervalSince(lastFolderScan) >= 60), (!watchedFolders.paths.isEmpty || !tracks.isEmpty)
        else { return }
        scanningFolders = true
        lastFolderScan = Date()
        let urls = watchedFolders.urls
        let excluded = Set(tracks.map(\.id))
        folderScanTask = Task {
            let worker = Task.detached(priority: .utility) { await LibraryImporter.scan(urls, excluding: excluded) }
            let result = await withTaskCancellationHandler {
                await worker.value
            } onCancel: {
                worker.cancel()
            }
            defer {
                folderScanTask = nil
                scanningFolders = false
            }
            guard !Task.isCancelled, !shuttingDown else { return }
            // Recheck at merge time: a manual import/removal can happen during the scan.
            let existing = Set(tracks.map(\.id))
            let additions = result.tracks.filter { !existing.contains($0.id) }
            tracks.append(contentsOf: additions)
            let snapshot = tracks
            let repair = Task.detached(priority: .utility) { LibraryReconciliation.inspect(snapshot) }
            let replacements = await withTaskCancellationHandler {
                await repair.value
            } onCancel: {
                repair.cancel()
            }
            guard !Task.isCancelled, !shuttingDown else { return }
            if !preparingPlayback {
                reconcileLibraryPaths(replacements.replacements, snapshot: snapshot)
                removeDeletedLibraryFiles(replacements.deletedIDs, snapshot: snapshot)
            }
            if currentID == nil, let first = tracks.first { select(first, autoplay: false) }
            save()
        }
    }

    private func reconcileLibraryPaths(_ replacements: [String: String], snapshot: [Track]) {
        // A manual import/removal or metadata refresh may have run during disk checks.
        let checked = Dictionary(snapshot.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let live = Dictionary(tracks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let valid = replacements.filter { old, new in
            live[old] != nil && live[new] != nil && live[old] == checked[old] && live[new] == checked[new]
        }
        guard !valid.isEmpty else { return }
        let backup = storageURL.deletingPathExtension().appendingPathExtension("before-path-repair.json")
        do {
            if !FileManager.default.fileExists(atPath: backup.path) {
                try LibraryStorage.save(
                    LibrarySnapshot(
                        tracks: tracks, currentID: currentID, position: position,
                        volume: Float(volume), favoriteIDs: favoriteIDs, theme: theme, sortPreferences: sortPreferences,
                        queue: queue, listeningHistory: listeningHistory), to: backup)
            }
        } catch {
            message = "Couldn’t back up the library before repairing moved songs."
            return
        }
        var updatedPlaylists = playlists
        for index in updatedPlaylists.indices { updatedPlaylists[index].reconcilePaths(valid) }
        do { try commitPlaylists(updatedPlaylists) } catch {
            message = "Couldn’t update playlists for moved songs. \(error.localizedDescription)"
            return
        }
        favoriteIDs = Set(favoriteIDs.map { valid[$0] ?? $0 })
        queue.reconcilePaths(valid)
        listeningHistory.reconcilePaths(valid)
        libraryDirty = true
        if let id = currentID, let replacement = valid[id] { currentID = replacement }
        tracks.removeAll { valid[$0.id] != nil }
        // The currently open audio file can continue playing; no graph restart.
        refreshScheduledNext()
    }

    private func removeDeletedLibraryFiles(_ ids: Set<String>, snapshot: [Track]) {
        guard libraryReadable, playlistsReadable else { return }
        let checked = Dictionary(snapshot.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let deleted = ids.filter { id in
            // Recheck existence before committing in case a file was restored during the scan.
            trackIndex[id] == checked[id] && trackIndex[id] != nil
                && LibraryReconciliation.isMissing(URL(fileURLWithPath: id))
        }
        guard !deleted.isEmpty else { return }
        var updated = playlists
        for index in updated.indices {
            for id in deleted { updated[index].remove(id) }
        }
        do { try commitPlaylists(updated) } catch {
            message = "Couldn’t update playlists for deleted songs. \(error.localizedDescription)"
            return
        }
        player?.synchronizeQueueBoundary()
        if let id = currentID, deleted.contains(id) {
            stop()
            currentID = nil
            position = 0
            artworkTask?.cancel()
            lyricsTask?.cancel()
            artwork = nil
            lyrics = Lyrics()
            loadingLyrics = false
            canDeleteLyrics = false
            hasUnsavedLyrics = false
        }
        for id in deleted { queue.remove(id) }
        favoriteIDs.subtract(deleted)
        selectedSongIDs.subtract(deleted)
        tracks.removeAll { deleted.contains($0.id) }
        cancelPrefetch()
        refreshScheduledNext()
        updateNowPlaying()
    }

    private(set) var songDeletionCount = 0

    var canDeleteSong: Bool {
        libraryReadable && playlistsReadable && !loadingLibrary && !importing && !scanningFolders
            && !refreshing && !editingMetadata && !savingCover && !savingLyrics && !shuttingDown
    }

    func deleteSongFile(_ song: Track) {
        guard canDeleteSong, trackIndex[song.id] != nil else {
            message = "Wait for the current library operation to finish before deleting a song."
            return
        }
        // Synchronize a gapless transition before deciding whether this is the current song.
        player?.synchronizeQueueBoundary()
        let deletingCurrent = currentID == song.id
        if deletingCurrent { stop() }
        do {
            try SongFileDeletion.delete(song.url)
        } catch {
            message = "Couldn’t delete “\(song.title)”. Its library entry was kept. \(error.localizedDescription)"
            return
        }

        var updated = playlists
        for index in updated.indices { updated[index].remove(song.id) }
        var persistenceWarning: String?
        do { try commitPlaylists(updated) } catch {
            playlists = updated
            persistenceWarning = "The file was deleted, but playlist changes couldn’t be saved. \(error.localizedDescription)"
        }
        queue.remove(song.id)
        favoriteIDs.remove(song.id)
        selectedSongIDs.remove(song.id)
        if deletingCurrent {
            currentID = nil
            position = 0
            artworkTask?.cancel()
            lyricsTask?.cancel()
            artwork = nil
            lyrics = Lyrics()
            loadingLyrics = false
            canDeleteLyrics = false
            hasUnsavedLyrics = false
        }
        songDeletionCount += 1
        tracks.removeAll { $0.id == song.id }
        cancelPrefetch()
        refreshScheduledNext()
        updateNowPlaying()
        save()
        if let persistenceWarning { message = persistenceWarning }
    }

    func chooseFiles() {
        guard !choosingFiles, !importing else { return }
        choosingFiles = true
        let panel = NSOpenPanel()
        panel.title = "Add music"
        panel.message = "Choose audio files or a folder. Your files stay where they are."
        panel.prompt = "Add music"
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes =
            [.audio, .folder] + ["opus", "ogg", "oga", "ape", "wv"].compactMap { UTType(filenameExtension: $0) }
        panel.begin { [weak self] response in
            Task { @MainActor in
                self?.choosingFiles = false
                if response == .OK { self?.add(panel.urls) }
            }
        }
    }

    func add(_ urls: [URL]) {
        guard !importing, !urls.isEmpty else { return }
        watchedFolders.include(urls)
        try? watchedFolders.save(to: foldersURL)
        importing = true
        message = nil
        let existing = Set(tracks.map(\.id))
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                await LibraryImporter.scan(urls, excluding: existing)
            }.value
            guard !shuttingDown else {
                importing = false
                return
            }
            let currentIDs = Set(tracks.map(\.id))
            tracks.append(contentsOf: result.tracks.filter { !currentIDs.contains($0.id) })
            try? watchedFolders.save(to: foldersURL)
            importing = false
            if currentID == nil, let first = tracks.first { select(first, autoplay: false) }
            if !result.failed.isEmpty {
                let names = result.failed.prefix(3).joined(separator: ", ")
                message =
                    "Couldn’t read \(names)\(result.failed.count > 3 ? " and \(result.failed.count - 3) more" : ""). Check that the files are readable and use a supported audio format."
            } else if result.tracks.isEmpty {
                message = "No new music found. These files may already be in your library."
            }
            save()
        }
    }

    // MARK: - Track selection and playback preparation

    func select(_ track: Track, autoplay: Bool = true, startAt: Double = 0, continuingListen: Bool = false) {
        if !continuingListen { listenSession.reset() } else { listenSession.interrupt() }
        if queue.current?.trackID != track.id { queue.reset(tracks.map(\.id), startingAt: track.id) }
        let changingTrack = currentID != track.id
        stopRendering()
        currentID = track.id
        position = min(max(0, startAt), track.duration)
        // Resume/reseek the audio without replacing visible artwork or lyrics.
        // In-flight metadata loads can also finish normally for this same song.
        if changingTrack {
            loadLyrics(track)
            artwork = nil
            artworkTask?.cancel()
            loadArtwork(track)
        }
        preparingPlayback = autoplay
        enqueueAudioOperation { [weak self] in
            guard let self else { return }
            if autoplay { await self.startPlayback(track, at: startAt) } else { await self.restoreOutputRate() }
        }
        updateNowPlaying()
        save()
    }

    private func startPlayback(_ track: Track, at seconds: Double, matchRate: Bool = true) async {
        guard !systemSleeping else { return }
        preparingPlayback = true
        do {
            let extended = ExtendedAudio.extensions.contains(track.url.pathExtension.lowercased())
            let startSeconds = seconds >= track.duration - 0.05 ? 0 : max(0, seconds)
            var stream: (StreamingAudio, AVAudioPCMBuffer?)?
            var file: AVAudioFile?
            if extended {
                if startSeconds == 0, let prepared = prefetch, prepared.url == track.url {
                    prefetch = nil
                    stream = try await withTaskCancellationHandler {
                        try await prepared.task.value
                    } onCancel: {
                        prepared.task.cancel()
                    }
                } else {
                    cancelPrefetch()
                    let decoder = try await Task.detached(priority: .userInitiated) { try StreamingAudio(source: track.url, seconds: startSeconds) }.value
                    if Task.isCancelled { decoder.cancel(); throw CancellationError() }
                    stream = (decoder, try await decoder.read())
                }
            } else {
                cancelPrefetch()
                file = try await Task.detached(priority: .userInitiated) { try OpenedAudioFile(url: track.url) }.value.file
            }
            // Dispose an unadopted decoder if cancellation occurs during device setup.
            var adoptedStream = false
            defer { if !adoptedStream { stream?.0.cancel() } }
            try Task.checkCancellation()
            let sourceRate = stream?.0.format.sampleRate ?? file!.processingFormat.sampleRate
            if !matchOutputRate { await restoreOutputRate() }
            guard !Task.isCancelled else { return }
            // Rendering is stopped and faded to silence before any device write.
            // Failure leaves us using the device's current format without user-facing noise.
            // Recover at the current hardware rate after a mid-song configuration
            // change. Reasserting our rate here can fight another client/device
            // change and provoke another reset. New tracks/routes still match.
            _ = try? await outputRate.match(source: sourceRate, enabled: matchOutputRate && matchRate)
            guard !Task.isCancelled, currentID == track.id else { return }
            let audio: any AudioPlayback
            if let stream {
                let streaming = try StreamPlayback(
                    decoder: stream.0, first: stream.1, duration: track.duration,
                    equalizer: equalizer, monoAudio: monoAudio)
                streaming.onFailure = { [weak self, weak streaming] error in
                    guard let self, let streaming, self.player === streaming else { return }
                    self.pause()
                    self.message = "Couldn’t play this song. \(error.localizedDescription)"
                }
                audio = streaming
                adoptedStream = true
            } else {
                audio = try EnginePlayback(file: file!, equalizer: equalizer, monoAudio: monoAudio)
            }
            audio.volume = Float(volume)
            audio.onNeedsNext = { [weak self, weak audio] in
                guard let self, let audio, self.player === audio else { return }
                self.preloadNext(on: audio)
            }
            audio.onAdvance = { [weak self, weak audio] entryID in
                guard let self, let audio, self.player === audio else { return }
                if entryID == self.repeatEntryID {
                    self.listenSession.reset()
                    self.position = audio.currentTime
                    self.updateNowPlaying()
                    self.save()
                    return
                }
                guard self.queue.nextEntry?.id == entryID,
                    let id = self.queue.advance(), let track = self.trackIndex[id]
                else { return }
                self.diagnostics.record(.gaplessAdvance)
                self.listenSession.reset()
                self.currentID = track.id
                self.position = audio.currentTime
                self.artwork = nil
                self.loadArtwork(track)
                self.loadLyrics(track)
                self.updateNowPlaying()
                self.save()
            }
            audio.onCompletion = { [weak self, weak audio] in
                guard let self, let audio, self.player === audio else { return }
                self.isPlaying = false
                if self.repeatsCurrentSong, let track = self.current {
                    self.select(track)
                } else if self.hasNext {
                    self.next()
                } else {
                    self.stopRendering()
                    self.position = audio.duration
                    self.enqueueAudioOperation { [weak self] in await self?.restoreOutputRate() }
                    self.updateNowPlaying()
                    self.save()
                }
            }
            audio.onConfigurationChange = { [weak self, weak audio] in
                guard let self, let audio, self.player === audio, self.isPlaying || self.preparingPlayback else {
                    return
                }
                self.outputDeviceChanged(matchRate: false)
            }
            player = audio
            let start = seconds >= audio.duration - 0.05 ? 0 : seconds
            try await audio.playWithFade(from: max(0, start))
            guard !Task.isCancelled, player === audio else { return }
            position = start
            isPlaying = true
            preparingPlayback = false
            diagnostics.record(.engineStarted, sourceRate: sourceRate, outputRate: audio.outputRate)
        } catch {
            // The operation that canceled this start owns playback state and teardown.
            guard !Task.isCancelled, currentID == track.id else { return }
            message = "Couldn’t play this song. \(error.localizedDescription)"
            diagnostics.record(.playbackFailed, status: AudioDiagnostics.statusCode(error))
            stopRendering()
            await drainPlayers()
            await restoreOutputRate()
        }
        updateNowPlaying()
        save()
    }

    func togglePlayback() {
        if isPlaying || preparingPlayback {
            pause()
            return
        }
        if let track = current ?? tracks.first {
            select(track, startAt: position, continuingListen: position < track.duration - 0.05)
        }
    }

    var canWriteEmbeddedLyrics: Bool {
        current.map { EmbeddedLyricsWriter.supports($0.url) } ?? false
    }

    // MARK: - Lyrics actions and loading

    func uploadLyrics() {
        guard let track = current, !uploadingLyrics, !savingLyrics else { return }
        let panel = NSOpenPanel()
        panel.title = "Choose lyrics for \(track.title)"
        panel.allowedContentTypes = [UTType(filenameExtension: "lrc") ?? .plainText, .plainText]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        uploadingLyrics = true
        panel.begin { [weak self] response in
            guard let self else { return }
            guard response == .OK, let url = panel.url else {
                self.uploadingLyrics = false
                return
            }
            let root = self.importedLyricsRoot
            Task { @MainActor in
                defer { self.uploadingLyrics = false }
                do {
                    try await Task.detached(priority: .utility) {
                        let access = url.startAccessingSecurityScopedResource()
                        defer { if access { url.stopAccessingSecurityScopedResource() } }
                        try ImportedLyrics.save(from: url, for: track.url, root: root)
                    }.value
                    if self.currentID == track.id { self.loadLyrics(track) }
                } catch {
                    self.message =
                        "Couldn’t import lyrics. Choose a nonempty .lrc or .txt file under 8 MB. \(error.localizedDescription)"
                }
            }
        }
    }

    func deleteLyrics() {
        guard let track = current, canWriteEmbeddedLyrics, !lyrics.isEmpty,
            !savingLyrics, !uploadingLyrics, !savingCover, !editingMetadata, !loadingLyrics
        else { return }
        let alert = NSAlert()
        alert.messageText = "Delete lyrics?"
        alert.informativeText =
            "Remove embedded lyrics from \(track.url.lastPathComponent) and clear this song’s lyrics in Still Music? This cannot be undone. Separate .lrc and .txt files will remain on disk and may still show lyrics in other players. To remove only your unsaved changes, use Discard changes instead."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        guard currentID == track.id, !savingLyrics, !uploadingLyrics, !savingCover else { return }
        editEmbeddedLyrics(nil, track: track)
    }

    func writeLyricsToFile() {
        guard let track = current, canWriteEmbeddedLyrics, !lyrics.isEmpty,
            !savingLyrics, !uploadingLyrics, !savingCover, !editingMetadata, !loadingLyrics
        else { return }
        let snapshot = lyrics
        let alert = NSAlert()
        alert.messageText = "Write lyrics to file?"
        alert.informativeText =
            "Replace all embedded lyrics in \(track.url.lastPathComponent) with the lyrics currently displayed? Existing embedded lyrics will be overwritten. Audio and other song tags are preserved."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Write lyrics")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        guard currentID == track.id, !savingLyrics, !uploadingLyrics, !savingCover else { return }
        editEmbeddedLyrics(snapshot, track: track)
    }

    private func editEmbeddedLyrics(_ replacement: Lyrics?, track: Track) {
        lyricsTask?.cancel()
        loadingLyrics = false
        savingLyrics = true
        let root = importedLyricsRoot
        Task { [self] in
            defer { savingLyrics = false }
            do {
                try await Task.detached(priority: .utility) {
                    try EmbeddedLyricsWriter.write(replacement, to: track.url)
                }.value
                do {
                    try ImportedLyrics.setMode(replacement == nil ? .deleted : .written, for: track.url, root: root)
                } catch {
                    message =
                        "The audio file was updated, but Still couldn’t update its lyrics preference. \(error.localizedDescription)"
                }
                if currentID == track.id {
                    lyrics = replacement ?? Lyrics()
                    hasUnsavedLyrics = false
                    canDeleteLyrics = replacement != nil
                }
            } catch {
                message =
                    "Couldn’t \(replacement == nil ? "delete" : "write") embedded lyrics. \(error.localizedDescription)"
            }
        }
    }

    func discardLyricsChanges() {
        guard let track = current, hasUnsavedLyrics, !loadingLyrics,
            !savingLyrics, !uploadingLyrics
        else { return }
        lyricsTask?.cancel()
        do {
            try ImportedLyrics.discard(for: track.url, root: importedLyricsRoot)
            loadLyrics(track)
        } catch {
            message = "Couldn’t discard the lyrics draft. \(error.localizedDescription)"
        }
    }

    func findCurrentLyricsOnline() {
        guard let track = current, !loadingLyrics, !savingLyrics, !uploadingLyrics else { return }
        loadLyrics(track, requestedOnline: true)
    }

    private func loadLyrics(_ track: Track, requestedOnline: Bool = false) {
        lyricsTask?.cancel()
        lyrics = Lyrics()
        canDeleteLyrics = false
        hasUnsavedLyrics = false
        loadingLyrics = true
        let root = importedLyricsRoot
        let importedURL = ImportedLyrics.file(for: track.url, root: root)
        lyricsTask = Task {
            let worker = Task.detached(priority: .utility) {
                let mode = try? ImportedLyrics.mode(for: track.url, root: root)
                if mode == .deleted { return (Lyrics(), true, false) }
                if mode == .written { return (await LyricsLoader.embedded(track.url) ?? Lyrics(), true, false) }
                if mode == .local { return (await LyricsLoader.load(track.url), true, false) }
                if let imported = try? ImportedLyrics.read(importedURL) { return (imported, true, true) }
                return (await LyricsLoader.load(track.url), false, false)
            }
            let (loaded, skipAutomaticLookup, loadedDraft) = await withTaskCancellationHandler {
                await worker.value
            } onCancel: {
                worker.cancel()
            }
            var result = loaded
            var isDraft = loadedDraft
            guard !Task.isCancelled, currentID == track.id else { return }
            if requestedOnline || (!skipAutomaticLookup && result.lines.isEmpty && findLyricsOnline) {
                let online = (try? await onlineMetadata.lyrics(for: track)) ?? Lyrics()
                guard !Task.isCancelled, currentID == track.id else { return }
                if findLyricsOnline || requestedOnline {
                    let replacement = requestedOnline && !online.isEmpty ? online : result.preferringSynced(online)
                    if replacement != result {
                        do {
                            try ImportedLyrics.save(replacement, for: track.url, root: root)
                            result = replacement
                            isDraft = true
                        } catch {
                            message = "Couldn’t save these lyrics in Still Music. \(error.localizedDescription)"
                        }
                    }
                }
            }
            guard !Task.isCancelled, currentID == track.id else { return }
            lyrics = result
            hasUnsavedLyrics = isDraft
            canDeleteLyrics = !result.isEmpty
            loadingLyrics = false
        }
    }

    // MARK: - Artwork

    private func loadArtwork(_ track: Track) {
        artworkTask?.cancel()
        artworkTask = Task {
            let image = await ArtworkStore.shared.image(for: track.url)
            guard !Task.isCancelled, currentID == track.id else { return }
            guard !Task.isCancelled, currentID == track.id else { return }
            artwork = image
            updateNowPlaying()
        }
    }

    private func albumTracks(_ track: Track) -> [Track] {
        guard !track.album.isEmpty else { return [track] }
        return tracks.filter { $0.album == track.album && $0.displayAlbumArtist == track.displayAlbumArtist }
    }

    func chooseAlbumCover(_ track: Track) {
        guard !savingCover, !choosingCover else { return }
        choosingCover = true
        let panel = NSOpenPanel()
        panel.title = "Choose Album Cover"
        panel.allowedContentTypes = [.jpeg, .png]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.begin { [weak self] response in
            guard let self else { return }
            self.choosingCover = false
            guard response == .OK, let url = panel.url else { return }
            Task {
                do {
                    let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                    guard size < 16 * 1024 * 1024 else { throw FLACArtworkWriter.WriteError.invalidImage }
                    let data = try Data(contentsOf: url)
                    await self.applySelectedCover(data, for: track)
                } catch { self.message = error.localizedDescription }
            }
        }
    }
    func applySelectedCover(_ data: Data, for track: Track) async {
        guard !savingCover, !savingLyrics, !editingMetadata else { return }
        savingCover = true
        defer { savingCover = false }
        let album = albumTracks(track)
        do { try ArtworkStore.shared.setCover(data, tracks: album) } catch {
            message = "Couldn’t save the selected cover. \(error.localizedDescription)"
            return
        }
        if writeCoversIntoFiles {
            var failures = 0
            for song in album where FileMetadata.supports(song.url) {
                guard writeCoversIntoFiles, !shuttingDown else { break }
                let succeeded = await Task.detached(priority: .utility) {
                    do {
                        try FileMetadata.writeArtwork(data, to: song.url)
                        return true
                    } catch { return false }
                }.value
                if !succeeded { failures += 1 }
            }
            if failures > 0 {
                message =
                    "The cover is saved in Still Music, but couldn’t be written to \(failures) audio file(s). Check file permissions and available disk space."
            }
        }
        ArtworkStore.shared.clear()
        artworkRevision += 1
        if let current { loadArtwork(current) }
    }

    // MARK: - Transport controls

    func startSleepTimer(for duration: Duration) {
        sleepTimer.start(for: duration) { [weak self] in
            guard let self, self.isPlaying || self.preparingPlayback else { return }
            self.pause()
        }
    }

    func pause() {
        listenSession.interrupt()
        cancelPrefetch()
        diagnostics.record(.playbackPaused)
        stopRendering()
        // A temporary pause retains the matched rate; terminal stop restores it.
        enqueueAudioOperation {}
        updateNowPlaying()
        save()
    }

    func stop() {
        cancelPrefetch()
        diagnostics.record(.playbackStopped)
        stopRendering()
        enqueueAudioOperation { [weak self] in await self?.restoreOutputRate() }
        updateNowPlaying()
        save()
    }

    func next() {
        if let id = queue.advance(), let track = trackIndex[id] { select(track) }
    }

    func previous() {
        if position > 3 {
            listenSession.reset()
            seek(to: 0)
            return
        }
        if let id = queue.previous(), let track = trackIndex[id] {
            select(track)
        } else {
            seek(to: 0)
        }
    }

    var hasNext: Bool { queue.hasNext }

    func seek(to seconds: Double) {
        listenSession.interrupt()
        guard let track = current else { return }
        position = min(max(0, seconds), track.duration)
        if preparingPlayback {
            select(track, startAt: position, continuingListen: true)
            return
        }
        if isPlaying, let player {
            if player is StreamPlayback {
                select(track, startAt: position, continuingListen: true)
                return
            }
            do { try (player as? EnginePlayback)?.play(from: position) } catch {
                pause()
                message = "Couldn’t seek. \(error.localizedDescription)"
            }
        }
        updateNowPlaying()
    }

    // MARK: - Persistence and listening history

    func save() {
        guard !loadingLibrary, libraryReadable else { return }
        let snapshot =
            libraryDirty
            ? LibrarySnapshot(
                tracks: tracks, currentID: currentID, position: position, volume: Float(volume), favoriteIDs: favoriteIDs,
                theme: theme, sortPreferences: sortPreferences, queue: queue, listeningHistory: listeningHistory) : nil
        libraryDirty = false
        persistence.submit(library: snapshot, position: PlaybackPosition(currentID: currentID, position: position)) {
            [weak self] error in
            if let error {
                Task { @MainActor in
                    self?.libraryDirty = true
                    self?.message = "Your library couldn’t be saved. \(error)"
                }
            }
        }
    }

    private func tick() {
        if isPlaying { position = player?.currentTime ?? 0 }
        if let current,
            listenSession.observe(
                position: position, duration: current.duration, playing: isPlaying,
                uptime: ProcessInfo.processInfo.systemUptime)
        {
            listeningHistory.record(current.id)
            libraryDirty = true
            if section.isDiscovery || selectedPlaylist?.smartRules != nil {
                cachedVisibleTracks = nil
                cachedSelectedSongs = nil
                cachedSortedTracks = nil
                objectWillChange.send()
            }
            save()
        } else if !isPlaying {
            listenSession.interrupt()
        }
        historyRefreshTicks += 1
        if historyRefreshTicks >= 240 {
            historyRefreshTicks = 0
            if section.isDiscovery || selectedPlaylist?.smartRules != nil {
                cachedVisibleTracks = nil
                cachedSelectedSongs = nil
                cachedSortedTracks = nil
                objectWillChange.send()
            }
        }
        ticks += 1
        if ticks >= 40 {
            ticks = 0
            if isPlaying { save() }
        }
    }

    private func configureRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in if self?.isPlaying == false { self?.togglePlayback() } }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.pause() }
            return .success
        }
        center.stopCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.stop() }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.togglePlayback() }
            return .success
        }
        center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.next() }
            return .success
        }
        center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.previous() }
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            Task { @MainActor in self?.seek(to: event.positionTime) }
            return .success
        }
    }

    private func updateNowPlaying() {
        let info = MPNowPlayingInfoCenter.default()
        guard let track = current else {
            info.nowPlayingInfo = nil
            info.playbackState = .stopped
            return
        }
        var values: [String: Any] = [
            MPMediaItemPropertyTitle: track.title, MPMediaItemPropertyArtist: track.artist,
            MPMediaItemPropertyAlbumTitle: track.album, MPMediaItemPropertyPlaybackDuration: track.duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: position,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
        ]
        if let artwork {
            values[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: artwork.size) { _ in artwork }
        }
        info.nowPlayingInfo = values
        info.playbackState = isPlaying ? .playing : .paused
        MPRemoteCommandCenter.shared().nextTrackCommand.isEnabled = hasNext
    }
    @Published var editingTracks: [Track] = []
    @Published var showingMetadataEditor = false
    @Published var artworkSearchTrack: Track?
    @Published private(set) var editingMetadata = false

    func editSongInfo(_ songs: [Track]) {
        editingTracks = songs.filter { FileMetadata.supports($0.url) }
        showingMetadataEditor = !editingTracks.isEmpty
        if editingTracks.isEmpty { message = "Tag editing supports FLAC, MP3 and M4A files." }
    }

    let metadataProgress = MetadataProgress()
    func cancelMetadataUpdate() { metadataProgress.cancellationRequested = true }

    func writeSongInfo(_ fields: [String: String], songs: [Track]) async -> String? {
        guard !editingMetadata, !refreshing, !savingCover, !savingLyrics else {
            return "Another file edit is in progress."
        }
        editingMetadata = true
        metadataProgress.completed = 0
        metadataProgress.total = songs.count
        metadataProgress.failureCount = 0
        metadataProgress.cancellationRequested = false
        defer { editingMetadata = false }
        var failures: [String] = []
        var edits: [String: Track] = [:]
        for song in songs {
            if metadataProgress.cancellationRequested { break }
            do {
                let updated = try await Task.detached(priority: .utility) {
                    try FileMetadata.write(fields, to: song.url)
                    return try await Track.read(song.url)
                }.value
                edits[song.id] = updated
            } catch { failures.append("\(song.title): \(error.localizedDescription)") }
            metadataProgress.completed += 1
            metadataProgress.failureCount = failures.count
        }
        if !edits.isEmpty {
            tracks = tracks.map { edits[$0.id] ?? $0 }
            artworkRevision += 1
            if let current { loadArtwork(current) }
        }
        updateNowPlaying()
        save()
        if let current { loadLyrics(current) }
        if metadataProgress.cancellationRequested || !failures.isEmpty {
            return
                "Updated \(edits.count) of \(songs.count) songs. \(failures.count) failed. \(songs.count - metadataProgress.completed) not attempted."
                + (failures.isEmpty ? "" : "\n" + failures.joined(separator: "\n"))
        }
        return nil
    }

}
