"""Build a Linux portable archive and installable Debian package."""

import argparse
from pathlib import Path
import shutil
import tarfile
import tempfile
from zipfile import ZipFile

ROOT = Path(__file__).resolve().parent.parent
MACHINES = {"amd64": 62, "arm64": 183}
DEPENDENCIES = (
    "python3 (>= 3.12), libc6 (>= 2.39), libmpv2, libgl1, libegl1, libxkbcommon0, "
    "libxcb-cursor0, libxcb-icccm4, libxcb-keysyms1, libxcb-randr0, libxcb-xfixes0, "
    "libxcb-xkb1, libxcb-shape0, libxkbcommon-x11-0, libdbus-1-3, libfontconfig1, "
    "libx11-6, libx11-xcb1, libxext6, libsm6, libice6, libwayland-client0, libwayland-cursor0, "
    "libwayland-egl1, libstdc++6, libglib2.0-0t64 | libglib2.0-0"
)


def check_elf(path, architecture):
    with path.open("rb") as source:
        header = source.read(20)
    if header[:6] != b"\x7fELF\x02\x01" or int.from_bytes(header[18:20], "little") != MACHINES[architecture]:
        raise ValueError(f"{path} is not a Linux {architecture} binary.")


def prepare_app(options, destination):
    destination.mkdir(parents=True)
    for filename in ("still-music", "main.py"):
        target = destination if filename == "still-music" else destination / "app"
        target.mkdir(exist_ok=True)
        shutil.copy2(ROOT / "desktop" / filename, target)
    shutil.copytree(ROOT / "desktop" / "still_desktop", destination / "app" / "still_desktop",
                    ignore=shutil.ignore_patterns("__pycache__", "*.pyc"))
    check_elf(options.native, options.arch)
    shutil.copy2(options.native, destination / "libstilltags.so")
    for wheel in sorted(options.wheels.glob("*.whl")):
        with ZipFile(wheel) as archive:
            archive.extractall(destination / "app")
    check_elf(destination / "app/PySide6/Qt/lib/libQt6Core.so.6", options.arch)
    if not (destination / "app/shiboken6").is_dir():
        raise FileNotFoundError("The Shiboken wheel is missing.")
    resources = destination / "app" / "Resources"
    resources.mkdir()
    shutil.copy2(ROOT / "Resources" / "AppIcon.png", resources)
    for filename in ("LICENSE", "THIRD_PARTY_NOTICES.md", "desktop/README.md"):
        shutil.copy2(ROOT / filename, destination)
    shutil.copy2(ROOT / "Vendor/taglib-2.2.1/COPYING.MPL", destination / "TagLib-COPYING.MPL")
    shutil.copy2(ROOT / "Vendor/taglib-2.2.1/3rdparty/utfcpp/LICENSE", destination / "utfcpp-LICENSE")
    shutil.copytree(ROOT / "desktop" / "licenses", destination / "licenses")


def archive_tree(path, files):
    # dpkg's extractor accepts GNU long names and rejects PAX extension headers.
    with tarfile.open(path, "w:gz", format=tarfile.GNU_FORMAT, compresslevel=4) as archive:
        def owned(info):
            info.uid = info.gid = 0
            info.uname = info.gname = "root"
            return info

        for source, target in files:
            archive.add(source, arcname=target, filter=owned)


def make_deb(output, members):
    with output.open("wb") as package:
        package.write(b"!<arch>\n")
        for name, source in members:
            size = len(source) if isinstance(source, bytes) else source.stat().st_size
            header = f"{name + '/':<16}{0:<12}{0:<6}{0:<6}{0o100644:<8o}{size:<10}`\n"
            package.write(header.encode("ascii"))
            if isinstance(source, bytes):
                package.write(source)
            else:
                with source.open("rb") as member:
                    shutil.copyfileobj(member, package)
            if size % 2:
                package.write(b"\n")


def package(options):
    options.output.mkdir(parents=True, exist_ok=True)
    name = f"Still-Music-{options.version}-linux-{options.arch}"
    with tempfile.TemporaryDirectory(dir=options.output) as scratch:
        stage = Path(scratch)
        bundle = stage / "still-music"
        prepare_app(options, bundle)
        archive_tree(options.output / (name + ".tar.gz"), [(bundle, "still-music")])
        installed_size = sum(item.stat().st_size for item in bundle.rglob("*") if item.is_file())
        control = stage / "control"
        control.write_text(f"""Package: still-music
Version: {options.version}
Section: sound
Priority: optional
Architecture: {options.arch}
Installed-Size: {(installed_size + 1023) // 1024}
Maintainer: Still Music contributors
Depends: {DEPENDENCIES}
Description: Still Music local music player
 A desktop music player for local audio, synced lyrics and playlists.
""", encoding="utf-8")
        control.chmod(0o644)
        links = stage / "bin"
        links.mkdir()
        (links / "still-music").symlink_to("../lib/still-music/still-music")
        archive_tree(stage / "control.tar.gz", [(control, "./control")])
        archive_tree(stage / "data.tar.gz", [
            (bundle, "./usr/lib/still-music"), (links, "./usr/bin"),
            (ROOT / "desktop/com.still.musicplayer.desktop", "./usr/share/applications/com.still.musicplayer.desktop"),
            (ROOT / "Resources/AppIcon.png", "./usr/share/icons/hicolor/512x512/apps/com.still.musicplayer.png"),
        ])
        make_deb(options.output / (name + ".deb"), [
            ("debian-binary", b"2.0\n"), ("control.tar.gz", stage / "control.tar.gz"), ("data.tar.gz", stage / "data.tar.gz"),
        ])


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--arch", choices=MACHINES, required=True)
    parser.add_argument("--native", type=Path, required=True)
    parser.add_argument("--wheels", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--version", default="0.3.0")
    package(parser.parse_args())
