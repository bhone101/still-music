package com.stillmusic.player

import androidx.media3.common.C
import androidx.media3.common.audio.AudioProcessor
import androidx.media3.common.audio.AudioProcessingPipeline
import com.google.common.collect.ImmutableList
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import java.nio.ByteBuffer
import java.nio.ByteOrder

@RunWith(AudioHostTestRunner::class)
@Config(manifest = Config.NONE, sdk = [28])
@androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)
class AndroidParityTest {
    private fun song(id: String) = Song("content://music/$id", "Title", "A & B (feat. C)", "Album", "",
        10_000, "flac", sampleRate = 44100, bits = 16, size = 1000, genre = "Rock")

    @Test fun discoveryUsesLongTermHistoryAndRealImportOrder() {
        val now = System.currentTimeMillis()
        val old = song("old").copy(addedAt = now - 1_000, importOrder = 1)
        val recent = song("recent").copy(addedAt = now, importOrder = 2)
        val unseen = song("unseen").copy(addedAt = now, importOrder = 3)
        val library = Library(listOf(recent, unseen, old), setOf(old.id, recent.id))
        val history = mapOf(old.id to now - REPEAT_WINDOW_MS - 1, recent.id to now - 1)
        assertEquals(listOf(old), DiscoveryCollection.ForgottenFavorites.songs(library, history, now))
        assertEquals(listOf(unseen), DiscoveryCollection.NeverPlayed.songs(library, history, now))
        assertEquals(listOf(unseen, recent, old), DiscoveryCollection.RecentlyAdded.songs(library, history, now))
        assertTrue(SmartRules(artist = "b", genre = "ROCK", favoritesOnly = true).matches(old, library.favorites, history))
        assertFalse(SmartRules(neverPlayedOnly = true).matches(old, library.favorites, history))
    }

    @Test fun retainedHistoryMigratesBeyondTheRollingWindowAndFollowsMoves() {
        val context = RuntimeEnvironment.getApplication()
        val now = System.currentTimeMillis()
        val prefs = context.getSharedPreferences("still-listening-history", 0)
        prefs.edit().clear().putString("plays", """[{"id":"old","at":${now - REPEAT_WINDOW_MS - 1000}}]""").commit()
        val history = ListeningHistory(context)
        assertTrue(history.plays.value.isEmpty())
        assertTrue("old" in history.lastPlayed.value)
        history.repair(mapOf("old" to "new"))
        assertEquals(setOf("new"), ListeningHistory(context).lastPlayed.value.keys)
        prefs.edit().clear().commit()
    }

    @Test fun artistCreditsAndFileMovesAvoidAmbiguity() {
        val old = song("old")
        val new = song("new")
        assertEquals(listOf("a", "b", "c"), old.artistCredits.map { it.id })
        assertEquals(listOf("AC/DC", "Steely Dan"), old.copy(artist = "AC/DC; Steely Dan").artistCredits.map { it.name })
        assertEquals(mapOf(old.id to new.id), movedSongs(listOf(old), listOf(new)))
        assertTrue(movedSongs(listOf(old), listOf(new, song("copy"))).isEmpty())
    }

    @Test fun flatProcessingPreservesPcmAndMonoAveragesChannels() {
        fun process(settings: AudioEffects): List<Short> {
            val effects = EffectsProcessor()
            effects.settings = settings
            effects.configure(AudioProcessor.AudioFormat(44100, 2, C.ENCODING_PCM_16BIT))
            effects.flush()
            val input = ByteBuffer.allocateDirect(8).order(ByteOrder.nativeOrder())
            listOf(12000, -4000, 500, 2000).forEach { input.putShort(it.toShort()) }
            input.flip()
            effects.queueInput(input)
            val output = effects.output
            return List(4) { output.short }
        }
        val flat = listOf<Short>(12000, -4000, 500, 2000)
        assertEquals(flat, process(AudioEffects()))
        assertEquals(flat, process(AudioEffects(enabled = true)))
        assertEquals(listOf<Short>(4000, 4000, 1250, 1250), process(AudioEffects(mono = true)))
        assertEquals(-6f, AudioEffects(enabled = true, bands = eqPresets.getValue("Bass Boost")).gain(44100))
    }

    @Test fun audioPipelineCanPollBeforeTheFirstPcmPacket() {
        val pipeline = AudioProcessingPipeline(ImmutableList.of(EffectsProcessor()))
        pipeline.configure(AudioProcessor.AudioFormat(44100, 2, C.ENCODING_PCM_16BIT))
        pipeline.flush()

        // DefaultAudioSink polls for output before passing in the first decoded PCM buffer.
        assertFalse(pipeline.output.hasRemaining())

        val pcm = ByteBuffer.allocateDirect(4).order(ByteOrder.nativeOrder())
        pcm.putShort(2000).putShort(-1000).flip()
        pipeline.queueInput(pcm)
        val output = pipeline.output
        assertEquals(2000, output.short.toInt())
        assertEquals(-1000, output.short.toInt())
        assertFalse(pipeline.output.hasRemaining())
    }

    @Test fun waveHeadersCoverBothConventionalAndLargeStreams() {
        val small = waveHeader(2, 44100, 100, 400)
        assertEquals("RIFF", String(small.copyOfRange(0, 4)))
        assertEquals(400, ByteBuffer.wrap(small).order(ByteOrder.LITTLE_ENDIAN).getInt(40))
        val large = 8_000_000_000L
        val header = waveHeader(2, 44100, large / 4, large)
        assertEquals("RF64", String(header.copyOfRange(0, 4)))
        assertEquals(large, ByteBuffer.wrap(header).order(ByteOrder.LITTLE_ENDIAN).getLong(28))
    }
}
