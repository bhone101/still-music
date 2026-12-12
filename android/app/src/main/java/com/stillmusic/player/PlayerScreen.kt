package com.stillmusic.player

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.input.nestedscroll.NestedScrollConnection
import androidx.compose.ui.input.nestedscroll.NestedScrollSource
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.isActive

@OptIn(ExperimentalLayoutApi::class)
@Composable internal fun PlayerScreen(song: Song?, state: PlaybackState, player: PlaybackModel, online: Boolean,
    favorite: Boolean, toggleFavorite: () -> Unit, close: () -> Unit, queue: () -> Unit, browse: (Int, String, String) -> Unit) {
    var lyricsVisible by rememberSaveable { mutableStateOf(false) }
    var timer by remember { mutableStateOf(false) }
    Column(Modifier.fillMaxSize()) {
        Row(Modifier.fillMaxWidth().heightIn(min = 56.dp).padding(horizontal = 8.dp),
            verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClick = close) { Icon(Icons.Default.KeyboardArrowDown, "Close Now Playing") }
            Text("Now Playing", Modifier.weight(1f), style = MaterialTheme.typography.titleLarge, maxLines = 1, overflow = TextOverflow.Ellipsis)
            IconButton(onClick = queue) { Glyph("queue", "Open queue", tint = StillBlue) }
        }
        if (song == null) {
            Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) { Text("Choose a song from your library") }
            return
        }
        val duration = state.duration.takeIf { it > 0 } ?: song.duration
        val lyricSong = remember(song, duration) { song.copy(duration = duration) }
        val metadata: @Composable () -> Unit = { TrackHeading(song, favorite, toggleFavorite, browse) }
        val transport: @Composable () -> Unit = {
            PlayerTransport(state, duration, player, { timer = true })
        }
        BoxWithConstraints(Modifier.weight(1f).fillMaxWidth()) {
            val wide = maxWidth >= 600.dp && maxWidth > maxHeight
            if (wide) {
                Row(Modifier.fillMaxSize().padding(horizontal = ScreenGutter, vertical = 10.dp),
                    horizontalArrangement = Arrangement.spacedBy(24.dp)) {
                    PlayerMat(lyricSong, state.position, online, lyricsVisible, { lyricsVisible = it }, player::seek,
                        Modifier.weight(1f).fillMaxHeight())
                    Column(Modifier.weight(1f).fillMaxHeight().verticalScroll(rememberScrollState()),
                        verticalArrangement = Arrangement.Center) {
                        metadata()
                        transport()
                    }
                }
            } else {
                val coverWidth = (maxHeight - 300.dp).coerceIn(176.dp, 440.dp)
                Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState())
                    .padding(horizontal = ScreenGutter, vertical = 8.dp),
                    horizontalAlignment = Alignment.CenterHorizontally) {
                    Column(Modifier.widthIn(max = 500.dp).fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally) {
                        metadata()
                        PlayerMat(lyricSong, state.position, online, lyricsVisible, { lyricsVisible = it }, player::seek,
                            Modifier.widthIn(max = coverWidth).fillMaxWidth().padding(vertical = 6.dp))
                        transport()
                    }
                }
            }
        }
    }
    if (timer) SleepTimerSheet(state.timerRemaining, state.timerAtEnd, { timer = false }) { minutes, atEnd ->
        player.timer(minutes, atEnd)
        timer = false
    }
}

@Composable private fun TrackHeading(song: Song, favorite: Boolean, toggleFavorite: () -> Unit,
    browse: (Int, String, String) -> Unit) {
    Column(Modifier.fillMaxWidth()) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(song.title, Modifier.weight(1f).clip(CoverShape).clickable(role = Role.Button, onClickLabel = "Browse album") {
                browse(1, song.albumKey, song.album)
            }.heightIn(min = 48.dp).wrapContentHeight(),
                style = MaterialTheme.typography.headlineSmall, maxLines = 2, overflow = TextOverflow.Ellipsis)
            FavoriteButton(favorite, toggleFavorite)
        }
        LazyRow(horizontalArrangement = Arrangement.spacedBy(14.dp)) {
            itemsIndexed(song.artistCredits, key = { _, credit -> credit.id }) { _, credit ->
                Text(credit.name, Modifier.clip(CoverShape)
                    .clickable(role = Role.Button, onClickLabel = "Browse artist") { browse(2, credit.id, credit.name) }
                    .heightIn(min = 48.dp).widthIn(min = 48.dp, max = 260.dp).wrapContentHeight(),
                    color = StillBlue, style = MaterialTheme.typography.bodyMedium,
                    maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
        Text(song.quality, modifier = Modifier.padding(bottom = 6.dp),
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            style = MaterialTheme.typography.labelMedium.copy(fontFamily = FontFamily.Monospace))
    }
}

@Composable private fun PlayerMat(song: Song, position: Long, online: Boolean, lyrics: Boolean,
    selectLyrics: (Boolean) -> Unit, seek: (Long) -> Unit, modifier: Modifier) {
    Surface(modifier, shape = PlayerPanelShape, color = MaterialTheme.colorScheme.surfaceContainer) {
        BoxWithConstraints(Modifier.padding(horizontal = 10.dp, vertical = 8.dp)) {
            // A bounded landscape panel should make room for the switch before the artwork/lyrics body.
            val boundedHeight = constraints.hasFixedHeight
            Column(horizontalAlignment = Alignment.CenterHorizontally) {
                Row(Modifier.selectableGroup().padding(bottom = 6.dp), horizontalArrangement = Arrangement.Center) {
                    listOf(false to "Artwork", true to "Lyrics").forEach { (showLyrics, label) ->
                        val active = lyrics == showLyrics
                        Box(Modifier.clip(CoverShape)
                            .background(if (active) MaterialTheme.colorScheme.surface else MaterialTheme.colorScheme.surfaceContainer)
                            .selectable(active, role = Role.Tab) { selectLyrics(showLyrics) }
                            .heightIn(min = 48.dp).padding(horizontal = 12.dp), contentAlignment = Alignment.Center) {
                            Text(label, style = MaterialTheme.typography.labelLarge,
                                color = if (active) StillBlue else MaterialTheme.colorScheme.onSurfaceVariant)
                        }
                    }
                }
                val panel = if (boundedHeight) Modifier.weight(1f).fillMaxWidth()
                    else Modifier.fillMaxWidth().aspectRatio(1f)
                Box(panel, contentAlignment = Alignment.Center) {
                    val body = if (boundedHeight && !lyrics) Modifier.aspectRatio(1f, matchHeightConstraintsFirst = true)
                        else Modifier.fillMaxSize()
                    ArtworkLyricsPanel(song, position, online, lyrics, seek, body)
                }
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable private fun PlayerTransport(state: PlaybackState, duration: Long, player: PlaybackModel, timer: () -> Unit) {
    var dragging by remember(state.id) { mutableStateOf<Float?>(null) }
    val length = duration.coerceAtLeast(1)
    Column(Modifier.fillMaxWidth().padding(top = 4.dp, bottom = 8.dp)) {
        Slider(
            value = dragging ?: (state.position.toFloat() / length).coerceIn(0f, 1f),
            onValueChange = { dragging = it },
            onValueChangeFinished = { dragging?.let { player.seek((it * length).toLong()) }; dragging = null },
            modifier = Modifier.fillMaxWidth().semantics { contentDescription = "Playback position" },
            enabled = state.connected && state.duration > 0
        )
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.CenterVertically) {
            val label = MaterialTheme.typography.bodySmall.copy(fontFamily = FontFamily.Monospace)
            val color = MaterialTheme.colorScheme.onSurfaceVariant
            Text(durationText(dragging?.let { (it * length).toLong() } ?: state.position), style = label, color = color)
            Text(durationText(duration), style = label, color = color)
        }
        Row(Modifier.fillMaxWidth().padding(top = 12.dp, bottom = 4.dp), horizontalArrangement = Arrangement.Center,
            verticalAlignment = Alignment.CenterVertically) {
            Control("previous", "Previous song", player::previous, enabled = state.connected)
            Spacer(Modifier.width(16.dp))
            FilledIconButton(onClick = player::toggle, enabled = state.connected, modifier = Modifier.size(width = 88.dp, height = 56.dp),
                shape = MaterialTheme.shapes.medium) {
                Glyph(if (state.showPlay) "play" else "pause", if (state.showPlay) "Play" else "Pause",
                    Modifier.size(28.dp), MaterialTheme.colorScheme.onPrimary)
            }
            Spacer(Modifier.width(16.dp))
            Control("next", "Next song", player::next, enabled = state.connected)
        }
        FlowRow(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.Center) {
            Control("shuffle", state.mode.label, player::cycleMode, state.mode == PlayMode.Shuffle, state.connected)
            Control("repeat-one", if (state.repeatSong) "Turn Repeat Song off" else "Repeat Song",
                player::toggleRepeat, state.repeatSong, state.connected)
            val timerActive = state.timerAtEnd || state.timerRemaining > 0
            TextButton(onClick = timer, enabled = state.connected, modifier = Modifier.heightIn(min = 48.dp)) {
                Glyph("clock", null, Modifier.size(20.dp), if (timerActive) StillBlue else MaterialTheme.colorScheme.onSurfaceVariant)
                Spacer(Modifier.width(6.dp))
                Text(when {
                    state.timerAtEnd -> "End of song"
                    timerActive -> durationText(state.timerRemaining)
                    else -> "Sleep timer"
                })
            }
        }
    }
}
@Composable private fun ArtworkLyricsPanel(song: Song, position: Long, online: Boolean, visible: Boolean, seek: (Long) -> Unit, modifier: Modifier) {
    val context = LocalContext.current
    val repository = remember { LyricsRepository(context.applicationContext) }
    var lyrics by remember(song.id) { mutableStateOf(Lyrics(emptyList(), false)) }
    var lookupError by remember(song.id) { mutableStateOf<String?>(null) }
    var attempted by remember(song.id) { mutableStateOf(false) }
    var busy by remember(song.id) { mutableStateOf(false) }
    var request by remember(song.id) { mutableIntStateOf(0) }
    var following by remember(song.id) { mutableStateOf(true) }
    val list = rememberLazyListState()
    val active = if(lyrics.synced) LyricParser.activeIndex(lyrics.lines, position) else -1
    LaunchedEffect(song.id, song.lyricUri, song.duration, song.title, song.artist, online, request) {
        busy = true; lookupError = null; attempted = online || request > 0
        try {
            lyrics = resolveLyrics(online || request > 0, { repository.local(song) }, { repository.cached(song) }, { repository.online(song) })
        } catch(e: Exception) { if(e is CancellationException) throw e; lookupError = if(e is LyricsLookupException) e.message else "Couldn’t reach online lyrics. Check your connection and try again." }
        finally { if(kotlinx.coroutines.currentCoroutineContext().isActive) busy = false }
    }
    LaunchedEffect(visible, lyrics) {
        if(visible) following = true
    }
    LaunchedEffect(active, visible, following, lyrics) { if(visible && following && active >= 0) list.scrollToItem((active - 2).coerceAtLeast(0)) }
    Box(modifier.clip(CoverShape).background(MaterialTheme.colorScheme.surface)) {
        if(!visible) Art(song, Modifier.fillMaxSize(), large = true)
        else Column(Modifier.fillMaxSize().padding(20.dp)) {
            if(busy) LinearProgressIndicator(Modifier.fillMaxWidth())
            if(lyrics.lines.isEmpty()) Column(Modifier.weight(1f).fillMaxWidth(), verticalArrangement = Arrangement.Center, horizontalAlignment = Alignment.CenterHorizontally) {
                Text(if(busy) "Looking for lyrics…" else lookupError ?: if(attempted) "No matching lyrics found" else "No lyrics yet", textAlign = androidx.compose.ui.text.style.TextAlign.Center, fontWeight = FontWeight.SemiBold)
                if(!busy) TextButton(onClick = { request++ }) { Text("Find online") }
            } else {
                val connection = remember(song.id) { object : NestedScrollConnection { override fun onPreScroll(available: Offset, source: NestedScrollSource): Offset { if(source == NestedScrollSource.UserInput) following = false; return Offset.Zero } } }
                LazyColumn(Modifier.weight(1f).nestedScroll(connection), state = list, verticalArrangement = Arrangement.spacedBy(18.dp)) {
                    itemsIndexed(lyrics.lines) { index, line -> Text(line.text.ifBlank { "♪" }, color = if(!lyrics.synced || active == index) MaterialTheme.colorScheme.onSurface else MaterialTheme.colorScheme.onSurfaceVariant,
                        textAlign = androidx.compose.ui.text.style.TextAlign.Center, style = MaterialTheme.typography.titleLarge, fontWeight = if(active == index) FontWeight.Bold else FontWeight.Medium,
                        modifier = Modifier.fillMaxWidth().clickable(enabled = lyrics.synced) { seek(line.timeMs); following = true }.padding(vertical = 6.dp)) }
                }
                if(lyrics.synced && !following) TextButton(onClick = { following = true }) { Text("Resume following") }
            }
        }
    }
}
