"""Bindings for Still's TagLib bridge and the libmpv audio backend."""

import ctypes as c
import ctypes.util
import os
from pathlib import Path
import sys
import time

FREQUENCIES = (32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16000)
PRESETS = {
    "Flat": [0] * 10,
    "Bass Boost": [4, 4, 3, 1, 0, 0, 0, 0, 0, 0],
    "Vocal": [-2, -2, -1, 0, 1, 3, 3, 2, 0, 0],
    "Treble Boost": [0, 0, 0, 0, 0, 0, 1, 2, 3, 3],
    "V-shaped": [4, 3, 2, 0, -2, -2, 0, 2, 3, 4],
    "Softer highs": [0, 0, 0, 0, 0, 0, -1, -2, -3, -4],
}

REPO = Path(__file__).resolve().parents[2]
DLL_DIRECTORIES = {}


def load_library(name, candidates):
    directories = [
        os.environ.get("STILL_TAGS_DIR" if name == "stilltags" else "STILL_MPV_DIR"),
        Path(sys.executable).parent if os.name == "nt" else None,
        getattr(sys, "_MEIPASS", None),
        REPO / ".build" / "desktop-runtime",
    ]
    if os.name == "nt" and name == "mpv":
        directories.append(Path(os.environ.get("SystemDrive", "C:") + "/msys64/ucrt64/bin"))
    for directory in directories:
        if directory and Path(directory).is_dir():
            for candidate in candidates:
                path = Path(directory) / candidate
                if path.is_file():
                    if os.name == "nt":
                        directory = str(path.parent.resolve())
                        if directory not in DLL_DIRECTORIES:
                            DLL_DIRECTORIES[directory] = os.add_dll_directory(directory)
                    return c.CDLL(str(path.resolve()))
    path = ctypes.util.find_library(name)
    if path:
        return c.CDLL(path)
    raise RuntimeError(f"Could not find {name}. See the desktop installation notes.")


def bind(library, name, result, *parameters):
    function = getattr(library, name)
    function.restype = result
    function.argtypes = parameters
    return function


class Tags:
    def __init__(self):
        library = load_library("stilltags", ("stilltags.dll", "libstilltags.so", "libstilltags.dylib"))
        self.tag_receiver = c.CFUNCTYPE(None, c.c_char_p, c.c_char_p)
        self.art_receiver = c.CFUNCTYPE(None, c.c_void_p, c.c_size_t)
        self.read = bind(library, "desktop_read_tags", c.c_int, c.c_char_p, self.tag_receiver)
        self.cover = bind(library, "desktop_read_cover", None, c.c_char_p, self.art_receiver)
        self.write = bind(library, "desktop_write_tags", c.c_int, c.c_char_p, c.c_size_t,
                          c.POINTER(c.c_char_p), c.POINTER(c.c_char_p))
        self.lyrics = bind(library, "still_write_lyrics", c.c_int, c.c_char_p, c.c_char_p,
                           c.c_char_p, c.c_char_p, c.c_size_t)
        self.artwork = bind(library, "still_write_artwork", c.c_int, c.c_char_p, c.c_char_p,
                            c.c_char_p, c.c_size_t, c.c_int)

    def read_tags(self, path):
        tags = {}

        def receive(key, value):
            tags[key.decode("ascii", "ignore").upper()] = value.decode("utf-8", "replace").strip()

        self.read(str(path).encode(), self.tag_receiver(receive))
        return tags

    def read_cover(self, path):
        covers = []
        self.cover(str(path).encode(), self.art_receiver(lambda data, size: covers.append(c.string_at(data, size))))
        return covers[0] if covers else None

    def write_tags(self, path, fields):
        array = c.c_char_p * len(fields)
        keys = array(*(key.encode() for key in fields))
        values = array(*(value.encode() for value in fields.values()))
        return self.write(str(path).encode(), len(fields), keys, values)

    def write_lyrics(self, path, text):
        error = c.create_string_buffer(512)
        if not self.lyrics(str(path).encode(), path.suffix[1:].lower().encode(),
                           None if text is None else text.encode(), error, len(error)):
            raise OSError(error.value.decode("utf-8", "replace"))

    def write_cover(self, path, image):
        return self.artwork(str(path).encode(), path.suffix[1:].lower().encode(), image,
                            len(image), image.startswith(b"\x89PNG\r\n\x1a\n"))


class Event(c.Structure):
    _fields_ = [("kind", c.c_int), ("error", c.c_int), ("reply", c.c_uint64), ("data", c.c_void_p)]


class EndFile(c.Structure):
    _fields_ = [("reason", c.c_int), ("error", c.c_int), ("entry", c.c_int64)]


class LogMessage(c.Structure):
    _fields_ = [("prefix", c.c_char_p), ("level", c.c_char_p), ("text", c.c_char_p)]


class Audio:
    START_FILE = 6
    END_FILE = 7
    FILE_LOADED = 8
    LOG_MESSAGE = 2

    def __init__(self, silent=False, scanning=False):
        library = load_library("mpv", ("libmpv-2.dll", "libmpv.so.2", "libmpv.so.1", "libmpv.2.dylib", "libmpv.dylib"))
        self.destroy = bind(library, "mpv_terminate_destroy", None, c.c_void_p)
        self.error_text = bind(library, "mpv_error_string", c.c_char_p, c.c_int)
        self.call = bind(library, "mpv_command", c.c_int, c.c_void_p, c.POINTER(c.c_char_p))
        self.read = bind(library, "mpv_get_property_string", c.c_void_p, c.c_void_p, c.c_char_p)
        self.release = bind(library, "mpv_free", None, c.c_void_p)
        self.write = bind(library, "mpv_set_property_string", c.c_int, c.c_void_p, c.c_char_p, c.c_char_p)
        self.wait = bind(library, "mpv_wait_event", c.POINTER(Event), c.c_void_p, c.c_double)
        self.handle = bind(library, "mpv_create", c.c_void_p)()
        if not self.handle:
            raise RuntimeError("The audio engine could not start.")
        try:
            option = bind(library, "mpv_set_option_string", c.c_int, c.c_void_p, c.c_char_p, c.c_char_p)
            options = {
                "config": "no", "terminal": "no", "idle": "yes", "video": "no",
                "autoload-files": "no", "access-references": "no", "ytdl": "no",
                "load-scripts": "no", "input-default-bindings": "no",
                "gapless-audio": "weak", "prefetch-playlist": "yes",
                "audio-fallback-to-null": "no", "volume-max": "100",
                "demuxer-lavf-o": "protocol_whitelist=%16%file,crypto,data",
            }
            if silent or scanning:
                options["ao"] = "null"
            if scanning:
                options["ao-null-untimed"] = "yes"
                options["gapless-audio"] = "no"
            for key, value in options.items():
                result = option(self.handle, key.encode(), value.encode())
                if result < 0:
                    raise RuntimeError(f"Audio option {key}: {self.error_text(result).decode()}")
            self.check(bind(library, "mpv_initialize", c.c_int, c.c_void_p)(self.handle))
            if scanning:
                self.check(bind(library, "mpv_request_log_messages", c.c_int, c.c_void_p, c.c_char_p)(
                    self.handle, b"error"))
        except Exception:
            self.close()
            raise

    def check(self, result):
        if result < 0:
            raise RuntimeError(self.error_text(result).decode("utf-8", "replace"))

    def close(self):
        if self.handle:
            self.destroy(self.handle)
            self.handle = None

    def get(self, name, fallback=""):
        item = self.read(self.handle, name.encode())
        if not item:
            return fallback
        try:
            return c.string_at(item).decode("utf-8", "replace")
        finally:
            self.release(item)

    def set(self, name, value):
        self.check(self.write(self.handle, name.encode(), str(value).encode()))

    def command(self, *args):
        items = (c.c_char_p * (len(args) + 1))(*(str(arg).encode() for arg in args))
        self.check(self.call(self.handle, items))

    def load(self, path, append=False):
        self.command("loadfile", Path(path).resolve(), "append" if append else "replace")
        index = int(self.get("playlist-count", 1)) - 1
        return int(self.get(f"playlist/{index}/id", 0))

    def event(self, timeout=0):
        data = self.wait(self.handle, timeout).contents
        if not data.kind:
            return None
        if data.kind == self.START_FILE:
            return data.kind, c.cast(data.data, c.POINTER(c.c_int64)).contents.value
        if data.kind == self.END_FILE:
            end = c.cast(data.data, c.POINTER(EndFile)).contents
            return data.kind, (end.entry, end.reason, end.error)
        if data.kind == self.LOG_MESSAGE:
            log = c.cast(data.data, c.POINTER(LogMessage)).contents
            return data.kind, (log.text or b"").decode("utf-8", "replace").strip()
        return data.kind, None

    def filters(self, settings, source_rate, channels):
        filters = []
        if settings["mono"]:
            if channels == 2:
                filters.append("pan=stereo|c0=0.5*c0+0.5*c1|c1=0.5*c0+0.5*c1")
            elif channels != 1:
                filters.extend(("aformat=channel_layouts=mono", "pan=stereo|c0=c0|c1=c0"))
        if settings["eq"]:
            gains = settings["gains"]
            preamp = -max(0, *gains) if settings["auto_preamp"] else settings["preamp"]
            if preamp:
                filters.append(f"volume={preamp}dB")
            for frequency, gain in zip(FREQUENCIES, gains):
                if gain and (not source_rate or frequency * 2 < source_rate):
                    filters.append(f"equalizer=f={frequency}:width_type=o:width=1:g={gain}")
        self.set("af", "lavfi=[" + ",".join(filters) + "]" if filters else "")

    def probe(self, path):
        self.set("pause", "yes")
        entry = self.load(path)
        deadline = time.monotonic() + 12
        while time.monotonic() < deadline:
            event = self.event(0.1)
            if event and event[0] == self.FILE_LOADED:
                fields = {
                    "_DURATION": "duration", "_CHANNELS": "audio-params/channel-count",
                    "_RATE": "audio-params/samplerate", "_BITRATE": "audio-bitrate",
                    "_CODEC": "audio-codec-name",
                }
                for key in ("title", "artist", "album", "album_artist", "genre", "composer", "date", "track", "disc", "lyrics"):
                    fields[key.upper().replace("_", "")] = "metadata/by-key/" + key
                raw = {key: self.get(prop) for key, prop in fields.items()}
                return {key: value for key, value in raw.items() if value}
            if event and event[0] == self.END_FILE and event[1][0] == entry:
                break
        raise OSError("The file contains no readable audio.")
