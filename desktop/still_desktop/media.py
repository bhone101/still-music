"""Connect Still to Windows media controls or the Linux desktop's MPRIS service."""

from contextlib import suppress
from datetime import timedelta
import sys

from PySide6.QtCore import QObject, Qt, Signal


def media_controls(window):
    try:
        if sys.platform == "win32":
            from winrt.runtime import STA, init_apartment, uninit_apartment
            init_apartment(STA)
            try:
                return WindowsMedia(window, uninit_apartment)
            except Exception:
                uninit_apartment()
                raise
        if sys.platform.startswith("linux"):
            from .mpris import LinuxMedia
            return LinuxMedia(window)
    except (ImportError, OSError, RuntimeError):
        pass
    return None


class WindowsMedia(QObject):
    command = Signal(str)
    position_requested = Signal(float)

    def __init__(self, window, uninit_apartment):
        from winrt.windows.media import MediaPlaybackStatus, MediaPlaybackType, SystemMediaTransportControlsTimelineProperties
        from winrt.windows.media.playback import MediaPlayer

        super().__init__(window)
        self.window = window
        self.uninit_apartment = uninit_apartment
        self.player = window.player
        self.session = MediaPlayer()
        self.session.command_manager.is_enabled = False
        self.controls = self.session.system_media_transport_controls
        self.controls.is_enabled = True
        self.controls.is_play_enabled = True
        self.controls.is_pause_enabled = True
        self.controls.is_previous_enabled = True
        self.controls.is_next_enabled = True
        self.status = MediaPlaybackStatus
        self.music = MediaPlaybackType.MUSIC
        self.timeline_type = SystemMediaTransportControlsTimelineProperties
        self.path = None
        self.last_tick = -1
        self.button_token = self.controls.add_button_pressed(
            lambda _, args: self.command.emit(args.button.name.lower()))
        self.position_token = self.controls.add_playback_position_change_requested(
            lambda _, args: self.position_requested.emit(args.requested_playback_position.total_seconds()))
        self.command.connect(self.on_command, Qt.ConnectionType.QueuedConnection)
        self.position_requested.connect(self.player.seek, Qt.ConnectionType.QueuedConnection)
        self.player.changed.connect(self.update)
        self.player.clock.connect(self.update_timeline)
        self.update()

    def on_command(self, command):
        if command == "play" and not self.player.playing:
            self.window.toggle_play()
        elif command == "pause":
            self.player.pause()
        elif command == "next":
            self.player.next()
        elif command == "previous":
            self.player.previous()
        elif command == "stop":
            self.player.stop()

    def update(self):
        with suppress(OSError, RuntimeError):
            track = self.player.track
            self.controls.playback_status = (
                self.status.PLAYING if self.player.playing else self.status.PAUSED if track else self.status.STOPPED)
            path = track["path"] if track else None
            if self.path != path:
                self.path = path
                display = self.controls.display_updater
                display.clear_all()
                if track:
                    display.type = self.music
                    display.music_properties.title = track["title"]
                    display.music_properties.artist = track["artist"]
                    display.music_properties.album_title = track["album"]
                display.update()
            self.last_tick = -1
            self.update_timeline(self.player.position)

    def update_timeline(self, position):
        track = self.player.track
        if not track or int(position) == self.last_tick:
            return
        self.last_tick = int(position)
        with suppress(OSError, RuntimeError):
            timeline = self.timeline_type()
            timeline.end_time = timedelta(seconds=track["duration"])
            timeline.max_seek_time = timeline.end_time
            timeline.position = timedelta(seconds=position)
            self.controls.update_timeline_properties(timeline)

    def close(self):
        with suppress(OSError, RuntimeError):
            self.controls.remove_button_pressed(self.button_token)
            self.controls.remove_playback_position_change_requested(self.position_token)
            self.controls.is_enabled = False
            self.session.close()
        self.uninit_apartment()
