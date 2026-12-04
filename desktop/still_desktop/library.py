"""Library, playlists, queue, lyrics and local file operations."""

import collections
from contextlib import suppress
from dataclasses import dataclass
import json
import os
from pathlib import Path
import re
import shutil
import stat
import tempfile
import time
import uuid

CODECS = {
    ".flac": "FLAC", ".alac": "ALAC", ".m4a": "AAC", ".mp4": "AAC",
    ".aac": "AAC", ".wav": "WAV", ".wave": "WAV", ".aif": "AIFF", ".aiff": "AIFF",
    ".aifc": "AIFF", ".caf": "CAF", ".mp3": "MP3", ".opus": "Opus",
    ".ogg": "Ogg", ".oga": "Ogg", ".ape": "APE", ".wv": "WavPack",
}
WRITABLE = {".flac", ".mp3", ".m4a", ".mp4"}
GROUP_SECTIONS = ("Albums", "Artists", "Genres", "Composers", "Folders")
DISCOVERY = ("On Repeat", "Forgotten Favorites", "Never Played", "Recently Added")
FIELDS = {
    "TITLE": "Title", "ARTIST": "Artist", "ALBUM": "Album", "ALBUMARTIST": "Album Artist",
    "GENRE": "Genre", "COMPOSER": "Composer", "DATE": "Year", "TRACKNUMBER": "Track Number",
    "DISCNUMBER": "Disc Number", "COMMENT": "Comment",
}
DEFAULTS = {
    "theme": "system", "size": 100, "match_rate": True, "mono": False,
    "eq": False, "gains": [0] * 10, "auto_preamp": True, "preamp": 0,
    "smooth": True, "online_lyrics": False, "embed_covers": False, "volume": 100,
}
MONTH = 30 * 86400


def time_label(seconds):
    minutes, seconds = divmod(int(max(0, seconds)), 60)
    return f"{minutes}:{seconds:02d}"


def song_count(number):
    return f"{number} song" + ("s" if number != 1 else "")


def signature(path):
    item = Path(path).stat()
    return [item.st_size, item.st_mtime_ns, item.st_ctime_ns, item.st_ino]


def save_json(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = None
    try:
        with tempfile.NamedTemporaryFile(mode="w", dir=path.parent, encoding="utf-8", delete=False) as handle:
            temporary = Path(handle.name)
            json.dump(data, handle, ensure_ascii=False, separators=(",", ":"))
        os.replace(temporary, path)
    finally:
        if temporary is not None:
            temporary.unlink(missing_ok=True)


def atomic_edit(path, editor):
    path = Path(path)
    old = signature(path)
    if not path.stat().st_mode & stat.S_IWUSR:
        raise OSError("This file is read-only.")
    descriptor, name = tempfile.mkstemp(dir=path.parent, prefix=".still-", suffix=path.suffix)
    os.close(descriptor)
    copy = Path(name)
    try:
        shutil.copy2(path, copy)
        if editor(copy) is False:
            raise OSError("The metadata library could not save this file.")
        if signature(path) != old:
            raise OSError("The original file changed during the edit.")
        os.replace(copy, path)
    finally:
        copy.unlink(missing_ok=True)


def artists(raw):
    parts = re.split(r"[;\n\x00]", raw)
    if len(parts) == 1:
        credit = re.sub(r"\s+[\[(]\s*(?:feat(?:uring)?\.?|ft\.?)\s+(.+)[\])]\s*$", r" feat. \1", raw, flags=re.I)
        parts = re.split(r"\s*,\s*|\s+(?:&|/|and|feat(?:uring)?\.?|ft\.?)\s+", credit, flags=re.I)
    return unique_names(parts, "Unknown artist")


def unique_names(parts, fallback):
    names = {}
    for part in parts:
        item = " ".join(part.split())
        if item:
            names.setdefault(item.casefold(), item)
    return list(names.values()) or [fallback]


def tag_number(value, fallback=0):
    try:
        return int(value.split("/")[0])
    except (ValueError, AttributeError):
        return fallback


def read_track(path, tags, fallback_reader=None):
    path = Path(path).resolve()
    if path.suffix.lower() not in CODECS or not path.is_file():
        raise OSError("Unsupported or unavailable audio file.")
    metadata = tags.read_tags(path)
    if not float(metadata.get("_DURATION", 0)) and fallback_reader:
        metadata = fallback_reader(path) | metadata
    duration = float(metadata.get("_DURATION", 0))
    if duration <= 0:
        raise OSError("The file has no readable audio duration.")
    codec = metadata.get("_CODEC", CODECS[path.suffix.lower()])
    if codec.lower().startswith("pcm"):
        codec = CODECS[path.suffix.lower()]
    return {
        "path": str(path), "title": metadata.get("TITLE") or path.stem,
        "artist": metadata.get("ARTIST") or "Unknown artist", "album": metadata.get("ALBUM", ""),
        "albumartist": metadata.get("ALBUMARTIST", ""), "genre": metadata.get("GENRE", ""),
        "composer": metadata.get("COMPOSER", ""), "track": tag_number(metadata.get("TRACKNUMBER")),
        "disc": tag_number(metadata.get("DISCNUMBER"), 1),
        "tags": {key: metadata[key] for key in FIELDS if metadata.get(key)},
        "duration": duration, "codec": codec.upper() if codec in ("alac", "aac", "flac") else codec,
        "rate": int(float(metadata.get("_RATE", 0))), "channels": int(float(metadata.get("_CHANNELS", 0))),
        "bitrate": int(float(metadata.get("_BITRATE", 0))), "depth": int(float(metadata.get("_DEPTH", 0))),
        "signature": signature(path),
    }


def discover(paths):
    files = {}
    for path in map(Path, paths):
        if path.is_dir():
            for directory, subdirs, names in os.walk(path, followlinks=False):
                subdirs[:] = sorted(name for name in subdirs if not name.startswith("."))
                for name in sorted(names):
                    if not name.startswith(".") and Path(name).suffix.lower() in CODECS:
                        file = Path(directory, name).resolve()
                        files[os.path.normcase(str(file))] = file
        elif path.suffix.lower() in CODECS:
            file = path.resolve()
            files[os.path.normcase(str(file))] = file
    return list(files.values())


def album_key(track):
    return (track["album"].casefold(), (track["albumartist"] or track["artist"]).casefold())


@dataclass
class Group:
    key: str
    title: str
    subtitle: str
    paths: list


def groups(tracks, section):
    result = {}
    for track in tracks:
        path = Path(track["path"])
        if section == "Albums":
            labels = [(repr(album_key(track)), track["album"] or "Unknown album", track["albumartist"] or track["artist"])]
        elif section == "Artists":
            labels = [(name.casefold(), name, "") for name in artists(track["artist"])]
        elif section == "Folders":
            labels = [(str(path.parent), path.parent.name or str(path.parent), str(path.parent.parent))]
        else:
            field = "genre" if section == "Genres" else "composer"
            raw = track[field]
            if field == "genre":
                raw = re.sub(r"\br\s*&\s*b\b", "R\x00B", raw, flags=re.I)
            names = unique_names(re.split(r"[;/&]", raw), "Unknown " + field)
            names = [name.replace("R\x00B", "R&B") for name in names]
            if field == "genre":
                canon = {"pop": "Pop", "пon": "Pop", "поп": "Pop",
                         "hip-hop": "Hip-Hop", "hip hop": "Hip-Hop", "hiphop": "Hip-Hop"}
                names = list(dict.fromkeys(canon.get(name.casefold(), name) for name in names))
            labels = [(name.casefold(), name, "") for name in names]
        for key, title, subtitle in labels:
            if key not in result:
                result[key] = Group(key, title, subtitle, [])
            result[key].paths.append(track["path"])
    return result


class Queue:
    def __init__(self, saved=None):
        saved = saved or {}
        self.entries = [tuple(entry) for entry in saved.get("entries", []) if isinstance(entry, list) and len(entry) == 2]
        self.index = min(max(0, int(saved.get("index", 0))), max(0, len(self.entries) - 1))
        self.shuffled = bool(saved.get("shuffled"))
        self.order = saved.get("order") or [entry[0] for entry in self.entries]
        self.repeat = bool(saved.get("repeat"))

    def encode(self):
        return dict(entries=self.entries, index=self.index, shuffled=self.shuffled, order=self.order, repeat=self.repeat)

    @staticmethod
    def entry(path):
        return uuid.uuid4().hex, path

    @property
    def current(self):
        return self.entries[self.index] if self.entries else None

    @property
    def upcoming(self):
        return self.entries[self.index + 1:] if self.entries else []

    def reset(self, paths, at):
        self.entries = [self.entry(path) for path in paths]
        self.index = paths.index(at)
        self.order = [entry[0] for entry in self.entries]
        if self.shuffled:
            selected = self.entries.pop(self.index)
            self.entries = [selected] + self.entries
            self.index = 0
            self.shuffle_tail()

    def add(self, paths, next_up, active_path=None):
        if not self.entries and active_path:
            self.reset([active_path], active_path)
        entries = [self.entry(path) for path in paths]
        offset = min(self.index + 1, len(self.entries)) if next_up else len(self.entries)
        original_at = self.order.index(self.current[0]) + 1 if self.current and next_up else len(self.order)
        self.entries[offset:offset] = entries
        self.order[original_at:original_at] = [entry[0] for entry in entries]

    def shuffle_tail(self):
        import random
        tail = self.upcoming
        if self.shuffled:
            random.shuffle(tail)
        else:
            order = {key: index for index, key in enumerate(self.order)}
            tail.sort(key=lambda entry: order.get(entry[0], len(order)))
        self.entries[self.index + 1:] = tail

    def move(self, entry_id, offset):
        index = next((i for i, entry in enumerate(self.entries) if entry[0] == entry_id), -1)
        target = index + offset
        if index > self.index and self.index < target < len(self.entries):
            self.entries[index], self.entries[target] = self.entries[target], self.entries[index]
            if not self.shuffled:
                self.order = [entry[0] for entry in self.entries]

    def remove(self, predicate):
        index = self.index - sum(predicate(e) for e in self.entries[:self.index])
        self.entries = [entry for entry in self.entries if not predicate(entry)]
        self.index = min(index, max(0, len(self.entries) - 1))
        ids = {entry[0] for entry in self.entries}
        self.order = [key for key in self.order if key in ids]


class Library:
    def __init__(self, path):
        self.path = Path(path)
        data = {}
        if self.path.is_file():
            data = json.loads(self.path.read_text(encoding="utf-8"))
            if not isinstance(data, dict) or data.get("version") != 1:
                raise ValueError("This file is not a Still desktop library.")
        self.tracks = data.get("tracks", {})
        self.settings = DEFAULTS | data.get("settings", {})
        self.sorts = data.get("sorts", {})
        self.roots = data.get("roots", [])
        self.favorites = set(data.get("favorites", []))
        self.playlists = data.get("playlists", {})
        self.listens = data.get("listens", {})
        self.last = data.get("last", {})
        self.lyrics = data.get("lyrics", {})
        self.covers = data.get("covers", {})
        self.health = data.get("health", {})
        self.queue = Queue(data.get("queue"))
        self.position = data.get("position", 0)
        self.current = data.get("current")

    def save(self):
        save_json(self.path, {
            "version": 1, "tracks": self.tracks, "settings": self.settings, "roots": self.roots,
            "sorts": self.sorts,
            "favorites": sorted(self.favorites), "playlists": self.playlists, "listens": self.listens,
            "last": self.last, "lyrics": self.lyrics, "covers": self.covers, "health": self.health,
            "queue": self.queue.encode(), "position": self.position, "current": self.current,
        })

    def section(self, name):
        now = time.time()
        if name == "Favorites":
            return [path for path in self.tracks if path in self.favorites]
        if name == "Recently Added":
            return list(reversed(self.tracks))[:50]
        if name == "Never Played":
            return [path for path in self.tracks if path not in self.last]
        if name == "Forgotten Favorites":
            paths = [path for path in self.section("Favorites") if now - self.last.get(path, 0) >= MONTH]
            return sorted(paths, key=lambda path: self.last.get(path, 0))
        if name == "On Repeat":
            ranked = []
            for path, values in self.listens.items():
                recent = [value for value in values if now - value <= MONTH]
                if path in self.tracks and recent:
                    ranked.append((len(recent), recent[-1], path))
            return [entry[2] for entry in sorted(ranked, reverse=True)[:30]]
        if name in self.playlists:
            playlist = self.playlists[name]
            rules = playlist.get("rules")
            if rules is None:
                return [path for path in playlist["paths"] if path in self.tracks]
            return [
                path for path, track in self.tracks.items()
                if rules["artist"].casefold() in track["artist"].casefold()
                and rules["genre"].casefold() in track["genre"].casefold()
                and (not rules["favorites"] or path in self.favorites)
                and (not rules["never"] or path not in self.last)
            ]
        return list(self.tracks)

    def listened(self, path):
        now = time.time()
        self.last[path] = now
        self.listens = {key: kept for key, values in self.listens.items()
                        if (kept := [value for value in values if now - value <= MONTH])}
        self.listens.setdefault(path, []).append(now)

    def remove(self, path):
        for values in (self.tracks, self.last, self.listens, self.lyrics, self.health):
            values.pop(path, None)
        self.favorites.discard(path)
        self.queue.remove(lambda entry: entry[1] == path)
        for playlist in self.playlists.values():
            playlist["paths"] = [item for item in playlist["paths"] if item != path]

    def add_tracks(self, tracks):
        def match(track):
            return (track["title"].casefold(), track["artist"].casefold(), track["album"].casefold(),
                    round(track["duration"], 1), track["signature"][0])

        incoming = collections.defaultdict(list)
        missing = collections.defaultdict(list)
        for track in tracks:
            if track["path"] not in self.tracks:
                incoming[match(track)].append(track["path"])
        if incoming:
            for path, track in self.tracks.items():
                if not Path(path).is_file():
                    missing[match(track)].append(path)
            for key, new in incoming.items():
                old = missing[key]
                if len(old) == len(new) == 1:
                    self.relocate(old[0], new[0])
        for track in tracks:
            self.tracks[track["path"]] = track

    def relocate(self, old, new):
        for values in (self.tracks, self.last, self.listens, self.lyrics, self.health):
            if old in values:
                values[new] = values.pop(old)
        if old in self.favorites:
            self.favorites.remove(old)
            self.favorites.add(new)
        for playlist in self.playlists.values():
            playlist["paths"] = [new if path == old else path for path in playlist["paths"]]
        self.queue.entries = [(key, new if path == old else path) for key, path in self.queue.entries]
        if self.current == old:
            self.current = new


TIMESTAMP = re.compile(r"\[(\d{1,3}):([0-5]?\d)(?:[.:](\d{1,3}))?\]")
OFFSET = re.compile(r"^\[offset:\s*([+-]?\d+)\s*\]$", flags=re.I)


def parse_lyrics(text):
    result = []
    offset = 0
    for line in text.splitlines():
        if match := OFFSET.fullmatch(line.strip()):
            offset = int(match[1]) / 1000
        stamps = list(TIMESTAMP.finditer(line))
        if stamps:
            line_text = line[stamps[-1].end():].strip()
            for stamp in stamps:
                seconds = int(stamp[1]) * 60 + int(stamp[2]) + float("0." + (stamp[3] or "0"))
                result.append((seconds, line_text))
    return sorted(((max(0, seconds - offset), line) for seconds, line in result), key=lambda item: item[0])


def read_lyrics_file(path):
    if Path(path).stat().st_size > 8 * 1024 * 1024:
        raise OSError("This lyrics file is larger than 8 MB.")
    raw = Path(path).read_bytes()
    encoding = "utf-16" if raw.startswith((b"\xff\xfe", b"\xfe\xff")) else "utf-8-sig"
    text = raw.decode(encoding).strip()
    if not text:
        raise OSError("Choose a nonempty lyrics file.")
    return text


def local_lyrics(path, state, tags):
    if state and state["kind"] in ("draft", "cleared"):
        return state.get("text", "")
    if not state or state["kind"] != "written":
        for extension in (".lrc", ".txt"):
            with suppress(OSError, UnicodeError):
                text = read_lyrics_file(Path(path).with_suffix(extension))
                if text:
                    return text
    values = tags.read_tags(path)
    return values.get("LYRICS") or values.get("UNSYNCEDLYRICS", "")
