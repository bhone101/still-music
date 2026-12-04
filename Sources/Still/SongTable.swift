import AppKit
import Combine
import StillCore
import SwiftUI

/// Use AppKit's selection and reuse only the row views the table needs to display.
struct SongTable<Row: View>: NSViewRepresentable {
    let tracks: [Track]
    let selection: SongSelection
    let keyboardResultID: String?
    let rowHeight: CGFloat
    var songDeletionCount = 0
    let play: (Track) -> Void
    let actions: ([Track]) -> [SongAction]
    let row: (Track) -> Row

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let table = Table()
        let column = NSTableColumn(identifier: Coordinator.columnID)
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.autoresizingMask = [.width]
        table.headerView = nil
        table.style = .inset
        table.backgroundColor = .clear
        table.allowsMultipleSelection = true
        table.allowsEmptySelection = true
        table.rowHeight = rowHeight
        table.dataSource = context.coordinator
        table.delegate = context.coordinator
        context.coordinator.connect(to: table)

        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = table
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let table = scroll.documentView as? Table else { return }
        context.coordinator.update(to: self, in: table)
    }

    @MainActor final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        static var columnID: NSUserInterfaceItemIdentifier { .init("Song") }
        private var configuration: SongTable
        private var indexes: [String: Int] = [:]
        private var syncingSelection = false
        private var changes: AnyCancellable?

        init(_ configuration: SongTable) { self.configuration = configuration }

        func connect(to table: Table) {
            table.playRow = { [weak self] index in
                guard let self, configuration.tracks.indices.contains(index) else { return }
                configuration.play(configuration.tracks[index])
            }
            table.menuForSelection = { [weak self] selected in
                guard let self else { return nil }
                let tracks = configuration.tracks
                let songs = selected.compactMap { tracks.indices.contains($0) ? tracks[$0] : nil }
                return songs.isEmpty ? nil : SongAction.menu(configuration.actions(songs))
            }
            changes = configuration.selection.programmaticChanges.sink { [weak self, weak table] ids in
                if let table { self?.applySelection(ids, in: table) }
            }
        }

        func update(to next: SongTable, in table: Table) {
            let removedRow = deletedRow(in: next)
            let rebuild = indexes.isEmpty || configuration.tracks != next.tracks
                || configuration.rowHeight != next.rowHeight
            let focusChanged = configuration.keyboardResultID != next.keyboardResultID
            configuration = next
            if rebuild {
                indexes = Dictionary(next.tracks.enumerated().map { ($0.element.id, $0.offset) },
                                     uniquingKeysWith: { first, _ in first })
                syncingSelection = true
                table.rowHeight = next.rowHeight
                if let removedRow {
                    let animation: NSTableView.AnimationOptions =
                        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? [] : .effectFade
                    table.removeRows(at: IndexSet(integer: removedRow), withAnimation: animation)
                } else {
                    table.reloadData()
                }
                syncingSelection = false
                applySelection(next.selection.ids, in: table)
            }
            if !rebuild || removedRow != nil {
                table.enumerateAvailableRowViews { _, index in
                    if next.tracks.indices.contains(index),
                       let view = table.view(atColumn: 0, row: index, makeIfNecessary: false) as? NSHostingView<Row> {
                        view.rootView = next.row(next.tracks[index])
                    }
                }
            }
            if (rebuild || focusChanged), let id = next.keyboardResultID, let index = indexes[id] {
                table.scrollRowToVisible(index)
            }
        }

        private func deletedRow(in next: SongTable) -> Int? {
            let previous = configuration.tracks
            guard !indexes.isEmpty, next.songDeletionCount != configuration.songDeletionCount,
                  next.rowHeight == configuration.rowHeight, previous.count == next.tracks.count + 1 else { return nil }
            let index = next.tracks.indices.first { previous[$0] != next.tracks[$0] } ?? next.tracks.count
            return previous.dropFirst(index + 1).elementsEqual(next.tracks.dropFirst(index)) ? index : nil
        }

        private func applySelection(_ ids: Set<String>, in table: NSTableView) {
            let selected = IndexSet(ids.compactMap { indexes[$0] })
            guard selected != table.selectedRowIndexes else { return }
            syncingSelection = true
            table.selectRowIndexes(selected, byExtendingSelection: false)
            syncingSelection = false
        }

        func numberOfRows(in tableView: NSTableView) -> Int { configuration.tracks.count }

        func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row index: Int) -> NSView? {
            let content = configuration.row(configuration.tracks[index])
            if let host = tableView.makeView(withIdentifier: Self.columnID, owner: nil) as? NSHostingView<Row> {
                host.rootView = content
                return host
            }
            let host = NSHostingView(rootView: content)
            host.identifier = Self.columnID
            return host
        }

        func tableView(_ tableView: NSTableView, typeSelectStringFor column: NSTableColumn?, row: Int) -> String? {
            configuration.tracks[row].title
        }

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !syncingSelection, let table = notification.object as? NSTableView else { return }
            let tracks = configuration.tracks
            configuration.selection.updateFromTable(Set(table.selectedRowIndexes.compactMap {
                tracks.indices.contains($0) ? tracks[$0].id : nil
            }))
        }
    }

    final class Table: NSTableView {
        var playRow: (@MainActor (Int) -> Void)?
        var menuForSelection: (@MainActor (IndexSet) -> NSMenu?)?

        override init(frame: NSRect) {
            super.init(frame: frame)
            target = self
            doubleAction = #selector(playClickedRow)
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        @objc private func playClickedRow() {
            if clickedRow >= 0 { playRow?(clickedRow) }
        }

        override func keyDown(with event: NSEvent) {
            let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
            if modifiers == .control, event.charactersIgnoringModifiers?.lowercased() == "a" {
                selectAll(nil)
            } else {
                super.keyDown(with: event)
            }
        }

        override func menu(for event: NSEvent) -> NSMenu? {
            let row = row(at: convert(event.locationInWindow, from: nil))
            guard row >= 0 else { return nil }
            if !selectedRowIndexes.contains(row) {
                selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            }
            return menuForSelection?(selectedRowIndexes)
        }
    }
}
