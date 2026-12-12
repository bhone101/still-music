package com.stillmusic.player

import java.util.Locale

private val searchWhitespace = Regex("\\s+")

internal fun searchSongs(songs: List<Song>, query: String): List<Song> {
    if (query.isBlank()) return songs
    val terms = query.trim().split(searchWhitespace)
    return songs.filter { song ->
        val metadata = "${song.title} ${song.artist} ${song.album} ${song.albumArtist} " +
            "${song.composer} ${song.genre} ${song.folderLabel}"
        terms.all { metadata.contains(it, ignoreCase = true) }
    }
}

enum class SongSort(val label: String) {
    Title("Title"), Artist("Artist"), Album("Album"), Duration("Duration"), RecentlyModified("Recently modified"), DateAdded("Date added"), Quality("Quality")
}
internal fun sortedSongs(songs: List<Song>, sort: SongSort, descending: Boolean): List<Song> {
    val comparator = when (sort) {
        SongSort.Title -> compareBy<Song> { it.title.lowercase(Locale.ROOT) }
        SongSort.Artist -> compareBy<Song> { it.artist.lowercase(Locale.ROOT) }.thenBy { it.album.lowercase(Locale.ROOT) }
        SongSort.Album -> compareBy<Song> { it.album.lowercase(Locale.ROOT) }.thenBy { it.albumArtist.lowercase(Locale.ROOT) }
        SongSort.Duration -> compareBy<Song> { it.duration }
        SongSort.DateAdded -> compareByDescending<Song> { it.addedAt }.thenByDescending { it.importOrder }
        SongSort.Quality -> compareByDescending<Song> { if (it.format in losslessFormats) it.bits else 0 }
            .thenByDescending { it.sampleRate }.thenByDescending { it.bitrate }
        SongSort.RecentlyModified -> compareByDescending<Song> { it.modified }
    }.thenBy { it.title.lowercase(Locale.ROOT) }.thenBy { it.id }
    return songs.sortedWith(if (descending) comparator.reversed() else comparator)
}
internal val Song.folderKey: String get() = "$root\u001f$folder"
internal val Song.folderLabel: String get() = folder.substringAfter(':').ifBlank { android.net.Uri.decode(root).substringAfterLast('/') }.ifBlank { "Unknown folder" }
internal val Song.genreLabel: String get() = genre.ifBlank { "Unknown genre" }

private val losslessFormats = setOf("flac", "wav", "wave", "aiff", "aif", "aifc", "ape", "wv", "caf")
internal val Song.composerLabel: String get() = composer.ifBlank { "Unknown composer" }
