import AppKit
import Combine
import StillCore
import SwiftUI

@main struct SelectionChecks {
    @MainActor static func main() async throws {
        _ = NSApplication.shared
        try await checkLyricsScrolling()
        var menuBuilds = 0, invoked = 0
        let buttons = (0..<600).map { _ in
            let button = SongActionButton.MenuButton()
            button.actions = {
                menuBuilds += 1
                return [.command("Details") { invoked += 1 },
                        .command("Disabled", enabled: false) { invoked += 100 },
                        .separator,
                        .submenu("Playlist", [.command("Add") { invoked += 10 }])]
            }
            return button
        }
        precondition(menuBuilds == 0, "Scrolling must not construct unopened menus")
        let menu = SongAction.menu(buttons[0].actions())
        precondition(menuBuilds == 1 && menu.items.count == 4 && !menu.autoenablesItems)
        precondition(menu.items[1].isEnabled == false && menu.items[2].isSeparatorItem)
        precondition(menu.items[3].submenu?.items.first?.title == "Add")
        for item in menu.items.prefix(2) {
            if let action = item.action { _ = NSApp.sendAction(action, to: item.target, from: item) }
        }
        precondition(invoked == 1, "Disabled actions must not run")
        print("PASS: 600 row buttons create zero unopened menus; submenu ordering, disabled actions and command routing preserved")
        try checkNativeBulkSelection()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("StillSelection-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = root.appendingPathComponent("library.json")
        let data = """
        {"tracks":[
          {"url":"file:///test/a.wav","title":"Alpha","artist":"Artist","album":"Album","duration":180,"sampleRate":44100,"bitDepth":16,"codec":"WAV","metadataVersion":3},
          {"url":"file:///test/b.wav","title":"Beta","artist":"Artist","album":"Album","duration":180,"sampleRate":44100,"bitDepth":16,"codec":"WAV","metadataVersion":3}
        ],"position":0,"volume":1}
        """.data(using: .utf8)!
        try data.write(to: library)
        setenv("STILL_LIBRARY_PATH", library.path, 1)
        let model = PlayerModel()
        var playerUpdates = 0, selectionUpdates = 0, listUpdates = 0
        let playerToken = model.objectWillChange.sink { playerUpdates += 1 }
        let selectionToken = model.songSelection.objectWillChange.sink { selectionUpdates += 1 }
        let listToken = model.songSelection.programmaticChanges.sink { _ in listUpdates += 1 }
        model.selectedSongIDs = ["/test/a.wav", "/test/b.wav"]
        precondition(playerUpdates == 0 && selectionUpdates == 1 && listUpdates == 1)
        precondition(model.selectedSongs.map(\.title) == ["Alpha", "Beta"])
        model.selectedSongIDs = model.selectedSongIDs
        precondition(selectionUpdates == 1)
        model.songSelection.updateFromTable(model.selectedSongIDs)
        precondition(selectionUpdates == 1 && listUpdates == 1)
        model.songSelection.updateFromTable(["/test/b.wav"])
        precondition(model.selectedSongs.map(\.title) == ["Beta"] && playerUpdates == 0)
        precondition(selectionUpdates == 2 && listUpdates == 1)
        model.selectedSongIDs = ["/test/a.wav", "/test/b.wav"]
        model.search = "Alpha"
        precondition(model.selectedSongs.map(\.title) == ["Alpha"])
        model.search = ""
        model.setSortAscending(false)
        precondition(model.selectedSongs.map(\.title) == ["Beta", "Alpha"])
        model.section = .albums
        precondition(model.selectedSongIDs.isEmpty && model.selectedSongs.isEmpty)
        withExtendedLifetime((playerToken, selectionToken, listToken)) {}
        let updatesBeforeVolume = playerUpdates
        for step in 0...100 { model.volume = Double(step) / 100 }
        precondition(playerUpdates == updatesBeforeVolume, "Volume dragging must not publish library/player updates")
        precondition(model.volumeControl.value == 1)
        model.volume = 0.37
        print("PASS: 101 volume changes publish zero whole-player updates")
        model.section = .neverPlayed
        precondition(model.visibleTracks.count == 2)
        model.section = .recentlyAdded
        precondition(model.visibleTracks.map(\.title) == ["Beta", "Alpha"])
        let songs = model.visibleTracks
        model.toggleShuffle()
        let baseline = model.queue
        model.enqueue(songs, next: true)
        let nextEdit = model.queueFeedback!.id
        precondition(model.queue.upcoming.prefix(2).map(\.trackID) == songs.map(\.id))
        model.undoQueueEdit(nextEdit)
        precondition(model.queue == baseline && model.queueFeedback == nil)

        model.enqueue(songs + songs, next: false)
        let addEdit = model.queueFeedback!.id
        let withDuplicates = model.queue
        precondition(withDuplicates.upcomingCount == baseline.upcomingCount + 4)
        model.clearQueue()
        let clearEdit = model.queueFeedback!.id
        precondition(model.queue.upcomingCount == 0 && model.queue.current == withDuplicates.current)
        model.undoQueueEdit(addEdit)
        precondition(model.queue.upcomingCount == 0 && model.queueFeedback?.id == clearEdit)
        model.undoQueueEdit(clearEdit)
        precondition(model.queue == withDuplicates && model.queueFeedback == nil)

        model.clearQueue()
        let staleEdit = model.queueFeedback!.id
        model.toggleShuffle()
        model.undoQueueEdit(staleEdit)
        precondition(model.queue.upcomingCount == 0 && !model.queue.isShuffled && model.queueFeedback == nil)
        print("PASS: queue edits undo exact order and duplicate occurrences, and stale edits cannot overwrite later changes")
        var rules = SmartPlaylistRules()
        rules.artist = "Artist"
        try model.saveSmartPlaylist(name: "Smart collection", rules: rules, id: nil)
        precondition(model.visibleTracks.count == 2)
        let smartID = model.selectedPlaylist!.id
        rules.artist = "Does not match"
        try model.saveSmartPlaylist(name: "Smart collection", rules: rules, id: smartID)
        precondition(model.visibleTracks.isEmpty)
        await model.shutdown()
        let persisted = try LibraryStorage.load(from: library)
        precondition(abs(persisted.volume - 0.37) < 0.001)
        let savedPlaylists = try PlaylistStorage.load(from: library.deletingPathExtension().appendingPathExtension("playlists.json"))
        precondition(savedPlaylists.first?.smartRules?.artist == "Does not match")
        print("PASS: app volume persists; discovery and edited smart rules update visible songs and persist")
        print("PASS: selection never publishes player updates; duplicate assignments suppressed; binding, search, sorting and navigation keep selected-song actions correct")
        try await checkAlbumDeletion(in: root)
    }

    @MainActor private static func checkAlbumDeletion(in root: URL) async throws {
        let library = root.appendingPathComponent("deletion-library.json")
        let fixtures = try ["First", "Final", "Unrelated"].map { title -> [String: Any] in
            let url = root.appendingPathComponent("\(title).wav")
            try Data().write(to: url)
            return [
                "url": url.absoluteString, "title": title, "artist": "Artist",
                "album": title == "Unrelated" ? "Other album" : "Test album",
                "duration": 40, "sampleRate": 44100, "bitDepth": 16, "codec": "WAV", "metadataVersion": 3,
            ]
        }
        try JSONSerialization.data(withJSONObject: ["tracks": fixtures, "position": 0, "volume": 1]).write(to: library)
        setenv("STILL_LIBRARY_PATH", library.path, 1)
        let model = PlayerModel()
        for _ in 0..<100 where !model.canDeleteSong {
            try await Task.sleep(for: .milliseconds(10))
        }
        precondition(model.canDeleteSong, "Fixture library must finish its initial scan")
        model.section = .albums
        let album = model.groups.first { $0.title == "Test album" }!
        let first = album.tracks.first { $0.title == "First" }!
        let final = album.tracks.first { $0.title == "Final" }!

        model.setSortAscending(false)
        let albumOrder = model.visibleGroups.map(\.id)
        model.openGroup(album.id)
        precondition(model.visibleGroups.map(\.id) == albumOrder)
        model.closeGroup()

        model.search = album.title
        model.openGroup(album.id)
        precondition(model.search.isEmpty && model.visibleTracks.count == 2)
        model.search = first.title
        precondition(model.visibleTracks == [first] && model.visibleGroups.map(\.id) == [album.id])
        model.closeGroup()
        precondition(model.search == album.title && model.visibleGroups.map(\.id) == [album.id])
        print("PASS: the Albums list keeps its order and search while browsing album tracks")

        model.search = ""
        model.openGroup(album.id)
        model.deleteSongFile(first)
        precondition(model.selectedGroupID == album.id && model.visibleTracks == [final])
        precondition(model.message == nil && !FileManager.default.fileExists(atPath: first.id))

        model.search = final.title
        model.deleteSongFile(final)
        precondition(model.section == .albums && model.selectedGroupID == nil && model.search.isEmpty)
        precondition(model.visibleGroups.map(\.title) == ["Other album"] && model.visibleTracks.isEmpty)
        precondition(model.message == nil && !FileManager.default.fileExists(atPath: final.id))
        await model.shutdown()
        print("PASS: deleting songs keeps their album open until the final song and returns silently to Albums")
    }

    @MainActor private static func checkNativeBulkSelection() throws {
        let fixtures = (0..<2_500).map { index -> [String: Any] in
            [
                "url": "file:///test/selection-\(index).wav", "title": "Song \(index)", "artist": "Artist",
                "album": "Album", "duration": 40, "sampleRate": 44100, "bitDepth": 16, "codec": "WAV",
            ]
        }
        let data = try JSONSerialization.data(withJSONObject: fixtures)
        let tracks = try JSONDecoder().decode([Track].self, from: data)
        let selection = SongSelection()
        let configuration = SongTable(
            tracks: tracks, selection: selection, keyboardResultID: nil, rowHeight: 50,
            play: { _ in }, actions: { _ in [] }, row: { Text($0.title) })
        let table = SongTable<Text>.Table()
        table.addTableColumn(NSTableColumn(identifier: .init("Song")))
        table.allowsMultipleSelection = true
        table.allowsEmptySelection = true
        let coordinator = configuration.makeCoordinator()
        table.dataSource = coordinator
        table.delegate = coordinator
        coordinator.connect(to: table)
        coordinator.update(to: configuration, in: table)

        var changes = 0
        let token = selection.objectWillChange.sink { changes += 1 }
        table.selectAll(nil)
        precondition(selection.ids == Set(tracks.map(\.id)) && changes == 1)
        table.deselectAll(nil)
        precondition(selection.ids.isEmpty && changes == 2)
        selection.ids = [tracks[10].id]
        precondition(table.selectedRowIndexes == IndexSet(integer: 10) && changes == 3)
        selection.ids = []
        precondition(table.selectedRowIndexes.isEmpty && changes == 4)
        withExtendedLifetime(token) {}
        print("PASS: the 2,500-row native table applies Select All and Deselect All in one update each")

        selection.ids = [tracks[10].id, tracks[11].id]
        var remaining = tracks
        remaining.remove(at: 10)
        let afterDeletion = SongTable(
            tracks: remaining, selection: selection, keyboardResultID: nil, rowHeight: 50, songDeletionCount: 1,
            play: { _ in }, actions: { _ in [] }, row: { Text($0.title) })
        selection.ids.remove(tracks[10].id)
        coordinator.update(to: afterDeletion, in: table)
        precondition(table.numberOfRows == remaining.count && table.selectedRowIndexes == IndexSet(integer: 10))
        precondition(coordinator.tableView(table, typeSelectStringFor: nil, row: 10) == tracks[11].title)
        print("PASS: native row deletion keeps the surviving song selected at its new index")
    }
}
