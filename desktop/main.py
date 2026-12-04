"""Desktop entry point."""

import argparse
import os
from pathlib import Path
import sys

from PySide6.QtCore import QLockFile, QStandardPaths, QTimer
from PySide6.QtGui import QIcon
from PySide6.QtWidgets import QApplication, QMessageBox

from still_desktop.library import Library
from still_desktop.native import Audio
from still_desktop.window import Window


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--smoke-test", action="store_true", help=argparse.SUPPRESS)
    parser.add_argument("paths", nargs="*")
    options = parser.parse_args()
    app = QApplication([sys.argv[0]])
    app.setApplicationName("Still Music")
    app.setApplicationDisplayName("Still Music")
    app.setDesktopFileName("com.still.musicplayer")
    app.setStyle("Fusion")
    script = Path(__file__).resolve().parent
    image = script / "Resources" / "AppIcon.png"
    if not image.is_file():
        image = script.parent / "Resources" / "AppIcon.png"
    app.setWindowIcon(QIcon(str(image)))
    location = os.environ.get("STILL_LIBRARY_PATH")
    data = Path(location).expanduser() if location else Path(
        QStandardPaths.writableLocation(QStandardPaths.StandardLocation.AppLocalDataLocation)) / "library.json"
    try:
        data.parent.mkdir(parents=True, exist_ok=True)
        lock = QLockFile(str(data) + ".lock")
        lock.setStaleLockTime(0)
        if not lock.tryLock(0):
            raise OSError("Another instance of Still is using this library.")
        library = Library(data)
        audio = Audio(silent=True) if options.smoke_test else None
        window = Window(library, audio)
    except (OSError, ValueError, RuntimeError) as error:
        if options.smoke_test:
            print(str(error), file=sys.stderr)
        else:
            QMessageBox.critical(None, "Still Music", str(error))
        return 1
    window.show()
    if options.paths:
        window.import_paths(options.paths)
    if options.smoke_test:
        QTimer.singleShot(350, window.close)
    return app.exec()


if __name__ == "__main__":
    sys.exit(main())
