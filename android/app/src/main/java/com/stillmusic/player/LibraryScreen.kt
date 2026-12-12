package com.stillmusic.player

import kotlinx.coroutines.flow.collectLatest
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.background
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.selected
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

@OptIn(ExperimentalMaterial3Api::class)
@Composable internal fun LibraryScreen(state: LibraryState, model: LibraryModel, playback: PlaybackModel, currentId: String?, connected: Boolean, addMusic: () -> Unit, settings: () -> Unit, deleteSong: (Song) -> Unit, openHealth: () -> Unit,
    browseTab: Int, browseKey: String?, browseTitle: String, browseDone: () -> Unit) {
    var tab by rememberSaveable { mutableIntStateOf(0) }
    var searching by rememberSaveable { mutableStateOf(false) }
    var search by rememberSaveable { mutableStateOf("") }
    var group by rememberSaveable { mutableStateOf<String?>(null) }
    var groupTitle by rememberSaveable { mutableStateOf("") }
    var adding by remember { mutableStateOf(false) }
    var editPlaylist by remember { mutableStateOf<Playlist?>(null) }
    var deletePlaylist by remember { mutableStateOf<Playlist?>(null) }
    var editingSongs by remember { mutableStateOf<List<Song>?>(null) }
    var details by remember { mutableStateOf<Song?>(null) }
    var create by remember { mutableStateOf(false) }
    var playlistSongs by remember { mutableStateOf<List<Song>?>(null) }
    var creatingSongs by remember { mutableStateOf(emptyList<Song>()) }
    var selectedIds by remember { mutableStateOf(emptySet<String>()) }
    val history = remember { ListeningHistory.get(model.getApplication()) }
    val listens by history.plays.collectAsState()
    val lastPlayed by history.lastPlayed.collectAsState()
    LaunchedEffect(browseKey) {
        if (browseKey != null) {
            tab = browseTab; group = browseKey; groupTitle = browseTitle; searching = false; search = ""; browseDone()
        }
    }
    var rankingTime by remember { mutableLongStateOf(System.currentTimeMillis()) }
    LaunchedEffect(Unit) { while (true) { rankingTime = System.currentTimeMillis(); kotlinx.coroutines.delay(60_000) } }
    fun back() {
        when {
            selectedIds.isNotEmpty() -> selectedIds = emptySet()
            searching -> { searching = false; search = "" }
            group != null -> group = null
            tab in 4..6 -> tab = 7
        }
    }
    LaunchedEffect(tab, group, searching, search) { selectedIds = emptySet() }
    androidx.activity.compose.BackHandler(selectedIds.isNotEmpty() || searching || group != null || tab in 4..6) { back() }
    val view = if (searching) 0 else tab
    val collectionId = if (searching) null else group
    val library = state.library
    val songsById = remember(library.songs) { library.songs.associateBy { it.id } }
    val currentPlaylist = library.playlists.firstOrNull { it.id == collectionId }
    val manual = currentPlaylist?.takeIf { it.rules == null }
    val discovery = remember(library, lastPlayed, rankingTime) {
        DiscoveryCollection.entries.associateWith { it.songs(library, lastPlayed, rankingTime) }
    }
    val repeats = remember(listens, library.songs, rankingTime) { rankedRepeats(listens, library.songs.map { it.id }.toSet(), System.currentTimeMillis()) }
    val sortedLibrarySongs = remember(library.songs, state.sort, state.descending) { sortedSongs(library.songs, state.sort, state.descending) }
    val query = search.trim()
    val filtered = remember(sortedLibrarySongs, query, searching) {
        if (searching) searchSongs(sortedLibrarySongs, query) else sortedLibrarySongs
    }
    val panes = androidx.compose.runtime.saveable.rememberSaveableStateHolder()
    Column(Modifier.fillMaxSize()) {
        val nested = collectionId != null || tab in 4..6
        val title = when {
            searching -> "Search"
            collectionId != null -> currentPlaylist?.name ?: groupTitle
            tab == 4 -> "Folders"
            tab == 5 -> "Genres"
            tab == 6 -> "Composers"
            else -> "Library"
        }
        Row(Modifier.fillMaxWidth().heightIn(min = 66.dp)
            .padding(start = if (nested || searching) 4.dp else 14.dp, end = 8.dp),
            verticalAlignment = Alignment.CenterVertically) {
            if (nested || searching) IconButton(onClick = ::back) {
                Icon(Icons.AutoMirrored.Filled.ArrowBack, if (searching) "Close search" else "Back")
            } else Icon(painterResource(R.drawable.ic_still_monochrome), null,
                Modifier.size(40.dp).offset(x = (-4).dp), tint = StillBlue)
            Text(title, Modifier.weight(1f),
                style = if (nested || searching) MaterialTheme.typography.headlineSmall else MaterialTheme.typography.headlineLarge,
                maxLines = 2, overflow = TextOverflow.Ellipsis)
            if (!searching && view == 3 && (collectionId == "favorites" || manual != null)) {
                IconButton(onClick = { adding = true }) { Icon(Icons.Default.Add, "Add songs") }
            }
            if (!searching && currentPlaylist != null) {
                IconButton(onClick = { editPlaylist = currentPlaylist }) {
                    Icon(Icons.Default.Edit, if (currentPlaylist.rules == null) "Rename playlist" else "Edit smart playlist")
                }
            }
            if (!searching && !nested) {
                IconButton(onClick = { searching = true }) { Icon(Icons.Default.Search, "Search library") }
                if (view == 3) IconButton(onClick = { creatingSongs = emptyList(); create = true }) {
                    Icon(Icons.Default.Add, "New playlist")
                }
                var actions by remember { mutableStateOf(false) }
                Box {
                    IconButton(onClick = { actions = true }) { Icon(Icons.Default.MoreVert, "Library options") }
                    DropdownMenu(actions, { actions = false }) {
                        DropdownMenuItem(text = { Text("Add music") }, enabled = !state.scanning && !state.loading,
                            onClick = { actions = false; addMusic() })
                        DropdownMenuItem(text = { Text("Scan library") }, enabled = !state.scanning && !state.loading,
                            onClick = { actions = false; model.scan() })
                        DropdownMenuItem(text = { Text("Settings") }, onClick = { actions = false; settings() })
                    }
                }
            }
        }
        if (searching) {
            val focus = remember { FocusRequester() }
            MusicSearch(search, { search = it }, Modifier.padding(horizontal = ScreenGutter).padding(bottom = 10.dp).focusRequester(focus))
            LaunchedEffect(Unit) { focus.requestFocus() }
        } else if (!nested) {
            LibraryIndex(view) { tab = it }
        }
        if (state.scanning || state.loading) LinearProgressIndicator(Modifier.fillMaxWidth())

        panes.SaveableStateProvider(when {
            searching -> "search"
            collectionId != null -> "collection"
            else -> "section:$view"
        }) {
            when {
                state.loading -> Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) { Text("Loading library…") }
                searching && query.isEmpty() -> Unit
                library.songs.isEmpty() && view != 3 && view != 7 && !searching -> EmptyLibrary(addMusic, !state.scanning)
                view == 7 && collectionId == null -> LazyColumn(
                    contentPadding = PaddingValues(horizontal = ScreenGutter, vertical = 12.dp)
                ) {
                    item { BrowseRow("Recently played", "clock") { group = "recently-played"; groupTitle = "Recently played" } }
                    item { BrowseRow("Folders", "folder") { tab = 4 } }
                    item { BrowseRow("Genres", "lyrics") { tab = 5 } }
                    item { BrowseRow("Composers", "art") { tab = 6 } }
                    item { BrowseRow("Library Health", "health", open = openHealth) }
                }
                view == 0 || collectionId != null -> {
                    val songs = when(view) {
                        1 -> filtered.filter { it.albumKey == collectionId }
                        2 -> filtered.filter { song -> song.artistCredits.any { it.id == collectionId } }
                        4 -> filtered.filter { it.folderKey == collectionId }
                        5 -> filtered.filter { it.genreLabel == collectionId }
                        6 -> filtered.filter { it.composerLabel == collectionId }
                        3 -> if (collectionId == "favorites") filtered.filter { it.id in library.favorites } else if (collectionId == "on-repeat") {
                            val byId = filtered.associateBy { it.id }; repeats.mapNotNull { byId[it] }
                        } else {
                            val collection = DiscoveryCollection.entries.firstOrNull { it.id == collectionId }
                            val rules = currentPlaylist?.rules
                            when {
                                collection != null -> discovery.getValue(collection)
                                rules != null -> filtered.filter { rules.matches(it, library.favorites, lastPlayed) }
                                else -> {
                                    val byId = filtered.associateBy { it.id }
                                    currentPlaylist?.songs.orEmpty().mapNotNull { byId[it] }
                                }
                            }
                        }
                        7 -> remember(lastPlayed, filtered) {
                            filtered.filter { it.id in lastPlayed }.sortedByDescending { lastPlayed.getValue(it.id) }.take(50)
                        }
                        else -> filtered
                    }
                    val selectedSongs = songs.filter { it.id in selectedIds }
                    if (selectedSongs.isEmpty()) CollectionToolbar(songs.size, state.sort, state.descending,
                        sortable = view != 3 && view != 7, sort = model::sort,
                        play = if (collectionId != null && songs.isNotEmpty() && connected) ({ playback.play(songs, songs.first().id) }) else null)
                    if (selectedSongs.isNotEmpty()) Row(Modifier.fillMaxWidth().padding(horizontal = 12.dp), verticalAlignment = Alignment.CenterVertically) {
                        TextButton(onClick = { selectedIds = emptySet() }) { Text("Cancel") }
                        Text("${selectedSongs.size} selected", Modifier.weight(1f))
                        TextButton(onClick = { selectedIds = songs.map { it.id }.toSet() }) { Text("Select all") }
                        var selectionMenu by remember { mutableStateOf(false) }
                        Box {
                            IconButton(onClick = { selectionMenu = true }) { Icon(Icons.Default.MoreVert, "Selected song actions") }
                            DropdownMenu(selectionMenu, { selectionMenu = false }) {
                                DropdownMenuItem(text = { Text("Play next") }, enabled = connected, onClick = { playback.enqueue(selectedSongs, true); selectionMenu = false })
                                DropdownMenuItem(text = { Text("Add to queue") }, enabled = connected, onClick = { playback.enqueue(selectedSongs, false); selectionMenu = false })
                                DropdownMenuItem(text = { Text("Edit tags") }, enabled = state.editing?.running != true && !state.scanning, onClick = { editingSongs = selectedSongs; selectionMenu = false })
                                DropdownMenuItem(text = { Text("Add to playlist") }, onClick = { playlistSongs = selectedSongs; selectionMenu = false })
                                if (manual != null) DropdownMenuItem(text = { Text("Remove from playlist") }, onClick = { model.removeFromPlaylist(group.orEmpty(), selectedSongs.map { it.id }); selectedIds = emptySet(); selectionMenu = false })
                            }
                        }
                    }
                    if (songs.isEmpty()) Box(Modifier.weight(1f).fillMaxWidth().padding(24.dp), contentAlignment = Alignment.Center) {
                        Text(when {
                            searching -> "No matching music"
                            collectionId == "on-repeat" || collectionId == "recently-played" -> "Songs appear here after you listen."
                            manual != null || collectionId == "favorites" -> "Add songs to start this playlist."
                            else -> "No songs in this collection"
                        }, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                    val songListState = key(if (searching) query else collectionId) { androidx.compose.foundation.lazy.rememberLazyListState() }
                    val context = androidx.compose.ui.platform.LocalContext.current
                    LaunchedEffect(songs, songListState) {
                        snapshotFlow { songListState.firstVisibleItemIndex }.collectLatest { first ->
                            for (index in first until minOf(first + 40, songs.size)) Artwork.load(context, songs[index])
                        }
                    }
                    if (songs.isNotEmpty()) LazyColumn(Modifier.weight(1f), state = songListState,
                        contentPadding = PaddingValues(vertical = 4.dp)) { items(songs, key = { it.id }) { song ->
                        val targets = if (song.id in selectedIds) selectedSongs else listOf(song)
                        SongRow(song, song.id == currentId, song.id in library.favorites, connected,
                            selected = song.id in selectedIds, selectionCount = targets.size,
                            select = { selectedIds = if (song.id in selectedIds) selectedIds - song.id else selectedIds + song.id },
                            play = { if (selectedIds.isNotEmpty()) selectedIds = if (song.id in selectedIds) selectedIds - song.id else selectedIds + song.id else playback.play(songs, song.id) },
                            playNext = { playback.enqueue(targets, true) }, enqueue = { playback.enqueue(targets, false) }, favorite = { model.favorite(song.id) }, add = { playlistSongs = targets }, details = { details = song }, edit = { editingSongs = targets }, delete = { deleteSong(song) },
                            moveUp = if (manual != null && targets.size == 1 && manual.songs.indexOf(song.id) > 0) ({ model.movePlaylistSong(manual.id, song.id, -1) }) else null,
                            moveDown = if (manual != null && targets.size == 1 && manual.songs.indexOf(song.id) in 0 until manual.songs.lastIndex) ({ model.movePlaylistSong(manual.id, song.id, 1) }) else null,
                            remove = if (manual != null) ({ model.removeFromPlaylist(group.orEmpty(), targets.map { it.id }); selectedIds = selectedIds - targets.map { it.id }.toSet() }) else null)
                    } }
                }
                view in listOf(1, 2, 4, 5, 6) -> {
                    val credits = remember(filtered, view) {
                        if (view == 2) filtered.flatMap { song -> song.artistCredits.map { it to song } } else emptyList()
                    }
                    val names = remember(credits) { credits.associate { it.first.id to it.first.name } }
                    val groups = remember(filtered, view, credits) {
                        if (view == 2) credits.groupBy({ it.first.id }, { it.second })
                        else filtered.groupBy { when (view) { 1 -> it.albumKey; 4 -> it.folderKey; 6 -> it.composerLabel; else -> it.genreLabel } }
                    }
                    if (view == 1) LazyVerticalGrid(columns = GridCells.Adaptive(138.dp), modifier = Modifier.weight(1f),
                        contentPadding = PaddingValues(start = ScreenGutter, end = ScreenGutter, top = 16.dp, bottom = 16.dp),
                        horizontalArrangement = Arrangement.spacedBy(14.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
                        items(groups.keys.sortedBy { groups[it]?.first()?.album }, key = { it }) { key ->
                            val album = groups.getValue(key).first()
                            Surface(onClick = { group = key; groupTitle = album.album }, shape = MaterialTheme.shapes.medium,
                                color = MaterialTheme.colorScheme.surface) {
                                Column {
                                    Art(album, Modifier.fillMaxWidth().aspectRatio(1f))
                                    Column(Modifier.padding(10.dp)) {
                                        Text(album.album, style = MaterialTheme.typography.titleMedium, maxLines = 2, overflow = TextOverflow.Ellipsis)
                                        Text(album.albumArtist.ifBlank { album.artist }, style = MaterialTheme.typography.bodySmall,
                                            color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                    }
                                }
                            }
                        }
                    } else
                    LazyColumn(Modifier.weight(1f), contentPadding = PaddingValues(horizontal = ScreenGutter, vertical = 8.dp)) {
                        items(groups.keys.sortedWith(String.CASE_INSENSITIVE_ORDER), key = { it }) { key ->
                        val songs = groups.getValue(key); val title = when (view) { 1 -> songs.first().album; 4 -> songs.first().folderLabel; 2 -> names[key] ?: key; else -> key }
                        BrowseRow(title, subtitle = songCount(songs.size), song = songs.first()) { group = key; groupTitle = title }
                    } }
                }
                else -> LazyColumn(Modifier.weight(1f), contentPadding = PaddingValues(horizontal = 12.dp, vertical = 8.dp)) {
                    item { LibrarySectionTitle("For you") }
                    item { ListItem(headlineContent = { Text("Favorites") }, supportingContent = { val count = library.songs.count { it.id in library.favorites }; Text("$count ${if(count == 1) "song" else "songs"}") }, leadingContent = { CollectionBadge { Icon(Icons.Default.Favorite, null, tint = StillBlue) } }, modifier = Modifier.clickable { group = "favorites"; groupTitle = "Favorites" }, colors = ListItemDefaults.colors(containerColor = MaterialTheme.colorScheme.background)) }
                    item { ListItem(headlineContent = { Text("On Repeat") }, supportingContent = { Text("${repeats.size} ${if (repeats.size == 1) "song" else "songs"}") }, leadingContent = { CollectionBadge { Glyph("repeat", null, tint = StillBlue) } }, modifier = Modifier.clickable { group = "on-repeat"; groupTitle = "On Repeat" }, colors = ListItemDefaults.colors(containerColor = MaterialTheme.colorScheme.background)) }
                    items(DiscoveryCollection.entries, key = { it.id }) { collection ->
                        DiscoveryRow(collection, discovery.getValue(collection).size) { group = collection.id; groupTitle = collection.title }
                    }
                    item { LibrarySectionTitle("Your playlists") }
                    if (library.playlists.isEmpty()) item {
                        TextButton(onClick = { creatingSongs = emptyList(); create = true }, Modifier.padding(horizontal = 4.dp)) { Text("Create a playlist") }
                    }
                    items(library.playlists, key = { it.id }) { list -> ListItem(headlineContent = { Text(list.name) }, supportingContent = { val count = list.rules?.let { rules -> library.songs.count { rules.matches(it, library.favorites, lastPlayed) } } ?: list.songs.count(songsById::containsKey); Text("$count ${if(count == 1) "song" else "songs"}") }, leadingContent = { CollectionBadge { Glyph("queue", null, tint = StillBlue) } }, trailingContent = {
                        var menu by remember { mutableStateOf(false) }
                        Box { IconButton(onClick = { menu = true }) { Icon(Icons.Default.MoreVert, "Actions for ${list.name}") }
                            DropdownMenu(menu, { menu = false }) {
                                DropdownMenuItem(text = { Text(if (list.rules == null) "Rename playlist" else "Edit rules") }, onClick = { menu = false; editPlaylist = list })
                                DropdownMenuItem(text = { Text("Delete playlist") }, onClick = { menu = false; deletePlaylist = list }) }
                        }
                    }, modifier = Modifier.clickable { group = list.id; groupTitle = list.name }, colors = ListItemDefaults.colors(containerColor = MaterialTheme.colorScheme.background)) }
                }
            }
        }
    }
    editingSongs?.let { TagEditor(it, model, playback) { editingSongs = null } }
    deletePlaylist?.let { list -> AlertDialog(onDismissRequest = { deletePlaylist = null }, title = { Text("Delete playlist?") },
        text = { Text("Delete “${list.name}”? Your audio files will be kept.") },
        confirmButton = { TextButton(onClick = { model.deletePlaylist(list.id); deletePlaylist = null }) { Text("Delete") } },
        dismissButton = { TextButton(onClick = { deletePlaylist = null }) { Text("Cancel") } }) }
    details?.let { song -> AlertDialog(onDismissRequest = { details = null }, title = { Text("Song details") }, text = {
        Column(Modifier.verticalScroll(androidx.compose.foundation.rememberScrollState())) {
            listOf("Title" to song.title, "Artist" to song.artist, "Album" to song.album, "Album artist" to song.albumArtist, "Composer" to song.composer,
                "Bit rate" to if (song.bitrate > 0) "${song.bitrate / 1000} kbps" else "Unknown",
                "Format" to song.format, "Duration" to durationText(song.duration), "Sample rate" to if(song.sampleRate > 0) "${song.sampleRate} Hz" else "Unknown",
                "Bit depth" to if(song.bits > 0) "${song.bits} bit" else "Unknown", "File size" to android.text.format.Formatter.formatFileSize(androidx.compose.ui.platform.LocalContext.current, song.size),
                "File" to android.net.Uri.decode(song.id)).forEach { (label, value) ->
                Text(label, fontSize = 12.sp, color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.padding(top = 12.dp)); Text(value.ifBlank { "Unknown" })
            }
        }
    }, confirmButton = { TextButton(onClick = { details = null }) { Text("Close") } }) }
    if(adding && group != null) {
        var query by rememberSaveable { mutableStateOf("") }
        val matches = remember(library.songs, query) { searchSongs(library.songs, query) }
        val playlistItems = currentPlaylist?.songs
        val added = if (group == "favorites") library.favorites else remember(playlistItems) { playlistItems.orEmpty().toSet() }
        ModalBottomSheet(onDismissRequest = { adding = false }) {
            Column(Modifier.fillMaxWidth().fillMaxHeight(.85f).imePadding().padding(horizontal = 16.dp)) {
                Text("Add songs", fontSize = 22.sp, fontWeight = FontWeight.Bold)
                MusicSearch(query, { query = it }, Modifier.fillMaxWidth().padding(vertical = 16.dp))
                if (matches.isEmpty()) Text(if (query.isBlank()) "No songs in your library" else "No matching music",
                    color = MaterialTheme.colorScheme.onSurfaceVariant)
                LazyColumn { items(matches, key = { it.id }) { song ->
                    val alreadyAdded = song.id in added
                    Row(Modifier.fillMaxWidth().padding(vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
                        Art(song, Modifier.size(48.dp))
                        Column(Modifier.weight(1f).padding(horizontal = 12.dp)) { Text(song.title, maxLines = 1, overflow = TextOverflow.Ellipsis); Text(song.artist, fontSize = 12.sp, maxLines = 1) }
                        IconButton(onClick = { if(group == "favorites") model.favorite(song.id) else model.addToPlaylist(group.orEmpty(), song.id) }, enabled = !alreadyAdded) {
                            Icon(if(alreadyAdded) Icons.Default.Check else Icons.Default.Add, if(alreadyAdded) "Already added" else "Add ${song.title}")
                        }
                    }
                } }
            }
        }
    }
    if (create) PlaylistEditor(null, creatingSongs.isEmpty(),
        { name, rules -> model.savePlaylist(name, creatingSongs.map { it.id }, rules) }) { create = false }
    editPlaylist?.let { playlist ->
        PlaylistEditor(playlist, false, { name, rules -> model.savePlaylist(name, rules = rules, id = playlist.id) }) { editPlaylist = null }
    }
    playlistSongs?.let { songs -> AlertDialog(onDismissRequest = { playlistSongs = null }, title = { Text("Add ${songs.size} ${if (songs.size == 1) "song" else "songs"} to playlist") }, text = {
        Column(Modifier.verticalScroll(androidx.compose.foundation.rememberScrollState())) {
            TextButton(onClick = { creatingSongs = songs; playlistSongs = null; create = true }) { Text("Create a playlist…") }
            library.playlists.filter { it.rules == null }.forEach { list -> TextButton(enabled = songs.any { it.id !in list.songs }, onClick = { model.addToPlaylist(list.id, songs.map { it.id }); playlistSongs = null }) { Text(list.name) } }
        }
    }, confirmButton = { TextButton(onClick = { playlistSongs = null }) { Text("Close") } }) }
}
@OptIn(androidx.compose.foundation.ExperimentalFoundationApi::class)
@Composable private fun SongRow(song: Song, current: Boolean, isFavorite: Boolean, enabled: Boolean, selected: Boolean, selectionCount: Int, select: () -> Unit, play: () -> Unit, playNext: () -> Unit, enqueue: () -> Unit, favorite: () -> Unit, add: () -> Unit, remove: (() -> Unit)?, moveUp: (() -> Unit)?, moveDown: (() -> Unit)?, details: () -> Unit, edit: () -> Unit, delete: () -> Unit) {
    var menu by remember { mutableStateOf(false) }
    val rowColor = when {
        selected -> MaterialTheme.colorScheme.primaryContainer
        current -> MaterialTheme.colorScheme.surfaceContainer
        else -> MaterialTheme.colorScheme.background
    }
    Row(
        Modifier.fillMaxWidth().padding(horizontal = 8.dp).clip(CoverShape).background(rowColor)
            .semantics {
                this.selected = selected
                if (current) stateDescription = "Now playing"
            }
            .combinedClickable(onClick = play, onLongClickLabel = "Select song", onLongClick = select)
            .heightIn(min = 62.dp).padding(end = 2.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Box(Modifier.padding(horizontal = 4.dp).width(3.dp).height(24.dp).clip(RoundedCornerShape(2.dp))
            .background(if (current) StillBlue else androidx.compose.ui.graphics.Color.Transparent))
        if (selected) {
            Box(Modifier.size(42.dp), contentAlignment = Alignment.Center) {
                Icon(Icons.Default.Check, null, tint = MaterialTheme.colorScheme.onPrimaryContainer)
            }
        } else Art(song, Modifier.size(42.dp))
        Column(Modifier.weight(1f).padding(horizontal = 11.dp, vertical = 6.dp)) {
            Text(song.title, style = MaterialTheme.typography.titleMedium,
                color = if (current) StillBlue else MaterialTheme.colorScheme.onBackground,
                maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(song.artist, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
                maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        if (song.duration > 0) Text(durationText(song.duration), style = MaterialTheme.typography.labelMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant, fontFamily = androidx.compose.ui.text.font.FontFamily.Monospace)
        Box {
            IconButton(onClick = { menu = true }) { Icon(Icons.Default.MoreVert, "Actions for ${song.title}") }
            DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                DropdownMenuItem(text = { Text(if (selectionCount > 1) "Play $selectionCount songs next" else "Play next") }, enabled = enabled, onClick = { menu = false; playNext() })
                DropdownMenuItem(text = { Text(if (selectionCount > 1) "Add $selectionCount songs to queue" else "Add to queue") }, enabled = enabled, onClick = { menu = false; enqueue() })
                if (selectionCount == 1) DropdownMenuItem(text = { Text(if(isFavorite) "Remove from Favorites" else "Add to Favorites") }, onClick = { favorite(); menu = false })
                DropdownMenuItem(text = { Text("Add to playlist") }, onClick = { add(); menu = false })
                DropdownMenuItem(text = { Text("Edit tags") }, onClick = { menu = false; edit() })
                if (selectionCount == 1) DropdownMenuItem(text = { Text("Details") }, onClick = { menu = false; details() })
                if (selectionCount == 1) DropdownMenuItem(text = { Text("Delete song", color = MaterialTheme.colorScheme.error) }, onClick = { menu = false; delete() })
                if (moveUp != null) DropdownMenuItem(text = { Text("Move up in playlist") }, onClick = { moveUp(); menu = false })
                if (moveDown != null) DropdownMenuItem(text = { Text("Move down in playlist") }, onClick = { moveDown(); menu = false })
                if(remove != null) DropdownMenuItem(text = { Text("Remove from this playlist") }, onClick = { remove(); menu = false })
            }
        }
    }
}

@Composable private fun DiscoveryRow(collection: DiscoveryCollection, count: Int, open: () -> Unit) {
    ListItem(headlineContent = { Text(collection.title) }, supportingContent = { Text("$count songs") },
        leadingContent = { CollectionBadge { Glyph("queue", null) } }, modifier = Modifier.clickable(onClick = open),
        colors = ListItemDefaults.colors(containerColor = MaterialTheme.colorScheme.background))
}

@Composable private fun CollectionBadge(content: @Composable () -> Unit) {
    Surface(shape = CoverShape, color = MaterialTheme.colorScheme.surfaceContainer) {
        Box(Modifier.size(44.dp), contentAlignment = Alignment.Center) { content() }
    }
}

private val libraryIndex = listOf(0 to "Songs", 1 to "Albums", 2 to "Artists", 3 to "Playlists", 7 to "Browse")

@Composable private fun LibraryIndex(selected: Int, open: (Int) -> Unit) {
    Column {
        Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()).selectableGroup()
            .padding(horizontal = 12.dp), verticalAlignment = Alignment.Bottom) {
            libraryIndex.forEach { (destination, title) ->
                val active = selected == destination
                Column(
                    Modifier.selectable(active, role = Role.Tab) { open(destination) }.heightIn(min = 48.dp),
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.Bottom
                ) {
                    Text(title, Modifier.padding(horizontal = 10.dp, vertical = 10.dp),
                        style = MaterialTheme.typography.labelLarge,
                        color = if (active) StillBlue else MaterialTheme.colorScheme.onSurfaceVariant)
                    Box(Modifier.width(20.dp).height(3.dp).clip(RoundedCornerShape(2.dp))
                        .background(if (active) StillBlue else androidx.compose.ui.graphics.Color.Transparent))
                }
            }
        }
        HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
    }
}

@Composable private fun CollectionToolbar(
    count: Int, order: SongSort, descending: Boolean, sortable: Boolean,
    sort: (SongSort, Boolean) -> Unit, play: (() -> Unit)?
) {
    Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).padding(start = ScreenGutter, end = 8.dp),
        verticalAlignment = Alignment.CenterVertically) {
        Text(songCount(count), Modifier.weight(1f), style = MaterialTheme.typography.labelMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant)
        if (play != null) IconButton(onClick = play) { Glyph("play", "Play collection", tint = StillBlue) }
        if (sortable) {
            var expanded by remember { mutableStateOf(false) }
            Box {
                TextButton(onClick = { expanded = true }) {
                    Text(order.label)
                    Icon(Icons.Default.ArrowDropDown, "Sort songs")
                }
                DropdownMenu(expanded, { expanded = false }) {
                    SongSort.entries.forEach { option ->
                        DropdownMenuItem(text = { Text(option.label) },
                            trailingIcon = { if (order == option) Icon(Icons.Default.Check, "Selected") },
                            onClick = { sort(option, descending); expanded = false })
                    }
                    HorizontalDivider()
                    DropdownMenuItem(text = { Text("Reverse order") },
                        trailingIcon = { if (descending) Icon(Icons.Default.Check, "Selected") },
                        onClick = { sort(order, !descending); expanded = false })
                }
            }
        }
    }
}

@Composable private fun LibrarySectionTitle(title: String) {
    Text(title, Modifier.padding(start = 8.dp, top = 16.dp, bottom = 4.dp),
        style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
}

@Composable private fun BrowseRow(title: String, icon: String = "art", subtitle: String? = null, song: Song? = null, open: () -> Unit) {
    Row(Modifier.fillMaxWidth().clip(CoverShape).clickable(role = Role.Button, onClick = open)
        .heightIn(min = 62.dp).padding(vertical = 6.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        if (song != null) Art(song, Modifier.size(44.dp))
        else CollectionBadge { Glyph(icon, null, tint = StillBlue) }
        Column(Modifier.weight(1f)) {
            Text(title, style = MaterialTheme.typography.titleMedium, maxLines = 1, overflow = TextOverflow.Ellipsis)
            if (subtitle != null) Text(subtitle, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

@Composable private fun EmptyLibrary(addMusic: () -> Unit, enabled: Boolean) {
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(28.dp),
        verticalArrangement = Arrangement.Center, horizontalAlignment = Alignment.CenterHorizontally) {
        Art(null, Modifier.size(76.dp))
        Spacer(Modifier.height(18.dp))
        Text("Add your music", style = MaterialTheme.typography.headlineSmall)
        Text("Choose a folder with audio files.", Modifier.padding(top = 4.dp, bottom = 20.dp),
            color = MaterialTheme.colorScheme.onSurfaceVariant)
        Button(onClick = addMusic, enabled = enabled) { Text("Choose folder") }
    }
}

private fun songCount(count: Int) = if (count == 1) "1 song" else "$count songs"
