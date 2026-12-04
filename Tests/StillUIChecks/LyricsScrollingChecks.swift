import AppKit
import StillCore
import SwiftUI

@MainActor
func checkLyricsScrolling() async throws {
    let clock = PlaybackClock()
    var audioPosition = 0.0
    let lyrics = Lyrics(lines: (0..<35).map { line in
        Lyrics.Line(
            time: Double(line),
            text: line.isMultiple(of: 2) ? "Lyric \(line)" : "A longer wrapped line of lyrics, number \(line)")
    })
    let host = NSHostingView(rootView: HStack {
        SyncedLyricsView(
            lyrics: lyrics, clock: clock, isPlaying: true, animateFollowing: true, reduceMotion: true,
            playbackPosition: { audioPosition }, seek: { audioPosition = $0 }
        )
        List(0..<100, id: \.self) { Text("Song \($0)") }
            .frame(width: 150)
    })
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 460, height: 440),
        styleMask: [.titled], backing: .buffered, defer: false)
    window.contentView = host
    window.orderBack(nil)
    defer { window.orderOut(nil) }
    try await Task.sleep(for: .milliseconds(300))

    let scrollViews = findScrollViews(in: host)
    guard let lyricScroll = scrollViews.first(where: { $0.verticalScroller is LyricsScroller }),
          let lyricBar = lyricScroll.verticalScroller as? LyricsScroller,
          let listBar = scrollViews.first(where: { $0 !== lyricScroll })?.verticalScroller,
          let document = lyricScroll.documentView
    else { preconditionFailure("The lyrics and library scrollers did not mount") }
    precondition(!(listBar is LyricsScroller))
    let visibleFraction = lyricScroll.contentView.bounds.height / document.bounds.height
    precondition(abs(lyricBar.knobProportion - visibleFraction) < 0.02)
    precondition(!lyricBar.showsThumb)

    let start = lyricScroll.contentView.bounds.minY
    // The lyrics should pick up a timestamp before the general playback clock ticks.
    audioPosition = 1.05
    var positions: [CGFloat] = []
    for _ in 0..<10 {
        try await Task.sleep(for: .milliseconds(35))
        positions.append(lyricScroll.contentView.bounds.minY)
        precondition(!lyricBar.showsThumb)
    }
    try await Task.sleep(for: .milliseconds(400))
    let centered = lyricScroll.contentView.bounds.minY
    let intermediate = positions.filter { $0 > start + 1 && $0 < centered - 1 }
    precondition(Set(intermediate).count >= 4, "Following should move through intermediate positions")
    precondition(positions == positions.sorted(), "Following should glide toward the next line")
    guard let activeLine = findLine(1, in: document) else { preconditionFailure("The active line did not mount") }
    let clip = lyricScroll.contentView
    precondition(abs(activeLine.convert(activeLine.bounds, to: clip).midY - clip.bounds.midY) < 1.5)

    // Scroll during another transition. The wheel should cancel the glide so
    // future timestamp changes cannot fight the reader.
    audioPosition = 2.05
    try await Task.sleep(for: .milliseconds(80))
    let event = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: -3, wheel2: 0, wheel3: 0)
    guard let event, let wheel = NSEvent(cgEvent: event) else { preconditionFailure("Could not create a scroll event") }
    lyricScroll.scrollWheel(with: wheel)
    try await Task.sleep(for: .milliseconds(150))
    let manualPosition = lyricScroll.contentView.bounds.minY
    precondition(lyricBar.showsThumb && manualPosition > centered)

    audioPosition = 8.05
    try await Task.sleep(for: .seconds(1))
    precondition(lyricScroll.contentView.bounds.minY == manualPosition && !lyricBar.showsThumb)
    print("PASS: synced lyrics glide through intermediate positions, keep native scrollbar proportions, and stop following on manual input")
}

@MainActor
private func findScrollViews(in view: NSView) -> [NSScrollView] {
    if let scrollView = view as? NSScrollView { return [scrollView] }
    return view.subviews.flatMap(findScrollViews)
}

@MainActor
private func findLine(_ index: Int, in view: NSView) -> LyricsScrollAnchor.Anchor? {
    if let anchor = view as? LyricsScrollAnchor.Anchor, anchor.line == index { return anchor }
    return view.subviews.lazy.compactMap { findLine(index, in: $0) }.first
}
