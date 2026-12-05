package com.stillmusic.player

import android.content.Context
import android.net.Uri
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive

data class HealthIssue(val song: Song, val message: String)
data class HealthState(val running: Boolean = false, val checked: Int = 0, val total: Int = 0,
    val issues: List<HealthIssue> = emptyList(), val complete: Boolean = false, val error: String? = null)

internal class LibraryHealth(private val context: Context) {
    private val exactDurationFormats = setOf("flac", "wav", "wave", "aif", "aiff", "aifc") + NativeAudio.playbackExtensions
    private val preferences = context.getSharedPreferences("still-library-health", Context.MODE_PRIVATE)

    suspend fun scan(songs: List<Song>, full: Boolean, progress: suspend (Int, HealthIssue?) -> Unit) {
        if (!NativeAudio.available) throw java.io.IOException("The offline decoder is unavailable")
        val verified = preferences.all
        val pending = preferences.edit()
        if (full) pending.clear()
        val buffer = ByteArray(64 * 1024)
        try {
            for ((index, song) in songs.withIndex()) {
                currentCoroutineContext().ensureActive()
                val uri = Uri.parse(song.id)
                val stamp = signature(uri)
                var issue: HealthIssue? = null
                if (full || stamp == null || verified[song.id] != stamp) {
                    try {
                        NativeAudio.Reader(context, uri).use { reader ->
                            var bytes = 0L
                            val expectedBytes = if (song.format in exactDurationFormats) reader.frames * reader.channels * 2 else 0L
                            while (expectedBytes <= 0 || bytes < expectedBytes) {
                                currentCoroutineContext().ensureActive()
                                val count = reader.read(buffer, 0, buffer.size)
                                if (count < 0) break
                                bytes += count
                            }
                            if (bytes == 0L) throw java.io.IOException("No audio frames were decoded")
                            if (expectedBytes > 0 && bytes < expectedBytes) {
                                throw java.io.EOFException("Audio ended before the declared duration")
                            }
                        }
                        if (stamp != null && stamp == signature(uri)) pending.putString(song.id, stamp)
                    } catch (e: kotlinx.coroutines.CancellationException) { throw e }
                    catch (e: Exception) {
                        pending.remove(song.id)
                        issue = HealthIssue(song, e.localizedMessage ?: "The audio could not be read or decoded")
                    }
                }
                progress(index + 1, issue)
            }
        } finally {
            val ids = songs.mapTo(hashSetOf()) { it.id }
            verified.keys.filterNot(ids::contains).forEach(pending::remove)
            pending.apply()
        }
    }

    private fun signature(uri: Uri): String? = runCatching {
        context.contentResolver.query(uri, arrayOf("_size", "last_modified"), null, null, null)?.use { result ->
            if (!result.moveToFirst()) return@use null
            val size = result.getLong(0)
            val modified = result.getLong(1)
            if (size > 0 && modified > 0) "1:$size:$modified" else null
        }
    }.getOrNull()
}

@Composable internal fun LibraryHealthScreen(state: HealthState, scan: (Boolean) -> Unit, cancel: () -> Unit, close: () -> Unit) {
    Column(Modifier.fillMaxSize()) {
        Header("Library Health", close)
        if (state.running) LinearProgressIndicator(
            progress = { if (state.total == 0) 0f else state.checked.toFloat() / state.total },
            modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp))
        Row(Modifier.padding(horizontal = 12.dp)) {
            if (state.running) TextButton(onClick = cancel) { Text("Cancel scan") }
            else {
                TextButton(onClick = { scan(false) }) { Text("Scan songs") }
                TextButton(onClick = { scan(true) }) { Text("Full rescan") }
            }
        }
        val status = state.error ?: when {
            state.running -> "Checked ${state.checked} of ${state.total} songs"
            state.complete -> "Checked ${state.checked} songs. ${state.issues.size} need attention."
            state.checked > 0 -> "Scan stopped after ${state.checked} of ${state.total} songs."
            else -> "Check your audio files for read and decoding errors."
        }
        Text(status, Modifier.padding(horizontal = 16.dp, vertical = 8.dp))
        LazyColumn { items(state.issues, key = { it.song.id }) { issue ->
            ListItem(headlineContent = { Text(issue.song.title) }, supportingContent = {
                Text("${issue.message}\n${Uri.decode(issue.song.id)}")
            })
        } }
    }
}
