package com.stillmusic.player

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectDragGesturesAfterLongPress
import androidx.compose.foundation.gestures.scrollBy
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.draw.clip
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.zIndex
import kotlinx.coroutines.delay

@OptIn(ExperimentalLayoutApi::class)
@Composable internal fun QueueScreen(state: PlaybackState, player: PlaybackModel, songs: List<Song>, close: () -> Unit) {
    val songsById = remember(songs) { songs.associateBy { it.id } }
    val list = rememberLazyListState()
    val queueKeys = remember(state.queue) { state.queue.map { it.key } }
    val currentSlot = remember(state.queue, state.currentIndex) { state.queue.indexOfFirst { it.index == state.currentIndex } }
    var dragging by remember { mutableStateOf<String?>(null) }
    var dragY by remember { mutableFloatStateOf(0f) }
    var startY by remember { mutableFloatStateOf(0f) }
    var target by remember { mutableIntStateOf(-1) }
    val latestQueue by rememberUpdatedState(state.queue)
    val density = LocalDensity.current
    val edge = with(density) { 48.dp.toPx() }
    val scrollStep = with(density) { 12.dp.toPx() }
    fun updateTarget() {
        val center = startY + dragY
        list.layoutInfo.visibleItemsInfo.firstOrNull { center >= it.offset && center < it.offset + it.size }?.let { target = it.index }
    }
    LaunchedEffect(queueKeys) { dragging = null }
    LaunchedEffect(dragging, edge, scrollStep) {
        while (dragging != null) {
            val center = startY + dragY
            val info = list.layoutInfo
            val step = when {
                center < info.viewportStartOffset + edge -> -scrollStep
                center > info.viewportEndOffset - edge -> scrollStep
                else -> 0f
            }
            if (step != 0f) {
                list.scrollBy(step)
                updateTarget()
            }
            delay(16)
        }
    }
    Column(Modifier.fillMaxSize()) {
        Header("Queue", close)
        Row(Modifier.fillMaxWidth().padding(start = ScreenGutter, end = 8.dp),
            verticalAlignment = Alignment.CenterVertically) {
            Text(if (state.queue.size == 1) "1 entry" else "${state.queue.size} entries",
                Modifier.weight(1f), style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
            FlowRow(horizontalArrangement = Arrangement.End) {
                if (state.queueUndo) TextButton(onClick = player::undoQueue) { Text("Undo") }
                TextButton(onClick = player::clearUpcoming, enabled = currentSlot in 0 until state.queue.lastIndex) { Text("Clear upcoming") }
            }
        }
        HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
        if (state.queue.isEmpty()) Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) { Text("The queue is empty") }
        else Text("Hold a handle to reorder", style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.padding(horizontal = ScreenGutter, vertical = 8.dp))
        LazyColumn(state = list, contentPadding = PaddingValues(horizontal = 8.dp, vertical = 4.dp)) {
            itemsIndexed(state.queue, key = { _, item -> item.key }) { rowIndex, item ->
            val active = dragging == item.key
            val current = rowIndex == currentSlot
            Row(Modifier.fillMaxWidth().zIndex(if(active) 1f else 0f)
                .graphicsLayer {
                    val row = if (active) list.layoutInfo.visibleItemsInfo.firstOrNull { it.key == item.key } else null
                    translationY = if (row != null) startY + dragY - row.offset - row.size / 2f else 0f
                }
                .clip(CoverShape).background(when {
                    active || (dragging != null && target == rowIndex) -> MaterialTheme.colorScheme.primaryContainer
                    current -> MaterialTheme.colorScheme.surfaceContainer
                    else -> MaterialTheme.colorScheme.background
                })
                .clickable { player.jump(item.index) }.heightIn(min = 64.dp)
                .padding(start = 12.dp, top = 6.dp, bottom = 6.dp), verticalAlignment = Alignment.CenterVertically) {
                Art(songsById[item.id], Modifier.size(42.dp))
                Spacer(Modifier.width(12.dp))
                Column(Modifier.weight(1f)) {
                    if (current) Text("Now playing", style = MaterialTheme.typography.labelSmall, color = StillBlue)
                    else if (currentSlot >= 0 && rowIndex == currentSlot + 1) Text("Up next", style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    Text(item.title, color = if (current) StillBlue else MaterialTheme.colorScheme.onBackground, style = MaterialTheme.typography.titleMedium, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    Text(item.artist, color = MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.bodySmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
                Box(Modifier.size(48.dp).semantics(mergeDescendants = true) {
                    customActions = buildList {
                        if (rowIndex > 0) add(CustomAccessibilityAction("Move up") {
                            player.move(item.index, state.queue[rowIndex - 1].index)
                            true
                        })
                        if (rowIndex < state.queue.lastIndex) add(CustomAccessibilityAction("Move down") {
                            player.move(item.index, state.queue[rowIndex + 1].index)
                            true
                        })
                    }
                }.pointerInput(item.key) {
                    detectDragGesturesAfterLongPress(onDragStart = {
                        list.layoutInfo.visibleItemsInfo.firstOrNull { it.key == item.key }?.let { visible ->
                            startY = visible.offset + visible.size / 2f; dragY = 0f; target = visible.index; dragging = item.key
                        }
                    }, onDrag = { change, amount -> change.consume(); dragY += amount.y; updateTarget() },
                        onDragCancel = { dragging = null }, onDragEnd = {
                            val from = latestQueue.firstOrNull { it.key == dragging }?.index
                            val to = latestQueue.getOrNull(target)?.index
                            if (from != null && to != null && from != to) player.move(from, to)
                            dragging = null
                        })
                }, contentAlignment = Alignment.Center) { Glyph("grip", "Drag ${item.title} to reorder", tint = MaterialTheme.colorScheme.onSurfaceVariant) }
                IconButton(onClick = { player.remove(item.index) }) { Icon(Icons.Default.Close, "Remove ${item.title} from queue") }
            }
        } }
    }
}
