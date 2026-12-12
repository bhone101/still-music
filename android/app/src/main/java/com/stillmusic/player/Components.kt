package com.stillmusic.player

import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Favorite
import androidx.compose.material.icons.filled.FavoriteBorder
import androidx.compose.material.icons.filled.Search
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

@Composable fun Art(song: Song?, modifier: Modifier = Modifier, large: Boolean = false) {
    val context = LocalContext.current
    val bitmap by key(song?.id, song?.modified, large) { produceState<android.graphics.Bitmap?>(song?.let { Artwork.peek(it, large) }, song?.id, song?.modified, large) { value = song?.let { Artwork.peek(it, large) }; value = song?.let { Artwork.load(context, it, large) } } }
    Box(modifier.clip(CoverShape).background(MaterialTheme.colorScheme.surfaceContainerHigh),
        contentAlignment = Alignment.Center) {
        val cover = bitmap
        if (cover != null) Image(cover.asImageBitmap(), null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
        else Icon(painterResource(R.drawable.ic_still_monochrome), null,
            Modifier.fillMaxSize(.9f).aspectRatio(1f), tint = StillBlue)
    }
}
@Composable fun Glyph(kind: String, description: String?, modifier: Modifier = Modifier, tint: Color = MaterialTheme.colorScheme.onBackground) {
    Canvas(modifier.size(22.dp).then(if (description != null) Modifier.semantics { contentDescription = description } else Modifier)) {
        val s = size.width / 24f
        fun line(x: Float, y: Float, a: Float, b: Float) = drawLine(tint, Offset(x*s,y*s),Offset(a*s,b*s),2*s,StrokeCap.Round)
        fun triangle(x: Float, reverse: Boolean = false) {
            val p = Path().apply { moveTo(x*s,5*s); lineTo((x+if(reverse) -10 else 10)*s,12*s); lineTo(x*s,19*s); close() }; drawPath(p,tint)
        }
        when(kind) {
            "play" -> triangle(8f)
            "pause" -> { drawRect(tint,Offset(7*s,5*s),androidx.compose.ui.geometry.Size(3*s,14*s));drawRect(tint,Offset(14*s,5*s),androidx.compose.ui.geometry.Size(3*s,14*s)) }
            "next" -> { triangle(5f);line(18f,5f,18f,19f) }
            "previous" -> { triangle(19f,true);line(6f,5f,6f,19f) }
            "moon" -> {
                val path = Path().apply { moveTo(15*s,3*s); cubicTo(4*s,2*s,0*s,16*s,10*s,21*s); cubicTo(16*s,24*s,22*s,18*s,21*s,14*s); cubicTo(13*s,19*s,8*s,10*s,15*s,3*s) }
                drawPath(path,tint,style=Stroke(1.7f*s))
            }
            "sun" -> {
                drawCircle(tint,4*s,style=Stroke(1.7f*s))
                for(i in 0..7) { val a = i * kotlin.math.PI / 4; line(12f+8f*kotlin.math.cos(a).toFloat(),12f+8f*kotlin.math.sin(a).toFloat(),12f+10f*kotlin.math.cos(a).toFloat(),12f+10f*kotlin.math.sin(a).toFloat()) }
            }
            "clock" -> {drawCircle(tint,9*s,style=Stroke(1.8f*s));line(12f,6f,12f,12f);line(12f,12f,16f,14f)}
            "art" -> {drawRoundRect(tint,Offset(3*s,3*s),androidx.compose.ui.geometry.Size(18*s,18*s),androidx.compose.ui.geometry.CornerRadius(3*s),style=Stroke(1.8f*s));drawCircle(tint,4*s,style=Stroke(1.8f*s))}
            "lyrics" -> { line(5f,6f,19f,6f); line(7f,12f,17f,12f); line(9f,18f,15f,18f) }
            "queue" -> { line(4f,6f,20f,6f); line(4f,12f,20f,12f); line(4f,18f,12f,18f); line(16f,18f,20f,18f) }
            "folder" -> {
                val path = Path().apply {
                    moveTo(3*s, 7*s); lineTo(9*s, 7*s); lineTo(12*s, 10*s); lineTo(21*s, 10*s)
                    lineTo(21*s, 19*s); lineTo(3*s, 19*s); close()
                }
                drawPath(path, tint, style = Stroke(1.8f*s))
            }
            "health" -> {
                line(3f,12f,8f,12f); line(8f,12f,11f,6f); line(11f,6f,14f,18f)
                line(14f,18f,17f,12f); line(17f,12f,21f,12f)
            }
            "grip" -> for (x in listOf(9f, 15f)) for (y in listOf(6f, 12f, 18f)) {
                drawCircle(tint, 1.25f*s, Offset(x*s, y*s))
            }
            "normal" -> { line(4f,12f,20f,12f); line(15f,7f,20f,12f); line(15f,17f,20f,12f) }
            "shuffle" -> {line(4f,6f,8f,6f);line(8f,6f,16f,18f);line(16f,18f,21f,18f);line(4f,18f,8f,18f);line(8f,18f,16f,6f);line(16f,6f,21f,6f);line(18f,3f,21f,6f);line(18f,9f,21f,6f)}
            else -> {
                line(4f,10f,4f,6f); line(4f,6f,20f,6f); line(20f,6f,17f,3f)
                line(20f,14f,20f,18f); line(20f,18f,4f,18f); line(4f,18f,7f,21f)
                if(kind == "repeat-one") { line(11f,10f,13f,9f); line(13f,9f,13f,15f) }
            }
        }
    }
}
@Composable fun Control(kind: String, label: String, action: () -> Unit, selected: Boolean = false, enabled: Boolean = true) {
    IconButton(onClick = action, enabled = enabled, modifier = Modifier.size(48.dp)) { Glyph(kind, label, tint = if (selected) StillBlue else MaterialTheme.colorScheme.onBackground.copy(alpha = if (enabled) 1f else .4f)) }
}
@Composable internal fun FavoriteButton(favorite: Boolean, toggle: () -> Unit) {
    IconButton(onClick = toggle) {
        Icon(if (favorite) Icons.Default.Favorite else Icons.Default.FavoriteBorder,
            if (favorite) "Remove from Favorites" else "Add to Favorites",
            tint = if (favorite) StillBlue else MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

@Composable internal fun MiniPlayer(song: Song?, state: PlaybackState, open: () -> Unit, play: () -> Unit,
    favorite: Boolean, toggleFavorite: () -> Unit) {
    if (song == null) return
    Surface(
        Modifier.padding(horizontal = 12.dp, vertical = 8.dp).fillMaxWidth(),
        shape = PlayerPanelShape,
        color = MaterialTheme.colorScheme.surface,
        border = androidx.compose.foundation.BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant),
        shadowElevation = 3.dp
    ) {
        Column(Modifier.padding(horizontal = 8.dp, vertical = 7.dp)) {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Row(Modifier.weight(1f).clip(CoverShape).clickable(role = Role.Button, onClickLabel = "Open Now Playing", onClick = open)
                    .heightIn(min = 52.dp).padding(start = 3.dp),
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    Art(song, Modifier.size(42.dp))
                    Column(Modifier.weight(1f).padding(end = 4.dp)) {
                        Text(song.title, style = MaterialTheme.typography.labelLarge, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        Text(song.artist, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
                            maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                }
                FavoriteButton(favorite, toggleFavorite)
                FilledTonalIconButton(onClick = play, enabled = state.connected) {
                    Glyph(if (state.showPlay) "play" else "pause", if (state.showPlay) "Play" else "Pause",
                        Modifier.size(20.dp), MaterialTheme.colorScheme.onSecondaryContainer)
                }
            }
            LinearProgressIndicator(
                progress = { if (state.duration > 0) (state.position.toFloat() / state.duration).coerceIn(0f, 1f) else 0f },
                modifier = Modifier.fillMaxWidth().padding(horizontal = 5.dp).height(2.dp),
                color = StillBlue, trackColor = MaterialTheme.colorScheme.outlineVariant, gapSize = 0.dp, drawStopIndicator = {}
            )
        }
    }
}

@Composable internal fun MusicSearch(value: String, change: (String) -> Unit, modifier: Modifier = Modifier) {
    val focus = androidx.compose.ui.platform.LocalFocusManager.current
    OutlinedTextField(value = value, onValueChange = change, modifier = modifier.fillMaxWidth(), singleLine = true,
        placeholder = { Text("Songs, artists, albums") },
        leadingIcon = { Icon(Icons.Default.Search, null) },
        trailingIcon = {
            if (value.isNotEmpty()) IconButton(onClick = { change("") }) { Icon(Icons.Default.Close, "Clear search") }
        },
        shape = MaterialTheme.shapes.medium,
        colors = OutlinedTextFieldDefaults.colors(unfocusedBorderColor = MaterialTheme.colorScheme.outlineVariant,
            focusedContainerColor = MaterialTheme.colorScheme.surface, unfocusedContainerColor = MaterialTheme.colorScheme.surface),
        keyboardOptions = androidx.compose.foundation.text.KeyboardOptions(imeAction = androidx.compose.ui.text.input.ImeAction.Search),
        keyboardActions = androidx.compose.foundation.text.KeyboardActions(onSearch = { focus.clearFocus() }))
}
