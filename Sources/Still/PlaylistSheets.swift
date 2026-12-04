import StillCore
import SwiftUI

private typealias PlaylistState<Value> = SwiftUI.State<Value>

struct PlaylistNameSheet: View {
    @ObservedObject var model: PlayerModel
    let playlist: MusicPlaylist?
    let tracks: [Track]
    @Environment(\.dismiss) private var dismiss
    @PlaylistState private var name = ""
    @PlaylistState private var error: String?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(playlist == nil ? "Create a playlist" : "Rename playlist").font(.title2.weight(.semibold))
            TextField("Playlist name", text: $name).textFieldStyle(.roundedBorder).focused($focused)
                .onSubmit(save)
            if let error { Text(error).font(.caption).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(playlist == nil ? "Create" : "Save", action: save).keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.padding(24).frame(width: 360)
            .onAppear {
                name = playlist?.name ?? ""
                focused = true
            }
    }
    private func save() {
        do {
            try model.editPlaylistName(name, id: playlist?.id, adding: tracks)
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}

struct PlaylistSongsSheet: View {
    @ObservedObject var model: PlayerModel
    let playlist: MusicPlaylist
    @Environment(\.dismiss) private var dismiss
    @PlaylistState private var selected: Set<String> = []
    @PlaylistState private var search = ""
    @PlaylistState private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Songs in \(playlist.name)").font(.title2.weight(.semibold)).lineLimit(1)
            TextField("Find songs", text: $search).textFieldStyle(.roundedBorder)
            List(
                model.tracks.filter {
                    search.isEmpty || "\($0.title) \($0.artist) \($0.album)".localizedCaseInsensitiveContains(search)
                }
            ) { track in
                Toggle(
                    isOn: Binding(
                        get: { selected.contains(track.id) },
                        set: { if $0 { selected.insert(track.id) } else { selected.remove(track.id) } })
                ) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(track.title).lineLimit(1)
                        Text(track.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }.toggleStyle(.checkbox).padding(.vertical, 3)
            }
            if model.tracks.isEmpty { Text("Add music to your library first.").foregroundStyle(.secondary) }
            if let error { Text(error).font(.caption).foregroundStyle(.red) }
            HStack {
                Text(songCountLabel(selected.count)).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Done") {
                    do {
                        try model.updatePlaylistSongs(playlist.id, selected: selected)
                        dismiss()
                    } catch { self.error = error.localizedDescription }
                }.keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width: 480, height: 480)
            .onAppear { selected = Set(playlist.trackIDs) }
    }
}

struct SmartPlaylistSheet: View {
    @ObservedObject var model: PlayerModel
    let playlist: MusicPlaylist?
    @Environment(\.dismiss) private var dismiss
    @PlaylistState private var name = ""
    @PlaylistState private var rules = SmartPlaylistRules()
    @PlaylistState private var error: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(playlist == nil ? "Create smart playlist" : "Edit smart playlist").font(.title2.bold())
            TextField("Playlist name", text: $name)
            Text("Songs must match all rules. Leave a text field empty to match any value.").font(.callout).foregroundStyle(.secondary)
            TextField("Artist contains", text: $rules.artist)
            TextField("Genre contains", text: $rules.genre)
            Toggle("Favorites only", isOn: $rules.favoritesOnly)
            Toggle("No recorded qualified listen", isOn: $rules.neverPlayedOnly)
            Text("Listening history is local to Still. History discarded before this update cannot be recovered.").font(.caption).foregroundStyle(.secondary)
            Text(rules.explanation).font(.caption)
            if let error { Text(error).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    rules.artist = rules.artist.trimmingCharacters(in: .whitespacesAndNewlines)
                    rules.genre = rules.genre.trimmingCharacters(in: .whitespacesAndNewlines)
                    do { try model.saveSmartPlaylist(name: name, rules: rules, id: playlist?.id); dismiss() }
                    catch { self.error = error.localizedDescription }
                }.keyboardShortcut(.defaultAction).disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.textFieldStyle(.roundedBorder).padding(24).frame(width: 430)
            .onAppear { name = playlist?.name ?? ""; rules = playlist?.smartRules ?? SmartPlaylistRules() }
    }
}
