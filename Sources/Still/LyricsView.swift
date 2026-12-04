import StillCore
import SwiftUI

private typealias LyricsState<Value> = SwiftUI.State<Value>

struct LyricsActionsButton: View {
    @ObservedObject var model: PlayerModel
    @LyricsState private var showingActions = false

    var body: some View {
        Button {
            togglePlayerPopover { showingActions.toggle() }
        } label: {
            HStack(spacing: 8) {
                Text("Lyrics actions").font(.system(size: 16, weight: .semibold))
                Image(systemName: "chevron.down")
                    .font(.system(size: 12, weight: .semibold))
                    .accessibilityHidden(true)
            }
            .foregroundStyle(Palette.ink)
            .frame(minHeight: 40)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Find, import, write or remove lyrics for this song")
        .playerPopover(isPresented: $showingActions) { actions }
    }

    private var actions: some View {
        VStack(spacing: 2) {
            Button {
                perform(model.findCurrentLyricsOnline)
            } label: {
                Label("Find online", systemImage: "magnifyingglass")
            }
            .disabled(model.current == nil || model.loadingLyrics || model.savingLyrics || model.uploadingLyrics)
            .help("Search LRCLIB using this song’s title and artist")
            Button {
                perform(model.uploadLyrics)
            } label: {
                Label("Import lyrics", systemImage: "square.and.arrow.up")
            }
            .disabled(model.current == nil || model.uploadingLyrics || model.savingLyrics)
            .help("Choose a local .lrc or .txt file for this song")
            Button {
                perform(model.writeLyricsToFile)
            } label: {
                Label("Write lyrics to file", systemImage: "square.and.arrow.down")
            }
            .disabled(
                !model.canWriteEmbeddedLyrics || model.lyrics.isEmpty || model.savingLyrics || model.loadingLyrics
                    || model.uploadingLyrics || model.savingCover
            )
            .help("Replace embedded lyrics in this FLAC, MP3 or M4A file")
            Button {
                perform(model.hasUnsavedLyrics ? model.discardLyricsChanges : model.deleteLyrics)
            } label: {
                Label(
                    model.hasUnsavedLyrics ? "Discard changes" : "Delete lyrics",
                    systemImage: model.hasUnsavedLyrics ? "arrow.uturn.backward" : "trash")
            }
            .disabled(
                model.loadingLyrics || model.savingLyrics || model.uploadingLyrics
                    || (!model.hasUnsavedLyrics
                        && (!model.canWriteEmbeddedLyrics || !model.canDeleteLyrics || model.savingCover))
            )
            .help(
                model.hasUnsavedLyrics
                    ? "Remove the app draft without changing the audio or sidecar files"
                    : "Remove embedded lyrics and clear this song’s lyrics in Still Music")
        }
        .buttonStyle(PlayerPopoverActionStyle())
        .padding(10)
        .frame(width: 224)
    }

    private func perform(_ action: () -> Void) {
        showingActions = false
        action()
    }
}

struct LyricsView: View {
    @ObservedObject var model: PlayerModel
    let clock: PlaybackClock
    let animateFollowing: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var plainScroll = LyricsScrollController()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if model.hasUnsavedLyrics {
                Text("Unsaved changes").font(.system(size: 12)).foregroundStyle(.secondary)
                    .help("These lyrics are saved in Still Music, but have not been written into the song")
            }
            if model.loadingLyrics {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if model.lyrics.isEmpty {
                Text("No lyrics found").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if model.lyrics.lines.isEmpty {
                ScrollView {
                    Text(model.lyrics.plainText).font(.system(size: 28)).lineSpacing(10).multilineTextAlignment(.center)
                        .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .center)
                        .background { LyricsScrollAnchor(controller: plainScroll) }
                }
            } else {
                SyncedLyricsView(
                    lyrics: model.lyrics, clock: clock, isPlaying: model.isPlaying,
                    animateFollowing: animateFollowing, reduceMotion: reduceMotion,
                    playbackPosition: { model.livePlaybackPosition }, seek: model.seek(to:)
                ).id(model.currentID)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct SyncedLyricsView: View {
    private static let stableLayoutLimit = 500

    let lyrics: Lyrics
    let clock: PlaybackClock
    let isPlaying: Bool
    let animateFollowing: Bool
    let reduceMotion: Bool
    let playbackPosition: () -> Double
    let seek: (Double) -> Void
    @LyricsState private var following = true
    @LyricsState private var currentLine: Int?
    @StateObject private var scrolling = LyricsScrollController()

    init(
        lyrics: Lyrics, clock: PlaybackClock, isPlaying: Bool, animateFollowing: Bool, reduceMotion: Bool,
        playbackPosition: @escaping () -> Double, seek: @escaping (Double) -> Void
    ) {
        self.lyrics = lyrics
        self.clock = clock
        self.isPlaying = isPlaying
        self.animateFollowing = animateFollowing
        self.reduceMotion = reduceMotion
        self.playbackPosition = playbackPosition
        self.seek = seek
        _currentLine = LyricsState(initialValue: lyrics.currentLine(at: clock.position))
    }

    private var followTarget: Int? { following ? currentLine ?? 0 : nil }
    private var usesLazyLayout: Bool { lyrics.lines.count > Self.stableLayoutLimit }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ScrollViewReader { proxy in
                GeometryReader { geometry in
                    ScrollView {
                        Group {
                            // Measure typical songs up front so wrapped lines scroll to their exact centers.
                            if usesLazyLayout {
                                LazyVStack(spacing: 28) { rows }
                            } else {
                                VStack(spacing: 28) { rows }
                            }
                        }
                        .padding(.vertical, geometry.size.height / 2)
                        .background { LyricsScrollAnchor(controller: scrolling) }
                    }
                    .onAppear {
                        scrolling.onManualScroll = { following = false }
                    }
                    .onDisappear {
                        scrolling.onManualScroll = nil
                        scrolling.follow(nil, animated: false)
                    }
                    .onChange(of: followTarget, initial: true) { previous, target in
                        scrolling.follow(target, animated: animateFollowing && previous != target)
                    }
                    .onChange(of: geometry.size) { _, _ in scrolling.scheduleCenter() }
                    .onChange(of: animateFollowing) { _, animate in
                        if !animate { scrolling.follow(followTarget, animated: false) }
                    }
                    .task(id: followTarget) {
                        // A far seek in a very long file may target a line the lazy stack hasn't mounted.
                        guard usesLazyLayout, let target = followTarget else { return }
                        do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
                        if !scrolling.hasMountedLine(target) {
                            proxy.scrollTo(target, anchor: .center)
                        }
                    }
                }
            }
            HStack {
                if !following { Button("Resume following") { following = true } }
                Spacer()
            }.frame(height: 28)
        }
        .onReceive(clock.$position) { updateLine(at: $0) }
        .task(id: isPlaying) {
            // The general playback UI ticks at 4 Hz. Sample just this visible
            // pane more often so close timestamps don't change in bursts.
            guard isPlaying else { return }
            while !Task.isCancelled {
                updateLine(at: playbackPosition())
                do { try await Task.sleep(for: .milliseconds(33)) } catch { return }
            }
        }
        .onChange(of: lyrics) { _, updated in
            currentLine = updated.currentLine(at: clock.position)
        }
    }

    private func updateLine(at position: Double) {
        let index = lyrics.currentLine(at: position)
        if currentLine != index { currentLine = index }
    }

    private var rows: some View {
        ForEach(lyrics.lines.indices, id: \.self) { index in
            lineButton(at: index)
                .id(index)
                .background {
                    if index == followTarget {
                        LyricsScrollAnchor(controller: scrolling, line: index)
                    }
                }
        }
    }

    private func lineButton(at index: Int) -> some View {
        let line = lyrics.lines[index]
        let isActive = index == currentLine
        return Button {
            seek(line.time)
            following = true
        } label: {
            Text(line.text.isEmpty ? " " : line.text)
                .font(.system(size: 34, weight: .semibold))
                .multilineTextAlignment(.center)
                .lineSpacing(8)
                .foregroundStyle(isActive ? Color.primary : Color.secondary.opacity(0.65))
                .frame(maxWidth: .infinity, alignment: .center)
                .scaleEffect(isActive || reduceMotion ? 1 : 0.94)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: isActive)
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}
