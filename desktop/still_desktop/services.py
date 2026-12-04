"""Cancelable desktop tasks for imports, library health and online metadata."""

import json
import threading
import time
import urllib.parse
import urllib.request

from PySide6.QtCore import QObject, QRunnable, QThreadPool, Qt, Signal, Slot

from .library import discover, read_track, signature, parse_lyrics
from .native import Audio

USER_AGENT = "StillMusic/0.2.0 (https://github.com/bhone101/still-music)"
MAX_IMAGE = 16 * 1024 * 1024
network_lock = threading.Lock()
last_request = {}


class JobSignals(QObject):
    result = Signal(object)
    failed = Signal(str)
    progress = Signal(str)
    finished = Signal()


class Job(QRunnable):
    def __init__(self, work):
        super().__init__()
        self.signals = JobSignals()
        self.work = work
        self.cancelled = threading.Event()

    @Slot()
    def run(self):
        try:
            result = self.work(self.cancelled, self.signals.progress.emit)
            if not self.cancelled.is_set():
                self.signals.result.emit(result)
        except Exception as error:
            if not self.cancelled.is_set():
                self.signals.failed.emit(str(error))
        finally:
            self.signals.finished.emit()

    def start(self, result, failed, finished=None, progress=None):
        self.signals.result.connect(result, Qt.ConnectionType.QueuedConnection)
        self.signals.failed.connect(failed, Qt.ConnectionType.QueuedConnection)
        if finished:
            self.signals.finished.connect(finished, Qt.ConnectionType.QueuedConnection)
        if progress:
            self.signals.progress.connect(progress, Qt.ConnectionType.QueuedConnection)
        QThreadPool.globalInstance().start(self)
        return self


def scan(paths, known, tags, cancel, progress):
    files = discover(paths)
    changed, failures = [], []
    probe = None

    def probe_path(path):
        nonlocal probe
        if probe is None:
            probe = Audio(silent=True)
        return probe.probe(path)

    try:
        for i, path in enumerate(files, 1):
            if cancel.is_set():
                break
            try:
                previous = known.get(str(path))
                if previous is None or previous != signature(path):
                    progress(f"Reading song details… {i}/{len(files)}")
                    changed.append(read_track(path, tags, probe_path))
            except (OSError, ValueError, RuntimeError) as error:
                failures.append(f"{path.name} · {error}")
    finally:
        if probe:
            probe.close()
    return changed, failures


def check_health(paths, cached, full, cancel, progress):
    results = {}
    engine = None
    try:
        for i, path in enumerate(paths, 1):
            if cancel.is_set():
                break
            progress(f"Checking songs… {i}/{len(paths)}")
            stamp = None
            problem = ""
            try:
                stamp = signature(path)
                if not full and cached.get(path) == [stamp, ""]:
                    results[path] = [stamp, ""]
                    continue
                if engine is None:
                    engine = Audio(scanning=True)
                entry = engine.load(path)
                deadline = time.monotonic() + 300
                decoded = False
                while not cancel.is_set() and time.monotonic() < deadline:
                    event = engine.event(0.12)
                    if not event:
                        continue
                    kind, data = event
                    if kind == engine.LOG_MESSAGE and data:
                        problem = data
                    elif kind == engine.FILE_LOADED:
                        decoded = True
                    elif kind == engine.END_FILE and data[0] == entry:
                        if not decoded or data[1] != 0:
                            problem = problem or "Audio could not be decoded."
                        break
                else:
                    problem = "The decoder did not finish."
                    engine.close()
                    engine = None
            except FileNotFoundError:
                problem = "File is missing or its drive is disconnected."
            except (OSError, ValueError, RuntimeError) as error:
                problem = str(error)
            results[path] = [stamp, problem]
    finally:
        if engine:
            engine.close()
    return results


def fetch(url, size, slow=False):
    location = urllib.parse.urlsplit(url)
    if location.scheme != "https":
        raise OSError("This address does not use HTTPS.")
    if slow:
        with network_lock:
            remaining = 1.1 - (time.monotonic() - last_request.get(location.hostname, 0))
            if remaining > 0:
                time.sleep(remaining)
            last_request[location.hostname] = time.monotonic()
    request = urllib.request.Request(url, headers={"User-Agent": USER_AGENT, "Accept": "*/*"})
    with urllib.request.urlopen(request, timeout=10) as response:
        if urllib.parse.urlsplit(response.geturl()).scheme != "https":
            raise OSError("The service redirected to an insecure address.")
        data = response.read(size + 1)
    if len(data) > size:
        raise OSError("The service returned a file that is too large.")
    return data


def online_lyrics(track):
    query = urllib.parse.urlencode({"track_name": track["title"], "artist_name": track["artist"]})
    items = json.loads(fetch(f"https://lrclib.net/api/search?{query}", 2 * 1024 * 1024, slow=True))

    def label(value):
        return " ".join((value or "").casefold().split())

    matches = [
        item for item in items if label(item.get("trackName")) == label(track["title"])
        and label(item.get("artistName")) == label(track["artist"])
        and abs((item.get("duration") or 0) - track["duration"]) <= 2
        and not item.get("instrumental")
    ]
    matches.sort(key=lambda item: (
        bool(parse_lyrics(item.get("syncedLyrics") or "")),
        label(item.get("albumName")) == label(track["album"]),
        -abs((item.get("duration") or 0) - track["duration"]),
    ), reverse=True)
    if matches:
        return matches[0].get("syncedLyrics") or matches[0].get("plainLyrics") or ""
    return ""


def cover_search(text):
    query = urllib.parse.urlencode({"query": text, "fmt": "json", "limit": 15})
    data = fetch(f"https://musicbrainz.org/ws/2/release/?{query}", 2 * 1024 * 1024, slow=True)
    return json.loads(data).get("releases", [])


def cover_preview(release_id):
    if not all(character in "0123456789abcdef-" for character in release_id) or len(release_id) != 36:
        raise ValueError("Invalid release identifier.")
    return fetch(f"https://coverartarchive.org/release/{release_id}/front", MAX_IMAGE)
