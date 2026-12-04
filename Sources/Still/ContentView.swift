import AppKit
import Accessibility
import StillCore
import SwiftUI

// Keep using the property wrapper when building with SDKs that also export a
// same-named State macro; the command line tools need no SwiftUI macro plugin.
private typealias ViewState<Value> = SwiftUI.State<Value>

struct ContentView: View {
    @ObservedObject var model: PlayerModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var systemColorScheme
    @ViewState private var dropTargeted = false
    @ViewState private var columnVisibility: NavigationSplitViewVisibility = .all
    @ViewState private var detailsTrack: Track?
    @ViewState private var expandedNowPlaying = false
    @ViewState private var windowIsFullScreen = false
    @ViewState private var minimizeAfterFullScreen = false
    @AppStorage("StillLibraryTextSize") private var storedLibraryTextSize: Int?
    @AppStorage("StillLargerText") private var legacyLargerText = false
    @AppStorage("StillAnimateLyricFollowing") private var storedAnimateLyricFollowing: Bool?
    @ViewState private var showSmartPlaylist = false
    @ViewState private var editingSmartPlaylist: MusicPlaylist?
    @ViewState private var showPlaylistName = false
    @ViewState private var editingPlaylist: MusicPlaylist?
    @ViewState private var creatingPlaylistFrom: [Track] = []
    @ViewState private var playlistSongs: MusicPlaylist?
    @ViewState private var deletingPlaylist: MusicPlaylist?
    @ViewState private var deletingSong: Track?
    @ViewState private var showingMessage = false

    @ViewState private var availableWidth: CGFloat = 1000
    @ViewState private var keyboardResultID: String?
    @FocusState private var searchFocused: Bool
    @FocusState private var resultsFocused: Bool
    @StateObject private var findAction = FindMusicAction()

    private static let libraryTextSizes = 85...130
    private var libraryTextSize: Int {
        let size = storedLibraryTextSize ?? (legacyLargerText ? 125 : 100)
        return min(max(size, Self.libraryTextSizes.lowerBound), Self.libraryTextSizes.upperBound)
    }
    private var libraryTextScale: CGFloat { CGFloat(libraryTextSize) / 100 }
    private var animateLyricFollowing: Bool { storedAnimateLyricFollowing ?? !reduceMotion }
    private var compactWidth: CGFloat { 850 + 1000 * max(0, libraryTextScale - 1) }
    private var compact: Bool { availableWidth < compactWidth }

    var body: some View {
        windowContent
        // Let each column extend its own background behind the native title bar.
        .toolbarBackground(.hidden, for: .windowToolbar)
        .toolbar(expandedNowPlaying && windowIsFullScreen ? .hidden : .automatic, for: .windowToolbar)
        .toolbar {
            #if compiler(>=6.2)
            if #available(macOS 26.0, *) {
                libraryToolbar.sharedBackgroundVisibility(.hidden)
            } else {
                libraryToolbar
            }
            #else
            libraryToolbar
            #endif
            messageToolbar
        }
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: 12).strokeBorder(
                    Palette.accent, style: StrokeStyle(lineWidth: 2, dash: [8])
                )
                .padding(10).allowsHitTesting(false)
            }
        }
        .overlay(alignment: .topLeading) {
            if windowIsFullScreen {
                FullScreenWindowControls { window in
                    minimizeAfterFullScreen = true
                    window.toggleFullScreen(nil)
                }
                .frame(width: 64, height: 22, alignment: .leading)
                .padding(.leading, 20)
                .padding(.top, 12)
                .ignoresSafeArea(.container, edges: .top)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard !model.importing else { return false }
            model.add(urls)
            return !urls.isEmpty
        } isTargeted: {
            dropTargeted = $0
        }
    }

    private var windowContent: some View {
        GeometryReader { window in
            VStack(spacing: 0) {
                NavigationSplitView(columnVisibility: $columnVisibility) {
                    sidebar
                        .clipped()
                        .background(Palette.sidebar, ignoresSafeAreaEdges: .top)
                        .navigationSplitViewColumnWidth(min: 180, ideal: 230)
                        .toolbar(removing: .sidebarToggle)
                } detail: {
                    VStack(spacing: 0) {
                        ZStack(alignment: .bottom) {
                            VStack(spacing: 0) {
                                if model.section == .health {
                                    LibraryHealthView(
                                        tracks: model.tracks, scanner: model.libraryHealthScanner, textScale: libraryTextScale)
                                } else if model.section == .settings {
                                    settings
                                } else if model.tracks.isEmpty && model.section != .playlist {
                                    emptyState
                                } else {
                                    library
                                }
                                collapsedPlaybackBar
                            }
                            .allowsHitTesting(!expandedNowPlaying)
                            .accessibilityHidden(expandedNowPlaying)
                            if expandedNowPlaying {
                                nowPlaying
                                    .transition(reduceMotion ? .opacity : .move(edge: .bottom))
                                    .zIndex(1)
                            }
                        }
                        .clipped()
                        .animation(
                            reduceMotion ? .easeInOut(duration: 0.15) : .easeInOut(duration: 0.32),
                            value: expandedNowPlaying)
                    }
                    // Windowed title-bar views intercept pointer events in their area.
                    .ignoresSafeArea(.container, edges: expandedNowPlaying && windowIsFullScreen ? .top : [])
                    .background(Palette.paper.ignoresSafeArea(.container, edges: .top))
                }
                .navigationSplitViewStyle(.balanced)
                .toolbar(removing: .sidebarToggle)
            }
            .onChange(of: window.size.width, initial: true) { _, width in
                availableWidth = width
                if width < compactWidth { columnVisibility = .detailOnly }
            }
        }
        .frame(minWidth: 640, minHeight: 480)
        .background(Palette.paper)
        .background(WindowBackground(isDark: model.theme == "black" || (model.theme == "system" && systemColorScheme == .dark)))
        .foregroundStyle(Palette.ink)
        .tint(Palette.accent)
        .preferredColorScheme(model.theme == "system" ? nil : (model.theme == "black" ? .dark : .light))
        // A fresh closure here feeds back into App's @FocusedValue on every render.
        // Keep the command identity stable while its bindings remain live.
        .focusedSceneValue(\.findMusic, model.tracks.isEmpty ? nil : findAction)
        .onAppear {
            findAction.perform = findMusicAction
            windowIsFullScreen = NSApp.windows.contains { $0.styleMask.contains(.fullScreen) }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didEnterFullScreenNotification)) { _ in
            windowIsFullScreen = true
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didExitFullScreenNotification)) { notification in
            windowIsFullScreen = false
            if minimizeAfterFullScreen {
                minimizeAfterFullScreen = false
                (notification.object as? NSWindow)?.miniaturize(nil)
            }
        }
        .onChange(of: model.queueFeedback?.id) { _, _ in
            if let feedback = model.queueFeedback {
                AccessibilityNotification.Announcement(feedback.message).post()
            }
        }
        .task(id: model.queueFeedback?.id) {
            guard let id = model.queueFeedback?.id else { return }
            do { try await Task.sleep(for: .seconds(8)) } catch { return }
            model.dismissQueueFeedback(id)
        }
        .onChange(of: model.section) { _, _ in expandedNowPlaying = false }
        .onChange(of: model.selectedPlaylistID) { _, _ in expandedNowPlaying = false }
        .onChange(of: model.message) { _, message in
            if message == nil { showingMessage = false }
        }
        .sheet(isPresented: $showPlaylistName) {
            PlaylistNameSheet(model: model, playlist: editingPlaylist, tracks: creatingPlaylistFrom)
        }
        .sheet(item: $playlistSongs) { PlaylistSongsSheet(model: model, playlist: $0) }
        .confirmationDialog(
            "Delete playlist?",
            isPresented: Binding(get: { deletingPlaylist != nil }, set: { if !$0 { deletingPlaylist = nil } }),
            titleVisibility: .visible, presenting: deletingPlaylist
        ) { playlist in
            Button("Delete playlist", role: .destructive) {
                model.deletePlaylist(playlist.id)
                deletingPlaylist = nil
            }
            Button("Cancel", role: .cancel) { deletingPlaylist = nil }
        } message: { _ in
            Text("Only the playlist will be deleted. Your songs and playback queue stay unchanged.")
        }
        .alert(
            "Permanently delete song?",
            isPresented: Binding(get: { deletingSong != nil }, set: { if !$0 { deletingSong = nil } }),
            presenting: deletingSong
        ) { song in
            Button("Cancel", role: .cancel) { deletingSong = nil }
            Button("Delete File", role: .destructive) {
                withAnimation(reduceMotion ? nil : .default) {
                    model.deleteSongFile(song)
                }
                deletingSong = nil
            }.disabled(!model.canDeleteSong)
        } message: { song in
            Text("Delete “\(song.title)”?\n\nThis permanently deletes the actual audio file from your Mac and removes it from Still’s library and playlists. It will not go to the Trash and cannot be undone in Still.\n\n\(song.url.path)")
        }
        .sheet(isPresented: $model.showingMetadataEditor) {
            MetadataEditor(model: model, songs: model.editingTracks, progress: model.metadataProgress)
        }
        .sheet(isPresented: $showSmartPlaylist) { SmartPlaylistSheet(model: model, playlist: editingSmartPlaylist) }
        .sheet(item: $model.artworkSearchTrack) { track in ArtworkSearchSheet(model: model, track: track) }
        .sheet(item: $detailsTrack) { track in TrackDetailsSheet(track: track) }
    }

    private var libraryToolbar: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            HStack(spacing: 12) {
                Button {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                        columnVisibility = columnVisibility == .detailOnly ? .all : .detailOnly
                    }
                } label: {
                    Image(systemName: "sidebar.left")
                }
                .keyboardShortcut("s", modifiers: [.command, .control])
                .accessibilityLabel(columnVisibility == .detailOnly ? "Show sidebar" : "Hide sidebar")
                .help(columnVisibility == .detailOnly ? "Show sidebar" : "Hide sidebar")

                Button(action: model.chooseFiles) {
                    HStack(spacing: 6) {
                        if model.importing { ProgressView().controlSize(.small) } else { Image(systemName: "plus") }
                        if !compact { Text(model.importing ? "Adding music…" : "Add music") }
                    }
                }
                .disabled(model.importing)
                .help("Add music · ⌘O")

                Button {
                    model.rescanFoldersIfNeeded(force: true)
                } label: {
                    HStack(spacing: 6) {
                        if model.scanningFolders {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                        if !compact { Text(model.scanningFolders ? "Scanning…" : "Scan") }
                    }
                }
                .disabled(model.scanningFolders || model.importing)
                .help("Scan music folders for new songs")
            }
            .buttonStyle(LibraryToolbarButtonStyle())
            .opacity(expandedNowPlaying ? 0 : 1)
            .allowsHitTesting(!expandedNowPlaying)
            .accessibilityHidden(expandedNowPlaying)
        }
    }

    private var messageToolbar: some ToolbarContent {
        ToolbarItem(placement: .automatic) {
            if let message = model.message {
                Button {
                    showingMessage = true
                } label: {
                    Image(systemName: "info.circle")
                }
                .accessibilityLabel("Player message")
                .help("Read the latest player message")
                .popover(isPresented: $showingMessage) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(message).textSelection(.enabled)
                        Button("Dismiss message") {
                            showingMessage = false
                            model.message = nil
                        }
                    }
                    .padding(16)
                    .frame(width: 300, alignment: .leading)
                }
            }
        }
    }

    private var findMusicAction: () -> Void {
        return {
            expandedNowPlaying = false
            if model.section == .settings || model.section == .health { model.section = .songs }
            // Let the library field mount when leaving Settings or Now Playing.
            Task { @MainActor in
                await Task.yield()
                searchFocused = true
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 20)
            RecordArtwork().frame(width: 142, height: 142).padding(.bottom, 28)
            Text("Just you and the music.")
                .font(.system(size: 30, weight: .regular, design: .default)).tracking(-0.8)
            Text("Drop your files or a folder here to get started.")
                .font(.system(size: 13 * libraryTextScale)).foregroundStyle(Palette.muted).padding(.top, 10)
            Button(action: model.chooseFiles) {
                Text(model.importing ? "Adding your music…" : "Choose music")
                    .font(.system(size: 12, weight: .medium)).padding(.horizontal, 24).padding(.vertical, 11)
            }
            .buttonStyle(.plain).foregroundStyle(Palette.paper).background(Palette.ink, in: Capsule())
            .disabled(model.importing).padding(.top, 23)
            Text("FLAC / ALAC / WAV / AIFF / MP3 / AAC / Opus / Ogg / APE / WavPack")
                .font(.system(size: 9, weight: .medium, design: .monospaced))
                .tracking(1).foregroundStyle(Palette.muted).padding(.top, 20)
            Spacer(minLength: 20)
            Text("Your files. Their original quality.")
                .font(.system(size: 11)).foregroundStyle(Palette.muted).padding(.bottom, 23)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var library: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: model.section.isGrouped ? .center : .firstTextBaseline) {
                if let group = model.selectedGroup {
                    HStack(spacing: 4) {
                        Button {
                            model.closeGroup()
                        } label: {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 16 * libraryTextScale, weight: .semibold))
                                .frame(width: 36, height: 36)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).accessibilityLabel("Back to \(model.section.rawValue)")
                        Text(group.title).font(.system(size: 22 * libraryTextScale, weight: .semibold)).lineLimit(1)
                    }
                } else {
                    Text(model.selectedPlaylist?.name ?? model.section.rawValue).font(
                        .system(size: 22 * libraryTextScale, weight: .semibold)
                    ).lineLimit(1)
                }
                Spacer()
                Text(
                    model.section.isGrouped && model.selectedGroup == nil
                        ? "\(model.visibleGroups.count) \(model.visibleGroups.count == 1 ? "group" : "groups")"
                        : "\(model.visibleTracks.count) \(model.visibleTracks.count == 1 ? "song" : "songs")"
                )
                .font(.system(size: 11 * libraryTextScale)).foregroundStyle(Palette.muted)
                if let playlist = model.selectedPlaylist {
                    if playlist.smartRules == nil { Button("Add songs") { playlistSongs = playlist } }
                    else { Button("Edit rules") { editingSmartPlaylist = playlist; showSmartPlaylist = true } }
                    Button("Play") { if let first = model.visibleTracks.first { model.play(first) } }.disabled(
                        model.visibleTracks.isEmpty)
                    Menu {
                        playlistActions(playlist)
                    } label: {
                        Image(systemName: "ellipsis")
                    }.menuIndicator(.hidden).fixedSize()
                } else {
                    if model.section == .favorites || model.section.isDiscovery {
                        Button("Play") { if let first = model.visibleTracks.first { model.play(first) } }
                            .disabled(model.visibleTracks.isEmpty)
                    }
                    if !model.section.isDiscovery { sortMenu }
                }
            }.padding(.bottom, 10)
            if let explanation = model.selectedPlaylist?.smartRules?.explanation {
                Text(explanation)
                    .font(.system(size: 12 * libraryTextScale)).foregroundStyle(Palette.muted).padding(.bottom, 10)
            }
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(Palette.muted)
                TextField(searchScope, text: $model.search).textFieldStyle(.plain)
                    .focused($searchFocused)
                    .onExitCommand {
                        if model.search.isEmpty { searchFocused = false } else { model.search = "" }
                    }
                    .accessibilityLabel(searchScope)
                    .background {
                        SearchDownKey(isFocused: searchFocused, action: focusFirstSearchResult)
                    }
                if !model.search.isEmpty {
                    Text(searchScope).font(.system(size: 11 * libraryTextScale)).foregroundStyle(Palette.muted)
                        .lineLimit(1).accessibilityHidden(true)
                    Button {
                        model.search = ""
                        searchFocused = true
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                    }
                    .buttonStyle(.plain).foregroundStyle(Palette.muted).accessibilityLabel("Clear search")
                }
            }
            .font(.system(size: 12 * libraryTextScale)).padding(10)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: 8))
            .overlay {
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(searchFocused ? Palette.muted : Palette.line)
                    .allowsHitTesting(false)
            }
            .padding(.bottom, 8)
            searchResults
        }.padding(.horizontal, compact ? 14 : 22).padding(.vertical, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var browsingGroupList: Bool { model.section.isGrouped && model.selectedGroupID == nil }

    private var searchScope: String {
        if model.selectedPlaylist != nil { return "Search this playlist" }
        switch model.section {
        case .songs: return "Search your library"
        case .albums where !browsingGroupList: return "Search this album"
        case .artists where !browsingGroupList: return "Search this artist’s songs"
        case .genres where !browsingGroupList: return "Search this genre"
        case .composers where !browsingGroupList: return "Search this composer’s songs"
        case .folders where !browsingGroupList: return "Search this folder"
        default: return "Search \(model.section.rawValue)"
        }
    }

    private func focusFirstSearchResult() -> Bool {
        let first = browsingGroupList ? model.visibleGroups.first?.id : model.visibleTracks.first?.id
        guard let first else { return false }
        model.selectedSongIDs.removeAll()
        keyboardResultID = first
        resultsFocused = true
        return true
    }

    private func moveSearchResult(_ offset: Int) {
        let ids = browsingGroupList ? model.visibleGroups.map(\.id) : model.visibleTracks.map(\.id)
        if let keyboardResultID, let index = ids.firstIndex(of: keyboardResultID) {
            self.keyboardResultID = ids[min(max(0, index + offset), ids.count - 1)]
        } else {
            keyboardResultID = ids.first
        }
    }

    private func openKeyboardSearchResult() {
        guard let keyboardResultID else { return }
        if browsingGroupList {
            guard model.visibleGroups.contains(where: { $0.id == keyboardResultID }) else { return }
            model.openGroup(keyboardResultID)
            searchFocused = true
        } else if let track = model.visibleTracks.first(where: { $0.id == keyboardResultID }) {
            model.play(track)
        }
    }

    private var searchResults: some View {
        ScrollViewReader { scroll in
            libraryResults
                .onChange(of: keyboardResultID) { _, id in
                    if browsingGroupList, let id { scroll.scrollTo(id) }
                }
                .onChange(of: resultsFocused) { _, focused in
                    if !focused { keyboardResultID = nil }
                }
                .onChange(of: searchFocused) { _, focused in
                    if focused { keyboardResultID = nil }
                }
                .onChange(of: model.section) { _, _ in keyboardResultID = nil }
                .onChange(of: model.selectedGroupID) { _, _ in keyboardResultID = nil }
                .onChange(of: model.selectedPlaylistID) { _, _ in keyboardResultID = nil }
                .focusable(interactions: .edit)
                .focused($resultsFocused)
                // Keyboard navigation already highlights the active result row.
                .focusEffectDisabled()
                .onKeyPress(keys: [.upArrow, .downArrow, .return, .escape]) { press in
                    guard resultsFocused, press.modifiers.intersection([.command, .control, .option, .shift]).isEmpty else {
                        return .ignored
                    }
                    switch press.key {
                    case .upArrow: moveSearchResult(-1)
                    case .downArrow: moveSearchResult(1)
                    case .escape: searchFocused = true
                    case .return: if press.phase == .down { openKeyboardSearchResult() }
                    default: return .ignored
                    }
                    return .handled
                }
        }
    }

    @ViewBuilder private var libraryResults: some View {
        if model.section == .albums {
            ZStack {
                // The mounted scroll view retains its exact offset while album tracks are shown.
                groupList
                    .opacity(browsingGroupList ? 1 : 0)
                    .allowsHitTesting(browsingGroupList)
                    .disabled(!browsingGroupList)
                    .accessibilityHidden(!browsingGroupList)
                if !browsingGroupList { songResults }
            }
        } else if browsingGroupList {
            groupList
        } else {
            songResults
        }
    }

    private var groupList: some View {
        ScrollView {
            LazyVStack(spacing: 4) {
                ForEach(model.visibleGroups) { group in
                    Button {
                        model.openGroup(group.id)
                    } label: {
                        HStack(spacing: 14) {
                            if model.section == .albums {
                                ArtworkThumbnail(
                                    urls: group.tracks.map(\.url), size: 48, revision: model.artworkRevision)
                            } else if model.section == .artists {
                                ArtworkThumbnail(
                                    urls: group.tracks.map(\.url), size: 48, revision: model.artworkRevision,
                                    fallbackIcon: "person.fill"
                                )
                                .clipShape(Circle())
                            } else {
                                Image(systemName: model.section.icon).font(.system(size: 22))
                                    .foregroundStyle(Palette.accent).frame(width: 42, height: 42)
                                    .background(Palette.sidebar, in: RoundedRectangle(cornerRadius: 7))
                            }
                            VStack(alignment: .leading, spacing: 5) {
                                Text(group.title).font(.system(size: 14 * libraryTextScale, weight: .medium)).lineLimit(1)
                                Text(
                                    group.subtitle.isEmpty
                                        ? "\(group.tracks.count) songs"
                                        : "\(group.subtitle) · \(group.tracks.count) songs"
                                )
                                .font(.system(size: 11 * libraryTextScale)).foregroundStyle(Palette.muted).lineLimit(1)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.system(size: 11)).foregroundStyle(
                                Palette.muted)
                        }.padding(10).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel("Open \(group.title), \(group.tracks.count) songs")
                        .background(keyboardResultID == group.id ? Palette.selected : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 6))
                        .accessibilityAddTraits(keyboardResultID == group.id ? .isSelected : [])
                        .id(group.id)
                        .contextMenu {
                            if model.section == .albums, let track = group.tracks.first {
                                Button("Edit Album Info…") { model.editSongInfo(group.tracks) }.disabled(
                                    model.editingMetadata)
                                Button("Find Album Cover…") { model.artworkSearchTrack = track }.disabled(
                                    model.savingCover)
                                Button("Choose Album Cover…") { model.chooseAlbumCover(track) }.disabled(
                                    model.savingCover)
                            }
                        }
                }
                if model.visibleGroups.isEmpty { noResults }
            }
        }
    }

    @ViewBuilder private var songResults: some View {
        if model.visibleTracks.isEmpty {
            Group {
                if let playlist = model.selectedPlaylist, model.search.isEmpty {
                    VStack(spacing: 12) {
                        Text("This playlist is empty.").font(.system(size: 13 * libraryTextScale, weight: .semibold))
                        Button("Add songs") { playlistSongs = playlist }
                    }.padding(.vertical, 30)
                } else {
                    noResults
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        } else {
            SongTable(
                tracks: model.visibleTracks,
                selection: model.songSelection,
                keyboardResultID: keyboardResultID,
                rowHeight: ((compact ? 60 : 50) * max(1, libraryTextScale)).rounded(.up),
                songDeletionCount: model.songDeletionCount,
                play: model.play,
                actions: songActions
            ) { track in
                trackRow(track)
                    .background(keyboardResultID == track.id ? Palette.selected : Color.clear,
                                in: RoundedRectangle(cornerRadius: 6))
                    .accessibilityAddTraits(keyboardResultID == track.id ? .isSelected : [])
            }
        }
    }

    private var noResults: some View {
        VStack(spacing: 10) {
            Image(
                systemName: model.section == .favorites
                    ? "heart" : (model.section == .onRepeat && model.search.isEmpty ? "repeat" : "magnifyingglass")
            ).font(.system(size: 24))
            Text(
                model.section == .onRepeat && model.search.isEmpty
                    ? "Your repeats start here."
                    : model.section == .favorites && model.search.isEmpty
                        ? "Your favorites belong here." : "No matching music."
            )
            .font(.system(size: 13 * libraryTextScale))
            if model.section == .onRepeat && model.search.isEmpty {
                Text("Keep listening. Your most-played songs will appear here automatically.")
                    .font(.system(size: 11 * libraryTextScale))
            }
            if model.section == .favorites && model.search.isEmpty {
                Text("Tap the heart beside a song to save it.").font(.system(size: 11 * libraryTextScale))
            }
            if !model.search.isEmpty {
                Text("Try a different title, artist, or album.")
                    .font(.system(size: 12 * libraryTextScale))
                Button("Clear search") {
                    model.search = ""
                    searchFocused = true
                }
                .buttonStyle(.bordered)
            }
        }.foregroundStyle(Palette.muted).frame(maxWidth: .infinity).padding(.vertical, 45)
    }

    private var sortMenu: some View {
        Menu {
            Menu("Sort By") {
                ForEach(model.sortOptions) { field in
                    Button {
                        model.setSortField(field)
                    } label: {
                        if model.librarySort.field == field {
                            Label(field.rawValue, systemImage: "checkmark")
                        } else {
                            Text(field.rawValue)
                        }
                    }
                }
            }
            Menu("Order") {
                Button {
                    model.setSortAscending(true)
                } label: {
                    if model.librarySort.ascending {
                        Label("Ascending", systemImage: "checkmark")
                    } else {
                        Text("Ascending")
                    }
                }
                Button {
                    model.setSortAscending(false)
                } label: {
                    if !model.librarySort.ascending {
                        Label("Descending", systemImage: "checkmark")
                    } else {
                        Text("Descending")
                    }
                }
            }
        } label: {
            Image(systemName: "arrow.up.arrow.down")
                .font(.system(size: 14, weight: .medium))
                .frame(width: 36, height: 36).contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .accessibilityLabel("Sort \(model.selectedGroupID == nil ? model.section.rawValue.lowercased() : "songs")")
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    sidebarHeading("Library")
                    ForEach(LibrarySection.allCases.filter {
                        $0 != .favorites && !$0.isDiscovery && $0 != .settings && $0 != .playlist && $0 != .health
                    }) { navigationRow($0) }
                    sidebarHeading("For You")
                    navigationRow(.favorites)
                    ForEach(LibrarySection.allCases.filter(\.isDiscovery)) { navigationRow($0) }
                    HStack {
                        Text("Playlists").font(.system(size: 10 * libraryTextScale, weight: .semibold)).foregroundStyle(.secondary)
                        Spacer()
                        Menu {
                            Button("New playlist…") {
                                editingPlaylist = nil
                                creatingPlaylistFrom = []
                                showPlaylistName = true
                            }
                            Button("New smart playlist…") { editingSmartPlaylist = nil; showSmartPlaylist = true }
                        } label: { Image(systemName: "plus").frame(width: 24, height: 24) }
                            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                            .modifier(SidebarFocusIndicator())
                            .accessibilityLabel("Create playlist").help("Create a playlist or smart playlist")
                    }.padding(.horizontal, 10).padding(.top, 18).padding(.bottom, 6)
                    if model.playlists.isEmpty {
                        Text("Your playlists appear here.").font(.system(size: 10 * libraryTextScale)).foregroundStyle(.secondary)
                            .padding(.horizontal, 10).padding(.vertical, 4)
                    }
                    ForEach(model.playlists) { playlist in
                        Button { model.openPlaylist(playlist.id) } label: {
                            SidebarLabel(title: playlist.name,
                                         icon: playlist.smartRules == nil ? "music.note.list" : "line.3.horizontal.decrease.circle",
                                         selected: model.selectedPlaylistID == playlist.id, textScale: libraryTextScale)
                        }.buttonStyle(.plain)
                            .modifier(SidebarFocusIndicator())
                            .accessibilityAddTraits(model.selectedPlaylistID == playlist.id ? .isSelected : [])
                            .contextMenu { playlistActions(playlist) }
                    }
                }
            }
            if model.refreshing {
                HStack(spacing: 7) {
                    ProgressView().controlSize(.mini)
                    Text("Reading song details…").font(.system(size: 10 * libraryTextScale))
                }.foregroundStyle(.secondary).padding(10)
            }
            Divider().padding(.vertical, 6)
            navigationRow(.health)
            navigationRow(.settings)
        }.padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .focusEffectDisabled()
    }

    private func sidebarHeading(_ title: String) -> some View {
        Text(title).font(.system(size: 10 * libraryTextScale, weight: .semibold)).foregroundStyle(.secondary)
            .padding(.horizontal, 10).padding(.top, title == "Library" ? 8 : 18).padding(.bottom, 6)
            .accessibilityAddTraits(.isHeader)
    }

    private var settings: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 10) {
                    settingsSectionTitle("Appearance")
                    libraryTextSizeSetting
                    themeSetting
                }
                VStack(alignment: .leading, spacing: 10) {
                    settingsSectionTitle("Playback")
                    settingsToggle("Match output sample rate", description: "Match your audio device to the song when supported. This affects the shared device and may briefly interrupt playback. Turning it off restores the previous device rate.", value: $model.matchOutputRate)
                    settingsToggle("Mono audio", description: "Play the same mix on the left and right.", value: $model.monoAudio)
                    EqualizerView(model: model, textScale: libraryTextScale)
                }
                VStack(alignment: .leading, spacing: 10) {
                    settingsSectionTitle("Lyrics")
                    lyricScrollingSetting
                    settingsToggle(
                        "Find lyrics online",
                        description:
                            "When local lyrics are missing or unsynced, search LRCLIB by title and artist. Synced results can replace plain lyrics in the player. Off by default.",
                        value: $model.findLyricsOnline)

                }
                VStack(alignment: .leading, spacing: 10) {
                    settingsSectionTitle("Artwork")
                    settingsToggle(
                        "Write covers into files",
                        description:
                            "Also write a chosen album cover into that album’s FLAC, MP3 and M4A files. Turning this off does not undo earlier writes.",
                        value: $model.writeCoversIntoFiles)
                }
                Text(
                    "LRCLIB receives the search metadata and normal connection information, including your IP address. Audio files and local paths are never uploaded. Automatic requests are off unless enabled. Find online performs a one-song search. Uploads and search results stay in the app until you choose Write lyrics to file."
                )
                .font(.system(size: 12 * libraryTextScale)).foregroundStyle(Palette.muted).padding(.horizontal, 5)
            }
            .font(.system(size: 13 * libraryTextScale))
            .padding(24).frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }

    private var lyricScrollingSetting: some View {
        settingsToggle(
            "Smooth lyric scrolling",
            description: "Glide between synced lyric lines. The default follows the macOS Reduce Motion setting.",
            value: Binding(
                get: { animateLyricFollowing },
                set: { storedAnimateLyricFollowing = $0 }))
    }

    private var themeSetting: some View {
        let label = VStack(alignment: .leading, spacing: 5) {
            Text("Theme").font(.system(size: 16 * libraryTextScale, weight: .semibold))
            Text("Choose your appearance").foregroundStyle(Palette.muted)
        }
        let picker = Picker("Appearance", selection: $model.theme) {
            Text("System").tag("system")
            Text("Light").tag("light")
            Text("Dark").tag("black")
        }
        .pickerStyle(.segmented).labelsHidden().frame(width: 225)
        .modifier(SettingsControlScale(scale: libraryTextScale))

        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 24) {
                label.fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 0)
                picker
            }
            VStack(alignment: .leading, spacing: 12) {
                label
                picker
            }
        }
        .padding(20).frame(maxWidth: .infinity, minHeight: 86, alignment: .leading)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 16))
    }

    private var libraryTextSizeSetting: some View {
        let size = Binding(
            get: { Double(libraryTextSize) },
            set: { storedLibraryTextSize = Int($0.rounded()) }
        )
        let range = Double(Self.libraryTextSizes.lowerBound)...Double(Self.libraryTextSizes.upperBound)
        let percentage = Double(libraryTextSize) / 100

        return HStack(spacing: 16) {
            Text("Text size").font(.system(size: 16 * libraryTextScale, weight: .semibold))
                .accessibilityHidden(true)
            Spacer(minLength: 0)
            Slider(value: size, in: range, step: 5) { Text("Text size") }
                .labelsHidden()
                .frame(maxWidth: 225)
                .accessibilityValue(percentage.formatted(.percent))
            Text(percentage, format: .percent)
                .monospacedDigit()
                .foregroundStyle(Palette.muted)
                .frame(width: 48 * libraryTextScale, alignment: .trailing)
                .accessibilityHidden(true)
        }
        .padding(20)
        .frame(maxWidth: .infinity, minHeight: 64)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 16))
    }

    private func settingsSectionTitle(_ title: String) -> some View {
        Text(title).font(.system(size: 13 * libraryTextScale, weight: .medium))
            .foregroundStyle(Palette.muted).padding(.horizontal, 5)
    }

    private func settingsToggle(_ title: String, description: String, value: Binding<Bool>) -> some View {
        HStack(spacing: 24) {
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.system(size: 16 * libraryTextScale, weight: .semibold))
                Text(description).foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }.frame(maxWidth: .infinity, alignment: .leading)
            Toggle(isOn: value) { EmptyView() }
                .toggleStyle(SettingsSwitchStyle())
                .accessibilityLabel(title).accessibilityHint(description)
        }.padding(20).frame(maxWidth: .infinity, minHeight: 86)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: 16))
    }

    private func navigationRow(_ section: LibrarySection) -> some View {
        Button {
            if section == .playlist {
                editingPlaylist = nil
                creatingPlaylistFrom = []
                showPlaylistName = true
            } else {
                model.section = section
            }
        } label: {
            SidebarLabel(title: section.rawValue, icon: section.icon,
                         selected: model.section == section && section != .playlist, textScale: libraryTextScale)
        }.buttonStyle(.plain).accessibilityLabel(section.rawValue)
            .modifier(SidebarFocusIndicator())
            .accessibilityAddTraits(model.section == section && section != .playlist ? .isSelected : [])
    }

    @ViewBuilder
    private func playlistActions(_ playlist: MusicPlaylist) -> some View {
        if playlist.smartRules == nil { Button("Add songs…") { playlistSongs = playlist } }
        else { Button("Edit rules…") { editingSmartPlaylist = playlist; showSmartPlaylist = true } }
        Button("Rename…") {
            editingPlaylist = playlist
            creatingPlaylistFrom = []
            showPlaylistName = true
        }
        Button("Delete playlist…", role: .destructive) { deletingPlaylist = playlist }
    }

    private func trackRow(_ track: Track) -> some View {
        SongRow(
            track: track, selected: track.id == model.currentID,
            favorite: model.favoriteIDs.contains(track.id), artworkRevision: model.artworkRevision,
            textScale: libraryTextScale, compact: compact,
            play: { model.play(track) }, toggleFavorite: { model.toggleFavorite(track) },
            actions: {
                songActions(model.selectedSongIDs.contains(track.id) ? model.selectedSongs : [track])
            }).equatable()
    }

    private func songActions(_ songs: [Track]) -> [SongAction] {
        guard let track = songs.first else { return [] }
        let multiple = songs.count > 1
        var actions: [SongAction] = [
            .command(multiple ? "Edit Song Info for \(songs.count) Songs…" : "Edit Song Info…",
                     enabled: !model.editingMetadata) { model.editSongInfo(songs) }
        ]
        if !multiple {
            actions += [
                .command("Find Album Cover…", enabled: !model.savingCover) { model.artworkSearchTrack = track },
                .command("Choose Album Cover…", enabled: !model.savingCover) { model.chooseAlbumCover(track) }
            ]
        }
        actions += [
            .separator,
            .command(multiple ? "Play \(songs.count) Songs Next" : "Play Next") { model.enqueue(songs, next: true) },
            .command(multiple ? "Add \(songs.count) Songs to Queue" : "Add to Queue") { model.enqueue(songs, next: false) }
        ]
        var playlists: [SongAction] = [
            .command("Create a playlist…") {
                editingPlaylist = nil
                creatingPlaylistFrom = songs
                showPlaylistName = true
            }
        ]
        if !model.playlists.isEmpty { playlists.append(.separator) }
        for playlist in model.playlists where playlist.smartRules == nil {
            playlists.append(.command(playlist.name,
                enabled: !songs.allSatisfy { playlist.trackIDs.contains($0.id) }) {
                model.addToPlaylist(songs, id: playlist.id)
            })
        }
        actions.append(.submenu(multiple ? "Add \(songs.count) Songs to Playlist" : "Add to Playlist", playlists))
        if let playlist = model.selectedPlaylist, playlist.smartRules == nil {
            actions.append(.command(multiple ? "Remove \(songs.count) Songs from Playlist" : "Remove from Playlist") {
                model.removeFromPlaylist(songs, id: playlist.id)
            })
            if !multiple {
                actions += [
                    .command("Move up", enabled: playlist.trackIDs.first != track.id) { model.movePlaylistSong(track, by: -1) },
                    .command("Move down", enabled: playlist.trackIDs.last != track.id) { model.movePlaylistSong(track, by: 1) }
                ]
            }
        }
        if !multiple {
            actions += [
                .separator,
                .command("Details") { detailsTrack = track },
                .command("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([track.url]) },
                .separator,
                .command("Delete Song…", enabled: model.canDeleteSong, destructive: true) { deletingSong = track }
            ]
        }
        return actions
    }

    private func playbackIcon(_ name: String, expanded: Bool) -> some View {
        Image(systemName: name)
            .font(.system(size: expanded ? 21 : 18))
            .frame(width: 40, height: expanded ? 48 : 40)
            .contentShape(Rectangle())
    }

    private var collapsedPlaybackBar: some View {
        PlaybackBarLayout {
            playbackTrackInfo(artworkSize: 48, minimized: true)

            VStack(spacing: 4) {
                HStack(spacing: 6) {
                    shuffleButton(expanded: false)
                    previousTrackButton(expanded: false)
                    playPauseButton(expanded: false)
                    nextTrackButton(expanded: false)
                    repeatSongButton(expanded: false)
                }
                PlaybackProgress(model: model, clock: model.clock, enlarged: true)
            }

            HStack(spacing: 8) {
                QueueButton(model: model, expanded: false, count: model.queue.upcomingCount)
                sleepTimerButton
                PlayerVolumeView(volume: model.volumeControl, enlarged: true).frame(width: 100)
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 14).padding(.vertical, 12)
            .background {
                RoundedRectangle(cornerRadius: 12)
                    .fill(Palette.playbackBar)
                    .onTapGesture { if model.current != nil { openNowPlaying() } }
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
    }

    private func openNowPlaying() {
        searchFocused = false
        resultsFocused = false
        expandedNowPlaying = true
    }

    private func playbackTrackInfo(artworkSize: CGFloat, minimized: Bool = false) -> some View {
        let titleFont = Font.system(size: minimized ? 17 : 15, weight: .semibold)
        let artistFont = Font.system(size: minimized ? 13 : 11)
        return HStack(spacing: 10) {
            if minimized, let track = model.current {
                Button(action: openNowPlaying) {
                    playbackArtwork(size: artworkSize).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open Now Playing")
                .accessibilityValue("\(track.title), \(track.artist), \(track.quality)")
                .help("Open Now Playing")
            } else {
                playbackArtwork(size: artworkSize)
            }
            VStack(alignment: .leading, spacing: 2) {
                if let track = model.current {
                    NowPlayingMetadataButton(title: track.title, hint: "Go to album", action: browseCurrentAlbum)
                        .font(titleFont)
                    nowPlayingArtists(for: track, showAlbum: true)
                        .font(artistFont).foregroundStyle(Palette.muted)
                    Text(track.quality).font(.system(size: minimized ? 11 : 10)).lineLimit(1)
                        .foregroundStyle(Palette.muted)
                        .help("Source file quality. Playback uses the system audio output.")
                } else {
                    Text("Nothing playing").font(titleFont).lineLimit(1)
                    Text("Choose a song from your library").font(artistFont)
                        .foregroundStyle(Palette.muted).lineLimit(1)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)

            if minimized, let track = model.current {
                nowPlayingFavoriteButton(track, minimized: true)
            }
        }
    }

    private func playbackArtwork(size: CGFloat) -> some View {
        Group {
            if let artwork = model.artwork {
                Image(nsImage: artwork).resizable().aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    Palette.playbackArtworkPlaceholder
                    Image(systemName: "music.note").font(.system(size: size * 0.42))
                        .foregroundStyle(Palette.muted)
                }
            }
        }
        .frame(width: size, height: size).clipped().clipShape(RoundedRectangle(cornerRadius: 6))
        .accessibilityHidden(true)
    }

    private var playbackProgress: some View { PlaybackProgress(model: model, clock: model.clock) }

    private var sleepTimerButton: some View {
        SleepTimerButton(timer: model.sleepTimer, start: model.startSleepTimer)
    }

    private func shuffleButton(expanded: Bool) -> some View {
        let isActive = model.queue.isShuffled
        let mode = model.queue.isShuffled ? "On" : "Off"
        let nextMode = model.queue.isShuffled ? "off" : "on"
        return Button(action: model.toggleShuffle) {
            Image(systemName: "shuffle")
                .font(.system(size: expanded ? 22 : 17, weight: .medium))
                .frame(width: 40, height: expanded ? 48 : 40)
                .foregroundStyle(isActive ? Palette.playBlue : Palette.muted)
                .background(
                    isActive ? Palette.playBlue.opacity(0.12) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 8)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Shuffle")
        .accessibilityValue(mode)
        .accessibilityHint("Turn shuffle \(nextMode)")
        .help("Shuffle: \(mode). Click to turn shuffle \(nextMode).")
        .disabled(model.current == nil)
    }

    private func previousTrackButton(expanded: Bool) -> some View {
        Button(action: model.previous) { playbackIcon("backward.end.fill", expanded: expanded) }
            .buttonStyle(.plain).disabled(model.current == nil)
            .help("Previous · ⌘←").accessibilityLabel("Previous track")
    }

    private func nextTrackButton(expanded: Bool) -> some View {
        Button(action: model.next) { playbackIcon("forward.end.fill", expanded: expanded) }
            .buttonStyle(.plain).disabled(!model.hasNext)
            .help("Next · ⌘→").accessibilityLabel("Next track")
    }

    private func repeatSongButton(expanded: Bool) -> some View {
        let active = model.repeatsCurrentSong
        return Button(action: model.toggleRepeatSong) {
            Image(systemName: active ? "repeat.1" : "repeat")
                .font(.system(size: expanded ? 21 : 17, weight: .medium))
                .frame(width: 40, height: expanded ? 48 : 40)
                .foregroundStyle(active ? Palette.playBlue : Palette.muted)
                .background(active ? Palette.playBlue.opacity(0.12) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 8))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(model.current == nil)
        .accessibilityLabel("Repeat Song")
        .accessibilityValue(active ? "On" : "Off")
        .help(active ? "Turn Repeat Song off" : "Repeat this song")
    }

    private func playPauseButton(expanded: Bool) -> some View {
        let diameter: CGFloat = expanded ? 64 : 40
        return Button(action: model.togglePlayback) {
            Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                .font(.system(size: expanded ? 25 : 16, weight: .semibold))
                .offset(x: model.isPlaying ? 0 : 1)
                .frame(width: diameter, height: diameter)
                .foregroundStyle(.white)
                .background(Palette.playBlue.opacity(model.current == nil ? 0.3 : 1), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain).disabled(model.current == nil)
        .help("Play / pause · Space").accessibilityLabel(model.isPlaying ? "Pause" : "Play")
    }

    private var playbackControls: some View {
        VStack(spacing: 8) {
            HStack(spacing: 0) {
                shuffleButton(expanded: true)
                Spacer(minLength: 4)
                previousTrackButton(expanded: true)
                Spacer(minLength: 4)
                playPauseButton(expanded: true)
                Spacer(minLength: 4)
                nextTrackButton(expanded: true)
                Spacer(minLength: 4)
                repeatSongButton(expanded: true)
            }
            HStack(spacing: 12) {
                QueueButton(model: model, expanded: true, count: model.queue.upcomingCount)
                sleepTimerButton
                Spacer(minLength: 8)
                PlayerVolumeView(volume: model.volumeControl, enlarged: true).frame(width: 110)
            }
        }
    }

    private func browseCurrentAlbum() {
        expandedNowPlaying = false
        model.browseCurrentAlbum()
    }

    private func nowPlayingArtists(for track: Track, showAlbum: Bool = false) -> some View {
        let credits = track.artistCredits
        let row = HStack(spacing: 0) {
            ForEach(credits) { artist in
                if artist.id != credits.first?.id {
                    Text(" · ").accessibilityHidden(true)
                }
                NowPlayingMetadataButton(title: artist.name, hint: "Go to artist") {
                    expandedNowPlaying = false
                    model.browseArtist(artist)
                }
                .layoutPriority(1)
            }
            if showAlbum && !track.album.isEmpty {
                Text(" · \(track.album)").lineLimit(1)
            }
        }
        return Group {
            if credits.count > 1 {
                ScrollView(.horizontal) {
                    row.fixedSize(horizontal: true, vertical: false)
                }
                .fixedSize(horizontal: false, vertical: true)
                .id(track.id)
            } else {
                row
            }
        }
    }

    private var nowPlaying: some View {
        VStack(spacing: 15) {
            HStack {
                Button {
                    expandedNowPlaying = false
                } label: {
                    HStack(spacing: 11) {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 12, weight: .semibold))
                            .accessibilityHidden(true)
                        Text("Back to library").font(.system(size: 16, weight: .semibold))
                    }
                    .padding(.horizontal, 4)
                    .frame(minHeight: 40)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.escape, modifiers: [])
                Spacer(minLength: 16)
                LyricsActionsButton(model: model)
            }

            if compact { compactExpandedPlayer } else { expandedPlayer }
        }
        .padding(.horizontal, 23)
        // Leave room for the full-screen controls when there is no sidebar.
        .padding(.top, windowIsFullScreen ? (columnVisibility == .detailOnly ? 30 : 15) : 0)
        .padding(.bottom, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Palette.paper)
    }

    private var compactExpandedPlayer: some View {
        VStack(alignment: .leading, spacing: 8) {
            LyricsView(model: model, clock: model.clock, animateFollowing: animateLyricFollowing)
            VStack(spacing: 8) {
                playbackTrackInfo(artworkSize: 56)
                playbackProgress
                playbackControls
            }
            .padding(.horizontal, 20).padding(.vertical, 17)
            .background(Palette.playbackBar, in: RoundedRectangle(cornerRadius: 10))
        }
    }

    private var expandedPlayer: some View {
        GeometryReader { geometry in
            let columnWidth = min(520, max(300, geometry.size.width * 0.45))
            let columnSpacing = min(80, geometry.size.width * 0.06)
            HStack(alignment: .top, spacing: columnSpacing) {
                VStack(alignment: .leading, spacing: 18) {
                    GeometryReader { space in
                        let side = max(0, min(space.size.width, space.size.height))
                        Group {
                            if let artwork = model.artwork {
                                Image(nsImage: artwork).resizable().aspectRatio(contentMode: .fill)
                            } else {
                                Image(systemName: "music.note")
                                    .font(.system(size: min(72, side * 0.23))).foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                                    .background(Palette.surface)
                            }
                        }
                        .frame(width: side, height: side)
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                        .accessibilityLabel("Now playing artwork")
                    }
                    .frame(maxHeight: columnWidth)

                    VStack(alignment: .leading, spacing: 14) {
                        if let track = model.current {
                            expandedTrackDetails(track)
                        }
                        playbackProgress
                        playbackControls
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                .frame(width: columnWidth)

                LyricsView(model: model, clock: model.clock, animateFollowing: animateLyricFollowing)
            }
        }
    }

    private func expandedTrackDetails(_ track: Track) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                NowPlayingMetadataButton(
                    title: track.title, hint: "Go to album", lineLimit: 2, action: browseCurrentAlbum)
                .font(.system(size: 26, weight: .bold))
                Spacer(minLength: 8)
                nowPlayingFavoriteButton(track)
            }
            nowPlayingArtists(for: track)
                .font(.system(size: 18)).foregroundStyle(.secondary)
            Text(track.bitRate == nil ? track.quality : "\(track.quality) · \(track.bitRateLabel)")
                .font(.system(size: 13, design: .monospaced)).foregroundStyle(.secondary).lineLimit(1)
        }
    }

    private func nowPlayingFavoriteButton(_ track: Track, minimized: Bool = false) -> some View {
        let favorite = model.favoriteIDs.contains(track.id)
        return Button {
            model.toggleFavorite(track)
        } label: {
            Image(systemName: favorite ? "heart.fill" : "heart")
                .font(.system(size: minimized ? 18 : 22))
                .frame(width: minimized ? 32 : 28, height: minimized ? 36 : 32)
                .foregroundStyle(favorite ? Color.red : Palette.ink)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(favorite ? "Remove from favorites" : "Add to favorites")
    }
}

private struct NowPlayingMetadataButton: View {
    let title: String
    let hint: String
    var lineLimit = 1
    let action: () -> Void
    @ViewState private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title).underline(hovering)
                .lineLimit(lineLimit)
                .fixedSize(horizontal: false, vertical: true)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(hint)
        .accessibilityHint(hint)
    }
}

private struct LibraryToolbarButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        ToolbarButton(configuration: configuration)
    }

    private struct ToolbarButton: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var isEnabled
        @ViewState private var hovering = false

        var body: some View {
            configuration.label
                .font(.callout.weight(.medium))
                .padding(.horizontal, 10)
                .frame(minWidth: 34, minHeight: 30)
                .foregroundStyle(isEnabled ? Palette.ink : Palette.muted)
                .background {
                    if isEnabled && (hovering || configuration.isPressed) {
                        RoundedRectangle(cornerRadius: 7)
                            .fill(configuration.isPressed ? Palette.selected : Palette.sidebar)
                    }
                }
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
        }
    }
}

// Give List a lightweight row value; build controls only when SwiftUI renders the row.
private struct SongRow: View, Equatable {
    let track: Track
    let selected: Bool
    let favorite: Bool
    let artworkRevision: Int
    let textScale: CGFloat
    let compact: Bool
    let play: () -> Void
    let toggleFavorite: () -> Void
    let actions: () -> [SongAction]

    // Callbacks use stable model/binding references; only presentation inputs invalidate a row.
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.track == rhs.track && lhs.selected == rhs.selected && lhs.favorite == rhs.favorite
            && lhs.artworkRevision == rhs.artworkRevision && lhs.textScale == rhs.textScale
            && lhs.compact == rhs.compact
    }

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 11) {
                ArtworkThumbnail(urls: [track.url], size: 28, revision: artworkRevision)
                    .overlay(alignment: .bottomTrailing) {
                        if selected {
                            Image(systemName: "waveform").font(.system(size: 8, weight: .bold))
                                .padding(3).foregroundStyle(Palette.paper).background(Palette.ink, in: Circle())
                        }
                    }
                VStack(alignment: .leading, spacing: 4) {
                    Text(track.title).font(.system(size: 14 * textScale, weight: selected ? .semibold : .medium)).lineLimit(1)
                    Text(track.album.isEmpty ? track.artist : "\(track.artist) · \(track.album)")
                        .font(.system(size: 12 * textScale)).foregroundStyle(.secondary).lineLimit(1)
                    if compact {
                        Text(timeLabel(track.duration)).font(.system(size: 10 * textScale)).foregroundStyle(Palette.muted)
                    }
                }
                Spacer(minLength: 6)
                if !compact {
                    Text(track.codec).font(.system(size: 11 * textScale, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary).frame(width: 57 * textScale, alignment: .leading)
                    Text(track.bitRateLabel).font(.system(size: 12 * textScale, design: .monospaced))
                        .foregroundStyle(.secondary).frame(width: 88 * textScale, alignment: .trailing)
                    Text(timeLabel(track.duration)).font(.system(size: 12 * textScale, design: .monospaced))
                        .foregroundStyle(.secondary).frame(width: 44 * textScale, alignment: .trailing)
                }
            }.padding(.vertical, 4).contentShape(Rectangle())
                .accessibilityLabel("\(track.title), \(track.artist), \(track.quality)")
                .accessibilityAction(named: "Play") { play() }
            Button {
                toggleFavorite()
            } label: {
                Image(systemName: favorite ? "heart.fill" : "heart")
                    .font(.system(size: 17)).foregroundStyle(favorite ? Color.red : Color.secondary)
                    .frame(width: 36, height: 40).contentShape(Rectangle())
            }.buttonStyle(.plain).padding(.leading, 11)
                .accessibilityLabel(
                    "\(favorite ? "Unfavorite" : "Favorite") \(track.title)")
            SongActionButton(title: "Actions for \(track.title)", actions: actions)
                .frame(width: 28, height: 32)
        }.padding(.horizontal, 8)
            .foregroundStyle(.primary)
    }
}
