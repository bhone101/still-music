import AppKit
import QuartzCore
import SwiftUI

// Keep AppKit's knob, track and sizing, but only draw them after user input.
final class LyricsScroller: NSScroller {
    var showsThumb = false {
        didSet { if oldValue != showsThumb { needsDisplay = true } }
    }

    override class var isCompatibleWithOverlayScrollers: Bool { true }

    override func drawKnob() {
        if showsThumb { super.drawKnob() }
    }

    override func drawKnobSlot(in slotRect: NSRect, highlight: Bool) {
        if showsThumb { super.drawKnobSlot(in: slotRect, highlight: highlight) }
    }

    override func testPart(_ point: NSPoint) -> NSScroller.Part {
        showsThumb ? super.testPart(point) : .noPart
    }
}

// A marker inside the document locates the native scroll view. A marker behind
// the active line provides its measured center, including any wrapped text.
struct LyricsScrollAnchor: NSViewRepresentable {
    let controller: LyricsScrollController
    var line: Int?

    func makeNSView(context: Context) -> Anchor { Anchor() }

    func updateNSView(_ view: Anchor, context: Context) {
        view.controller = controller
        view.line = line
        view.report()
    }

    final class Anchor: NSView {
        weak var controller: LyricsScrollController?
        var line: Int?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            report()
        }

        override func layout() {
            super.layout()
            if line != nil { report() }
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        func report() {
            if let line {
                controller?.place(self, at: line)
            } else {
                controller?.attach(to: window == nil ? nil : enclosingScrollView)
            }
        }

        @objc func advance(_ link: CADisplayLink) {
            controller?.advance(at: link.targetTimestamp)
        }
    }
}

@MainActor
final class LyricsScrollController: NSObject, ObservableObject {
    private weak var scrollView: NSScrollView?
    private weak var lineView: LyricsScrollAnchor.Anchor?
    private var lineIndex: Int?
    private var targetLine: Int?
    private var animateNextCenter = false
    private var centerTask: Task<Void, Never>?
    private var displayLink: CADisplayLink?
    private var movement: Movement?
    private var hideThumbTask: Task<Void, Never>?
    private var tracking = false
    var onManualScroll: (() -> Void)?

    func attach(to scrollView: NSScrollView?) {
        if self.scrollView !== scrollView {
            stopMoving()
            hideThumbTask?.cancel()
            tracking = false
            NotificationCenter.default.removeObserver(self)
            self.scrollView = scrollView
            if let scrollView {
                let notifications = NotificationCenter.default
                notifications.addObserver(self, selector: #selector(started), name: NSScrollView.willStartLiveScrollNotification, object: scrollView)
                notifications.addObserver(self, selector: #selector(scrolled), name: NSScrollView.didLiveScrollNotification, object: scrollView)
                notifications.addObserver(self, selector: #selector(ended), name: NSScrollView.didEndLiveScrollNotification, object: scrollView)
            }
        }
        if let scrollView, let original = scrollView.verticalScroller, !(original is LyricsScroller) {
            let scroller = LyricsScroller(frame: original.frame)
            scroller.controlSize = original.controlSize
            scrollView.verticalScroller = scroller
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }
        scheduleCenter()
    }

    func place(_ view: LyricsScrollAnchor.Anchor, at index: Int) {
        guard view.window != nil else { return }
        lineView = view
        lineIndex = index
        scheduleCenter()
    }

    func follow(_ index: Int?, animated: Bool) {
        targetLine = index
        animateNextCenter = animated
        if !animated { stopMoving() }
        guard index != nil else {
            stopMoving()
            return
        }
        setThumbVisible(false)
        scheduleCenter()
    }

    func hasMountedLine(_ index: Int) -> Bool {
        lineIndex == index && lineView?.window != nil
    }

    func scheduleCenter() {
        guard centerTask == nil, targetLine != nil else { return }
        centerTask = Task { @MainActor [weak self] in
            guard let self else { return }
            centerTask = nil
            centerLine()
        }
    }

    private func centerLine() {
        guard let targetLine, targetLine == lineIndex, let lineView, let scrollView,
              lineView.enclosingScrollView === scrollView else { return }
        let clip = scrollView.contentView
        let lineCenter = lineView.convert(lineView.bounds, to: clip).midY
        var proposed = clip.bounds
        proposed.origin.y += lineCenter - clip.bounds.midY
        let destination = clip.constrainBoundsRect(proposed).origin.y
        guard abs(destination - (movement?.destination ?? clip.bounds.minY)) >= 0.5 else { return }
        if animateNextCenter && !scrollView.inLiveResize {
            let now = CACurrentMediaTime()
            movement = Movement(
                start: clip.bounds.minY, destination: destination, time: now,
                initialVelocity: movement?.velocity(at: now) ?? 0)
            if displayLink == nil {
                let link = scrollView.displayLink(target: lineView, selector: #selector(LyricsScrollAnchor.Anchor.advance))
                link.add(to: .main, forMode: .common)
                displayLink = link
            }
        } else {
            stopMoving()
            moveClip(to: destination)
        }
        animateNextCenter = false
    }

    func advance(at time: CFTimeInterval) {
        guard let movement else { return }
        let sample = movement.sample(at: time)
        moveClip(to: sample.position)
        if sample.finished { stopMoving() }
    }

    private func moveClip(to y: CGFloat) {
        guard let scrollView else { return }
        let clip = scrollView.contentView
        clip.scroll(to: NSPoint(x: clip.bounds.minX, y: y))
        scrollView.reflectScrolledClipView(clip)
    }

    private func stopMoving() {
        displayLink?.invalidate()
        displayLink = nil
        movement = nil
    }

    @objc private func started(_ notification: Notification) {
        tracking = true
        scrolled(notification)
    }

    @objc private func scrolled(_ notification: Notification) {
        hideThumbTask?.cancel()
        follow(nil, animated: false)
        onManualScroll?()
        setThumbVisible(true)
        if !tracking { scheduleThumbHide() }
    }

    @objc private func ended(_: Notification) {
        tracking = false
        scheduleThumbHide()
    }

    private func scheduleThumbHide() {
        hideThumbTask?.cancel()
        hideThumbTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .milliseconds(850)) } catch { return }
            self?.setThumbVisible(false)
        }
    }

    private func setThumbVisible(_ visible: Bool) {
        guard let scrollView, let scroller = scrollView.verticalScroller as? LyricsScroller,
              scroller.showsThumb != visible else { return }
        scroller.showsThumb = visible
        if visible { scrollView.flashScrollers() }
    }

    deinit { displayLink?.invalidate() }

    // Critically damped movement keeps velocity continuous if a new line comes
    // in before the previous movement has settled.
    private struct Movement {
        let start: CGFloat
        let destination: CGFloat
        let time: CFTimeInterval
        let initialVelocity: CGFloat
        private let damping: CGFloat = 14

        func sample(at timestamp: CFTimeInterval) -> (position: CGFloat, finished: Bool) {
            let elapsed = max(0, timestamp - time)
            let offset = start - destination
            let remaining = (offset + (initialVelocity + damping * offset) * elapsed) * exp(-damping * elapsed)
            if elapsed >= 0.72 || (abs(remaining) < 0.35 && abs(velocity(at: timestamp)) < 7) {
                return (destination, true)
            }
            return (destination + remaining, false)
        }

        func velocity(at timestamp: CFTimeInterval) -> CGFloat {
            let elapsed = max(0, timestamp - time)
            let decay = damping * (initialVelocity + damping * (start - destination))
            return (initialVelocity - decay * elapsed) * exp(-damping * elapsed)
        }
    }
}
