"""MPRIS service for Linux media keys, applets and system playback controls."""

import hashlib
from pathlib import Path

from PySide6.QtCore import ClassInfo, QMetaType, QObject, Property, Signal, Slot
from PySide6.QtDBus import QDBusAbstractAdaptor, QDBusArgument, QDBusConnection, QDBusMessage, QDBusObjectPath

from .library import artists

OBJECT = "/org/mpris/MediaPlayer2"
SERVICE = "org.mpris.MediaPlayer2.StillMusic"
PLAYER_INTERFACE = "org.mpris.MediaPlayer2.Player"


def string_array(items):
    argument = QDBusArgument()
    argument.beginArray(QMetaType.Type.QString.value)
    for item in items:
        argument << item
    argument.endArray()
    return argument


@ClassInfo(**{"D-Bus Interface": "org.mpris.MediaPlayer2"})
class Root(QDBusAbstractAdaptor):
    def __init__(self, parent, window):
        super().__init__(parent)
        self.window = window

    @Slot()
    def Raise(self):
        self.window.show()
        self.window.raise_()
        self.window.activateWindow()

    @Slot()
    def Quit(self):
        self.window.close()

    CanQuit = Property(bool, lambda _: True, constant=True)
    CanRaise = Property(bool, lambda _: True, constant=True)
    HasTrackList = Property(bool, lambda _: False, constant=True)
    Identity = Property(str, lambda _: "Still Music", constant=True)
    DesktopEntry = Property(str, lambda _: "com.still.musicplayer", constant=True)
    SupportedUriSchemes = Property("QStringList", lambda _: ["file"], constant=True)
    SupportedMimeTypes = Property("QStringList", lambda _: [
        "audio/flac", "audio/mpeg", "audio/mp4", "audio/ogg", "audio/x-wav", "audio/aac"], constant=True)


@ClassInfo(**{"D-Bus Interface": PLAYER_INTERFACE})
class PlayerAdaptor(QDBusAbstractAdaptor):
    Seeked = Signal("qlonglong")

    def __init__(self, parent, window):
        super().__init__(parent)
        self.window = window
        self.player = window.player

    @Slot()
    def Next(self):
        self.player.next()

    @Slot()
    def Previous(self):
        self.player.previous()

    @Slot()
    def Pause(self):
        self.player.pause()

    @Slot()
    def PlayPause(self):
        self.window.toggle_play()

    @Slot()
    def Stop(self):
        self.player.stop()

    @Slot()
    def Play(self):
        if not self.player.playing:
            self.window.toggle_play()

    @Slot("qlonglong")
    def Seek(self, position):
        self.player.seek(self.player.position + position / 1_000_000)

    @Slot(QDBusObjectPath, "qlonglong")
    def SetPosition(self, track_id, position):
        if track_id.path() == self.track_id():
            self.player.seek(position / 1_000_000)

    @Slot(str)
    def OpenUri(self, uri):
        from PySide6.QtCore import QUrl
        url = QUrl(uri)
        if url.isLocalFile() and not url.host():
            self.window.import_paths([url.toLocalFile()])

    def track_id(self):
        if not self.player.track:
            return OBJECT + "/TrackList/NoTrack"
        seed = self.player.entry or self.player.track["path"]
        return OBJECT + "/Track/" + hashlib.sha256(seed.encode()).hexdigest()

    def metadata(self):
        track = self.player.track
        if not track:
            return {}
        return {
            "mpris:trackid": QDBusObjectPath(self.track_id()),
            "mpris:length": round(track["duration"] * 1_000_000),
            "xesam:url": Path(track["path"]).as_uri(),
            "xesam:title": track["title"],
            "xesam:artist": string_array(artists(track["artist"])),
            "xesam:album": track["album"],
        }

    def set_loop_status(self, value):
        if value in ("Track", "None") and (value == "Track") != self.player.queue.repeat:
            self.window.repeat()

    def set_shuffle(self, value):
        if value != self.player.queue.shuffled:
            self.window.shuffle()

    def set_volume(self, value):
        self.window.set_setting("volume", round(max(0, min(1, value)) * 100))

    PlaybackStatus = Property(str, lambda self: "Playing" if self.player.playing else
                              "Paused" if self.player.track else "Stopped")
    LoopStatus = Property(str, lambda self: "Track" if self.player.queue.repeat else "None", set_loop_status)
    Shuffle = Property(bool, lambda self: self.player.queue.shuffled, set_shuffle)
    Position = Property("qlonglong", lambda self: round(self.player.position * 1_000_000))
    Volume = Property(float, lambda self: self.window.library.settings["volume"] / 100, set_volume)
    Metadata = Property("QVariantMap", metadata)
    Rate = Property(float, lambda _: 1.0, constant=True)
    MinimumRate = Property(float, lambda _: 1.0, constant=True)
    MaximumRate = Property(float, lambda _: 1.0, constant=True)
    CanGoNext = Property(bool, lambda self: bool(self.player.queue.upcoming))
    CanGoPrevious = Property(bool, lambda self: self.player.track is not None)
    CanPlay = Property(bool, lambda self: bool(self.window.library.tracks))
    CanPause = Property(bool, lambda self: self.player.track is not None)
    CanSeek = Property(bool, lambda self: self.player.track is not None)
    CanControl = Property(bool, lambda _: True, constant=True)


class LinuxMedia(QObject):
    def __init__(self, window):
        super().__init__(window)
        self.bus = QDBusConnection.sessionBus()
        self.root = Root(self, window)
        self.player = PlayerAdaptor(self, window)
        window.player.seeked.connect(lambda position: self.player.Seeked.emit(round(position * 1_000_000)))
        self.registered = self.bus.isConnected() and self.bus.registerService(SERVICE)
        if self.registered:
            self.bus.registerObject(OBJECT, self, QDBusConnection.RegisterOption.ExportAdaptors)

    def update(self):
        if self.registered:
            properties = (
                "PlaybackStatus", "LoopStatus", "Shuffle", "Volume", "Metadata",
                "CanGoNext", "CanGoPrevious", "CanPlay", "CanPause", "CanSeek",
            )
            changes = QDBusMessage.createSignal(OBJECT, "org.freedesktop.DBus.Properties", "PropertiesChanged")
            changes.setArguments([PLAYER_INTERFACE, {name: getattr(self.player, name) for name in properties}, string_array([])])
            self.bus.send(changes)

    def close(self):
        if self.registered:
            self.bus.unregisterObject(OBJECT)
            self.bus.unregisterService(SERVICE)
