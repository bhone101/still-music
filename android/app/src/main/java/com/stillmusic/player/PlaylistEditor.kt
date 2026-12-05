package com.stillmusic.player

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier

@Composable internal fun PlaylistEditor(existing: Playlist?, allowSmart: Boolean,
    save: (String, SmartRules?) -> Boolean, dismiss: () -> Unit) {
    var name by rememberSaveable(existing?.id) { mutableStateOf(existing?.name.orEmpty()) }
    var smart by rememberSaveable(existing?.id) { mutableStateOf(existing?.rules != null) }
    var artist by rememberSaveable(existing?.id) { mutableStateOf(existing?.rules?.artist.orEmpty()) }
    var genre by rememberSaveable(existing?.id) { mutableStateOf(existing?.rules?.genre.orEmpty()) }
    var favorites by rememberSaveable(existing?.id) { mutableStateOf(existing?.rules?.favoritesOnly == true) }
    var neverPlayed by rememberSaveable(existing?.id) { mutableStateOf(existing?.rules?.neverPlayedOnly == true) }
    AlertDialog(onDismissRequest = dismiss,
        title = { Text(if (existing == null) "New playlist" else if (smart) "Edit smart playlist" else "Rename playlist") },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState())) {
                OutlinedTextField(name, { name = it.take(100) }, label = { Text("Name") }, singleLine = true)
                if (existing == null && allowSmart) Row(verticalAlignment = Alignment.CenterVertically) {
                    Text("Smart playlist", Modifier.weight(1f))
                    Switch(smart, { smart = it })
                }
                if (smart) {
                    OutlinedTextField(artist, { artist = it.take(100) }, label = { Text("Artist contains") }, singleLine = true)
                    OutlinedTextField(genre, { genre = it.take(100) }, label = { Text("Genre contains") }, singleLine = true)
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Checkbox(favorites, { favorites = it }); Text("Favorites only")
                    }
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Checkbox(neverPlayed, { neverPlayed = it }); Text("Never played only")
                    }
                    Text("Songs must match every enabled rule.", style = MaterialTheme.typography.bodySmall)
                }
            }
        },
        confirmButton = {
            TextButton(enabled = name.isNotBlank(), onClick = {
                val rules = if (smart) SmartRules(artist.trim(), genre.trim(), favorites, neverPlayed) else null
                if (save(name, rules)) dismiss()
            }) { Text(if (existing == null) "Create" else "Save") }
        },
        dismissButton = { TextButton(onClick = dismiss) { Text("Cancel") } })
}
