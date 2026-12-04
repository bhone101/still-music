import SwiftUI
import Combine
import StillCore

private typealias QueueState<Value> = SwiftUI.State<Value>

struct QueueView: View {
    let model: PlayerModel
    @StateObject private var presentation: QueuePresentation
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(model: PlayerModel) {
        self.model = model
        _presentation = StateObject(wrappedValue: QueuePresentation(model: model))
    }

    private func edit(_ action: () -> Void) {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.12), action)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Queue").font(.headline)
                Spacer()
                Button("Close") { withoutQueueAnimation { dismiss() } }
                    .keyboardShortcut(.cancelAction)
            }
            if let current = presentation.snapshot.current {
                Text("Now playing").font(.caption).foregroundStyle(.secondary)
                Text(current.title).lineLimit(1)
                Text(current.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Divider()
            }
            HStack {
                Text("Up next").font(.headline)
                Text(songCountLabel(presentation.snapshot.rows.count))
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                if let id = presentation.pendingUndoID {
                    Button("Undo") { model.undoQueueEdit(id) }
                        .accessibilityLabel("Undo queue edit")
                }
                Button("Clear upcoming") {
                    withoutQueueAnimation { model.clearQueue() }
                }.disabled(presentation.snapshot.rows.isEmpty)
            }
            if presentation.snapshot.rows.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "text.line.first.and.arrowtriangle.forward")
                        .font(.system(size: 28)).accessibilityHidden(true)
                    Text("Your queue is clear").font(.headline)
                    Text("Use a song’s menu to play it next or add it to the queue.")
                        .font(.caption).multilineTextAlignment(.center)
                }
                .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(presentation.snapshot.rows) { row in
                        let track = row.track
                        HStack(spacing: 10) {
                            Image(systemName: "line.3.horizontal")
                                .foregroundStyle(.tertiary).accessibilityHidden(true)
                            Button {
                                model.playQueueEntry(row.id)
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(track.title).lineLimit(1)
                                    Text(track.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                                .accessibilityLabel("Play \(track.title) by \(track.artist)")
                            Text(timeLabel(track.duration))
                                .font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary)
                                .accessibilityLabel("Duration \(timeLabel(track.duration))")
                            Button {
                                edit { model.removeQueueEntry(row.id) }
                            } label: {
                                Image(systemName: "minus").frame(width: 28, height: 28)
                                    .contentShape(Rectangle())
                            }.buttonStyle(.plain)
                                .help("Remove from queue")
                                .accessibilityLabel("Remove \(track.title) from queue")
                        }.padding(.vertical, 4)
                            .listRowBackground(Color.clear)
                    }
                    .onMove { offsets, destination in
                        edit { model.moveQueueEntries(from: offsets, to: destination) }
                    }
                }.listStyle(.plain)
                    .scrollContentBackground(.hidden)
            }
        }.padding(20).frame(width: 420, height: 520)
    }
}

struct QueueButton: View {
    let model: PlayerModel
    let expanded: Bool
    let count: Int
    @QueueState private var showingQueue = false

    var body: some View {
        Button {
            togglePlayerPopover { showingQueue.toggle() }
        } label: {
            Image(systemName: "list.bullet")
                .font(.system(size: expanded ? 20 : 19))
                .frame(width: 40, height: 42)
                .contentShape(Rectangle())
                .overlay(alignment: .topTrailing) {
                    if count > 0 {
                        Text(count > 99 ? "99+" : String(count))
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .padding(.horizontal, 4).padding(.vertical, 1)
                            .foregroundStyle(Palette.ink)
                            .background(Palette.selected, in: Capsule())
                            .allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Queue")
        .accessibilityValue("\(songCountLabel(count)) up next")
        .help("Queue · \(songCountLabel(count)) up next")
        .playerPopover(isPresented: $showingQueue) { QueueView(model: model) }
    }
}

// Observe only queue/metadata changes, not the player's four-times-a-second clock.
@MainActor private final class QueuePresentation: ObservableObject {
    struct Row: Identifiable, Equatable {
        let id: UUID
        let track: Track
    }
    struct Snapshot: Equatable {
        var current: Track?
        var rows: [Row] = []
    }
    @Published private(set) var snapshot = Snapshot()
    @Published private(set) var pendingUndoID: UUID?
    private var subscription: AnyCancellable?

    init(model: PlayerModel) {
        model.$queueFeedback
            .map { $0?.id }
            .removeDuplicates()
            .assign(to: &$pendingUndoID)

        subscription = Publishers.CombineLatest3(model.$tracks, model.$queue, model.$currentID)
            .map { tracks, queue, currentID in
                let index = Dictionary(tracks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                return Snapshot(
                    current: currentID.flatMap { index[$0] },
                    rows: queue.upcoming.compactMap { entry in
                        index[entry.trackID].map { Row(id: entry.id, track: $0) }
                    })
            }
            .removeDuplicates()
            .sink { [weak self] in self?.snapshot = $0 }
    }
}

private func withoutQueueAnimation(_ action: () -> Void) {
    var transaction = Transaction(animation: nil)
    transaction.disablesAnimations = true
    withTransaction(transaction, action)
}
