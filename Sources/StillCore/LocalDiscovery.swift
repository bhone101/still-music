import Foundation

public struct SmartPlaylistRules: Codable, Equatable {
    public var artist = ""
    public var genre = ""
    public var favoritesOnly = false
    public var neverPlayedOnly = false
    public init() {}
    public func matches(_ track: Track, favorites: Set<String>, history: ListeningHistory) -> Bool {
        (artist.isEmpty || track.artist.localizedCaseInsensitiveContains(artist))
            && (genre.isEmpty || (track.genre ?? "").localizedCaseInsensitiveContains(genre))
            && (!favoritesOnly || favorites.contains(track.id))
            && (!neverPlayedOnly || history.lastPlayed[track.id] == nil)
    }
    public var explanation: String {
        var parts: [String] = []
        if !artist.isEmpty { parts.append("artist contains ‘\(artist)’") }
        if !genre.isEmpty { parts.append("genre contains ‘\(genre)’") }
        if favoritesOnly { parts.append("in Favorites") }
        if neverPlayedOnly { parts.append("no recorded qualified listen") }
        return parts.isEmpty ? "All songs in your library. Updates automatically." : "Matches all rules: " + parts.joined(separator: "; ") + ". Updates automatically."
    }
}

public enum LocalDiscovery {
    public static func tracks(in section: LibrarySection, tracks: [Track], favorites: Set<String>, history: ListeningHistory, at now: Date = Date()) -> [Track] {
        switch section {
        case .forgottenFavorites:
            return tracks.filter { favorites.contains($0.id) && (history.lastPlayed[$0.id] ?? .distantPast) <= now.addingTimeInterval(-30 * 86400) }
                .sorted { (history.lastPlayed[$0.id] ?? .distantPast) < (history.lastPlayed[$1.id] ?? .distantPast) }
        case .neverPlayed: return tracks.filter { history.lastPlayed[$0.id] == nil }
        case .recentlyAdded: return Array(tracks.suffix(50).reversed())
        default: return []
        }
    }
}
