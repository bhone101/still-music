# Still Music for Windows and Linux

The desktop editions follow the macOS layout and workflows using Qt Widgets, libmpv, and Still’s shared TagLib bridge. Audio stays in its original location. Automatic lyrics lookup and embedding covers start off. Each installation maintains its own local library.

## Install

- **Windows 10 or 11, x64.** Extract the Still Music ZIP. Open the [upstream libmpv ZIP](https://github.com/mpv-player/mpv/releases/download/v0.42.0/libmpv-v0.42.0-x86_64-w64-mingw32-lgpl.zip), copy `libmpv-2.dll` next to **Still Music.exe**, and open the app.
- **Ubuntu 24.04 or compatible Linux, x86-64 or ARM64.** Install the `.deb` with `sudo apt install ./Still-Music-0.3.0-linux-amd64.deb` or use the corresponding `arm64` filename. Open **Still Music** from the application menu. The portable `.tar.gz` uses the same Python, libmpv and graphics dependencies listed in the Debian package.

Playback uses the platform’s audio stack. The **Match output sample rate** switch requests the source rate in exclusive mode where supported. The system, driver, and device determine the resulting output. A rejected exclusive configuration retries on shared output for the song. Exact typography, window controls, and media overlays follow the host platform.

The data location is `%LOCALAPPDATA%\Still Music\library.json` on Windows and `${XDG_DATA_HOME:-~/.local/share}/Still Music/library.json` on Linux. Set `STILL_LIBRARY_PATH` to use a separate library.

## Build and check

Builds require CMake and a C++17 compiler. The pinned Python dependencies can be installed into a virtual environment. Use Python 3.13 on Windows and Python 3.12 or newer on Linux.

```sh
python -m pip install -r desktop/requirements.txt
cmake -S desktop/native -B .build/desktop-native -DCMAKE_BUILD_TYPE=Release
cmake --build .build/desktop-native --config Release --parallel 4
cmake --install .build/desktop-native --config Release --prefix .build/desktop-runtime
python desktop/main.py
```

On Windows, use `desktop/requirements-windows.txt` for system media controls. Supply the [upstream x64 libmpv runtime](https://github.com/mpv-player/mpv/releases/tag/v0.42.0) through `STILL_MPV_DIR`, or install it through MSYS2 UCRT64. On Linux, install `libmpv2` and the graphics dependencies in the package metadata.

Run `python desktop/check.py` with the audio runtime available. It generates local fixtures, uses silent audio output, and checks imports, playback, queue transitions, seeking, lyrics, EQ, health scanning, and reopening saved state. The [desktop workflow](../.github/workflows/desktop.yml) builds the Windows ZIP and both Linux package formats and exercises the installed packages on their respective operating systems.

### Third-party runtimes

See [Still's notices](../THIRD_PARTY_NOTICES.md). PySide6 and Qt are used under their open-source licenses with dynamically loaded libraries. The packages include the Qt license texts. Matching source is available for [PySide6 and Shiboken](https://download.qt.io/official_releases/QtForPython/pyside6/PySide6-6.11.3-src/) and [Qt 6.11.3](https://download.qt.io/official_releases/qt/6.11/6.11.3/single/). Windows bundles the [CPython embeddable runtime](https://www.python.org/downloads/release/python-31312/), PyWinRT from the [PyWinRT project](https://github.com/pywinrt/pywinrt), and uses a separately installed [libmpv 0.42.0 LGPL build](https://github.com/mpv-player/mpv/releases/tag/v0.42.0) for playback. To use an alternative compatible libmpv binary, set `STILL_MPV_DIR` to its folder. Linux gets libmpv through the system package manager. [mpv source and build configuration](https://github.com/mpv-player/mpv/tree/v0.42.0).
