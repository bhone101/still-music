"""Exercise the desktop app with offline generated audio and an isolated library."""

from pathlib import Path
import tempfile
import time
import wave

from PySide6.QtTest import QTest
from PySide6.QtWidgets import QApplication

from still_desktop.library import Library, atomic_edit, parse_lyrics, read_track
from still_desktop.native import Audio, Tags
from still_desktop.window import Window


def fixture(path, seconds, rate=44100):
    with wave.open(str(path), "wb") as audio:
        audio.setparams((2, 2, rate, 0, "NONE", ""))
        audio.writeframes(bytes(int(rate * seconds) * 4))


def wait_until(predicate, timeout=4):
    start = time.monotonic()
    while not predicate():
        if time.monotonic() - start > timeout:
            raise AssertionError(f"Timed out after {timeout} seconds.")
        QTest.qWait(20)


def main():
    app = QApplication([])
    app.setStyle("Fusion")
    with tempfile.TemporaryDirectory() as temporary:
        directory = Path(temporary)
        first = directory / "01 – กระดาษ.wav"
        second = directory / "02 – Record.wav"
        fixture(first, 1.6)
        fixture(second, 3)
        first.with_suffix(".lrc").write_text("[00:00.20]One\n[00:01.30]Two", encoding="utf-8")
        tags = Tags()
        track = read_track(first, tags)
        assert track["title"] == first.stem and track["rate"] == 44100 and track["depth"] == 16
        original = first.read_bytes()
        try:
            atomic_edit(first, lambda path: False)
        except OSError:
            assert first.read_bytes() == original
        else:
            raise AssertionError("Failed metadata edit was accepted")
        assert parse_lyrics("[offset:100]\n[00:01.00][00:02.00]Repeat") == [(0.9, "Repeat"), (1.9, "Repeat")]

        library = Library(directory / "library.json")
        engine = Audio(silent=True)
        window = Window(library, engine)
        window.show()
        window.import_paths([directory])
        wait_until(lambda: window.import_job is None)
        assert len(library.tracks) == 2 and window.results_list.count() == 2
        window.play_visible(str(first.resolve()))
        wait_until(lambda: window.player.loaded)
        wait_until(lambda: bool(window.lyrics_panel.timestamps))
        window.open_player()
        assert window.pages.currentWidget() == window.now
        assert window.lyrics_panel.timestamps == [0.2, 1.3]
        window.resize(700, 520)
        assert window.compact
        window.set_setting("eq", True)
        window.set_setting("gains", [4, 0, 0, 0, 0, 0, 0, 0, 0, 0])
        window.set_setting("mono", True)
        wait_until(lambda: library.current == str(second.resolve()))
        wait_until(lambda: window.player.loaded)
        window.player.pause()
        window.player.seek(1.5)
        window.stage_lyrics(str(second.resolve()), "[00:01.50]Draft")
        window.toggle_favorite(str(second.resolve()))
        window.edit_queue(lambda queue: queue.add([str(first.resolve()), str(first.resolve())], True))
        assert len(set(entry[0] for entry in library.queue.upcoming)) == 2
        window.undo_queue()
        assert not library.queue.upcoming

        window.navigate("Library Health")
        window.start_health(True)
        wait_until(lambda: window.health_job is None)
        assert all(record[1] == "" for record in library.health.values()), library.health
        assert len(library.health) == 2
        window.navigate("Settings")
        assert window.body.currentWidget() == window.settings
        window.set_setting("theme", "dark")
        window.set_setting("size", 125)
        window.close()
        reopened = Library(library.path)
        assert reopened.queue.current[1] == str(second.resolve())
        assert str(second.resolve()) in reopened.favorites
        assert reopened.lyrics[str(second.resolve())]["kind"] == "draft"
        assert reopened.settings["theme"] == "dark"
    print("Desktop checks passed.")


if __name__ == "__main__":
    main()
