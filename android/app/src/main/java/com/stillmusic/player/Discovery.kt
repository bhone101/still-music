package com.stillmusic.player

import java.util.Locale

data class SmartRules(val artist: String = "", val genre: String = "", val favoritesOnly: Boolean = false,
    val neverPlayedOnly: Boolean = false) {
    internal fun matches(song: Song, favorites: Set<String>, lastPlayed: Map<String, Long>) =
        song.artist.contains(artist, ignoreCase = true) && song.genre.contains(genre, ignoreCase = true) &&
            (!favoritesOnly || song.id in favorites) && (!neverPlayedOnly || song.id !in lastPlayed)
}

internal enum class DiscoveryCollection(val id: String, val title: String) {
    ForgottenFavorites("forgotten-favorites", "Forgotten Favorites"),
    NeverPlayed("never-played", "Never Played"),
    RecentlyAdded("recently-added", "Recently Added");

    fun songs(library: Library, lastPlayed: Map<String, Long>, now: Long): List<Song> = when (this) {
        ForgottenFavorites -> library.songs.filter { it.id in library.favorites &&
            (lastPlayed[it.id] ?: 0) <= now - REPEAT_WINDOW_MS }.sortedBy { lastPlayed[it.id] ?: 0 }
        NeverPlayed -> library.songs.filter { it.id !in lastPlayed }
        RecentlyAdded -> library.songs.sortedWith(compareByDescending<Song> { it.addedAt }
            .thenByDescending { it.importOrder }).take(50)
    }
}

internal data class ArtistCredit(val id: String, val name: String)
private val creditListSeparators = Regex("[;\\r\\n\\u0000]")
private val creditSeparators = Regex("\\s*,\\s*|\\s+(?:&|/|and|feat(?:uring)?\\.?|ft\\.?)\\s+", RegexOption.IGNORE_CASE)
private val featuredCredit = Regex("\\s+[\\[(]\\s*(?:feat(?:uring)?\\.?|ft\\.?)\\s+(.+)[\\])]\\s*$", RegexOption.IGNORE_CASE)
private val whitespace = Regex("\\s+")
internal val Song.artistCredits: List<ArtistCredit>
    get() {
        val values = artist.split(creditListSeparators)
        val names = if (values.size > 1) values else artist.replace(featuredCredit, " feat. \$1").split(creditSeparators)
        return names.map { it.trim().replace(whitespace, " ") }.filter(String::isNotEmpty)
            .ifEmpty { listOf("Unknown artist") }.map { ArtistCredit(it.lowercase(Locale.ROOT), it) }.distinctBy { it.id }
    }

internal fun movedSongs(previous: List<Song>, scanned: List<Song>): Map<String, String> {
    val oldIds = previous.mapTo(hashSetOf()) { it.id }
    val newIds = scanned.mapTo(hashSetOf()) { it.id }
    // Size, duration and source properties narrow collisions, and both sides must be unique.
    fun signature(song: Song) = listOf(song.title, song.artist, song.album, song.size, song.duration,
        song.format, song.sampleRate, song.bits)
    val missing = previous.filter { it.id !in newIds && it.duration > 0 && it.size > 0 }.groupBy(::signature)
    val added = scanned.groupBy(::signature)
    return missing.entries.mapNotNull { (key, songs) ->
        val old = songs.singleOrNull() ?: return@mapNotNull null
        val new = added[key]?.singleOrNull()?.takeUnless { it.id in oldIds } ?: return@mapNotNull null
        old.id to new.id
    }.toMap()
}
