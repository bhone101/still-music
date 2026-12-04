"""Translates libmpv events into the queue and playback state used by Still."""

from contextlib import suppress
from pathlib import Path
import time

from PySide6.QtCore import QObject, QTimer, Signal

from .native import Audio


class Player(QObject):
    changed = Signal()
    clock = Signal(float)
    problem = Signal(str)
    listened = Signal()
    checkpoint = Signal()
    seeked = Signal(float)
    queue_changed = Signal()

    def __init__(self, library, audio=None, parent=None):
        super().__init__(parent)
        self.library = library
        self.audio = audio
        self.loaded = False
        self.loading = False
        self.playing = False
        self.last_position = None
        self.heard = 0
        self.qualified = False
        self.pending_seek = 0
        self.sleep_until = None
        self.entry = None
        self.next_entry = None
        self.active_id = None
        self.queued_id = None
        self.last_checkpoint = time.monotonic()
        self.shared_fallback = False
        self.timer = QTimer(self, interval=100)
        self.timer.timeout.connect(self.tick)
        self.timer.start()

    @property
    def track(self):
        return self.library.tracks.get(self.library.current)

    @property
    def queue(self):
        return self.library.queue

    @property
    def position(self):
        return self.library.position

    def start(self, index, position=0, autoplay=True, continuing=False):
        if not 0 <= index < len(self.queue.entries):
            return
        self.queue.index = index
        entry = self.queue.current
        self.select(entry[1], entry[0], position, autoplay, continuing)

    def select(self, path, entry=None, position=0, autoplay=True, continuing=False, shared=False):
        self.entry = entry
        self.shared_fallback = shared
        self.library.current = path
        self.library.position = position
        self.pending_seek = position
        self.loaded = False
        self.loading = False
        self.last_position = None
        if not continuing:
            self.heard, self.qualified = 0, False
        self.active_id = self.queued_id = None
        self.next_entry = None
        track = self.track
        if not track or not autoplay:
            self.playing = False
            self.changed.emit()
            return
        try:
            if self.audio is None:
                self.audio = Audio()
            self.audio.command("stop")
            self.audio.set("pause", "no")
            self.apply_audio(track)
            if not Path(path).is_file():
                raise OSError("This song’s file is unavailable.")
            self.active_id = self.audio.load(path)
            self.loading = True
            self.playing = True
        except (OSError, RuntimeError, ValueError) as error:
            self.loading = self.playing = False
            self.problem.emit(str(error))
        self.changed.emit()
        self.checkpoint.emit()

    def apply_audio(self, track=None):
        if self.audio:
            track = track or self.track or {}
            settings = self.library.settings
            self.audio.set("volume", settings["volume"])
            match_rate = settings["match_rate"] and not self.shared_fallback
            self.audio.set("audio-exclusive", "yes" if match_rate else "no")
            rate = track.get("rate", 0)
            self.audio.set("audio-samplerate", rate if match_rate else 0)
            self.audio.filters(settings, rate, track.get("channels", 0))
            self.audio.set("loop-file", "inf" if self.queue.repeat else "no")

    def schedule(self):
        if self.audio is None or not self.loaded:
            return
        try:
            index = int(self.audio.get("playlist-playing-pos", -1))
            if index < 0 or int(self.audio.get(f"playlist/{index}/id", 0)) != self.active_id:
                return
            upcoming = self.queue.upcoming[0] if self.queue.upcoming else None
            if upcoming:
                track = self.track or {}
                following = self.library.tracks.get(upcoming[1], {})
                if (not Path(upcoming[1]).is_file()
                        or (self.library.settings["match_rate"] and track.get("rate") != following.get("rate"))
                        or (self.library.settings["mono"] and track.get("channels") != following.get("channels"))
                        or (self.library.settings["eq"] and track.get("rate") != following.get("rate"))):
                    upcoming = None
            if self.queue.repeat:
                upcoming = None
            self.audio.set("loop-file", "inf" if self.queue.repeat else "no")
            if self.next_entry == upcoming:
                return
            self.audio.command("playlist-clear")
            self.next_entry, self.queued_id = upcoming, None
            if upcoming:
                self.queued_id = self.audio.load(upcoming[1], append=True)
        except (OSError, RuntimeError, ValueError) as error:
            self.problem.emit(str(error))

    def consume(self):
        while self.audio and (event := self.audio.event()):
            kind, data = event
            if kind == Audio.START_FILE and self.queued_id is not None and data == self.queued_id:
                entry = self.next_entry
                if entry not in self.queue.entries:
                    self.stop()
                    continue
                self.queue.index = self.queue.entries.index(entry)
                self.entry = entry[0]
                self.library.current = entry[1]
                self.library.position = self.pending_seek = 0
                self.active_id, self.queued_id = self.queued_id, None
                self.next_entry = None
                self.loaded = False
                self.loading = True
                self.last_position = None
                self.heard, self.qualified = 0, False
                self.changed.emit()
                self.queue_changed.emit()
                self.checkpoint.emit()
            elif kind == Audio.FILE_LOADED and self.loading:
                self.loading = False
                self.loaded = True
                if self.pending_seek:
                    self.seek(self.pending_seek)
                self.schedule()
            elif kind == Audio.END_FILE:
                entry, reason, error = data
                if entry != self.active_id or reason in (2, 3):
                    continue
                if reason == 0 and self.queued_id is not None:
                    self.loaded = False
                    continue
                self.loaded = self.playing = self.loading = False
                self.last_position = None
                if reason == 0 and self.queue.upcoming:
                    self.start(self.queue.index + 1)
                else:
                    if reason == 0:
                        self.library.position = 0
                    if reason == 4:
                        if self.library.settings["match_rate"] and not self.shared_fallback:
                            self.select(self.library.current, self.entry, self.position, continuing=True, shared=True)
                            self.problem.emit("The output device rejected the requested rate. Playback is using shared output.")
                            continue
                        self.problem.emit(self.audio.error_text(error).decode("utf-8", "replace"))
                    self.changed.emit()
                    self.checkpoint.emit()

    def tick(self):
        self.consume()
        now = time.monotonic()
        if self.sleep_until and now >= self.sleep_until:
            self.sleep_until = None
            self.pause()
            self.changed.emit()
        if self.loaded:
            raw = self.audio.get("time-pos")
            if raw:
                position = float(raw)
                if self.playing and self.last_position is not None and not self.qualified:
                    elapsed = position - self.last_position
                    if 0 < elapsed < 0.75:
                        self.heard += elapsed
                    if self.track and self.heard >= min(30, self.track["duration"] / 2):
                        self.qualified = True
                        self.library.listened(self.library.current)
                        self.listened.emit()
                self.last_position = position
                self.library.position = position
                self.clock.emit(position)
        if self.playing and now - self.last_checkpoint >= 10:
            self.last_checkpoint = now
            self.checkpoint.emit()

    def pause(self):
        if self.audio and (self.loaded or self.loading):
            self.audio.set("pause", "yes")
        self.playing = False
        self.last_position = None
        self.changed.emit()
        self.checkpoint.emit()

    def toggle(self):
        if self.playing:
            self.pause()
        elif self.loaded or self.loading:
            self.audio.set("pause", "no")
            self.playing = True
            self.changed.emit()
        elif self.track:
            self.select(self.library.current, self.queue.current[0] if self.queue.current else None,
                        self.position, continuing=True)
        elif self.queue.current:
            self.start(self.queue.index)

    def stop(self):
        if self.audio:
            with suppress(RuntimeError):
                self.audio.command("stop")
        self.active_id = self.queued_id = self.next_entry = None
        self.loaded = self.playing = self.loading = False
        self.changed.emit()

    def release_source(self):
        self.stop()
        if self.audio:
            self.audio.close()
            self.audio = None

    def next(self):
        if self.queue.upcoming:
            self.start(self.queue.index + 1)

    def previous(self):
        if self.position > 3 or self.queue.index == 0:
            self.seek(0)
        elif self.queue.entries:
            self.start(self.queue.index - 1)

    def seek(self, seconds):
        if not self.track:
            return
        seconds = min(max(0, seconds), self.track["duration"])
        if self.loaded:
            self.audio.command("seek", seconds, "absolute+exact")
        self.library.position = seconds
        self.pending_seek = seconds
        self.last_position = None
        self.clock.emit(seconds)
        self.seeked.emit(seconds)

    def close(self):
        self.timer.stop()
        if self.audio:
            self.audio.close()
            self.audio = None
