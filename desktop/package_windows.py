"""Assemble a portable Windows build from native binaries and upstream wheels."""

import argparse
import shutil
import struct
from pathlib import Path
from zipfile import ZipFile

ROOT = Path(__file__).resolve().parent.parent


def make_icon(path):
    png = (ROOT / "Resources" / "AppIcon.png").read_bytes()
    # A PNG-compressed icon entry. Windows scales the included 256px rendition.
    from PySide6.QtCore import QBuffer, QIODevice, Qt
    from PySide6.QtGui import QImage

    image = QImage.fromData(png).scaled(256, 256, Qt.AspectRatioMode.KeepAspectRatio,
                                       Qt.TransformationMode.SmoothTransformation)
    buffer = QBuffer()
    buffer.open(QIODevice.OpenModeFlag.WriteOnly)
    if not image.save(buffer, "PNG"):
        raise RuntimeError("Could not encode the Windows icon")
    image = bytes(buffer.data())
    header = struct.pack("<HHHBBBBHHII", 0, 1, 1, 0, 0, 0, 0, 1, 32, len(image), 22)
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(header + image)


def package(options):
    output = options.output.resolve()
    if output.exists():
        raise FileExistsError(f"Choose a new output directory: {output}")
    output.mkdir(parents=True)
    with ZipFile(options.python) as archive:
        archive.extractall(output)

    for wheel in sorted(options.wheels.glob("*.whl")):
        with ZipFile(wheel) as archive:
            archive.extractall(output)
    for required in ("PySide6", "shiboken6", "winrt"):
        if not (output / required).is_dir():
            raise FileNotFoundError(f"Missing Windows dependency: {required}")

    runtime_path = output / "python313._pth"
    runtime_path.write_text("python313.zip\n.\napp\n", encoding="ascii")

    for name in ("Still Music.exe", "stilltags.dll"):
        shutil.copy2(options.native / name, output)

    shutil.copytree(ROOT / "desktop" / "licenses", output / "licenses")
    if options.mpv:
        with ZipFile(options.mpv) as archive:
            for name in archive.namelist():
                member = Path(name)
                if member.suffix.lower() == ".dll":
                    target = output / member.name
                elif not name.endswith("/") and member.name.lower().startswith(("copying", "license", "authors")):
                    target = output / "licenses" / "mpv" / member.name
                else:
                    continue
                target.parent.mkdir(parents=True, exist_ok=True)
                with archive.open(name) as source, target.open("wb") as destination:
                    shutil.copyfileobj(source, destination)
        if not (output / "libmpv-2.dll").is_file():
            raise FileNotFoundError("The audio archive did not contain libmpv-2.dll.")

    resources = output / "Resources"
    resources.mkdir()
    shutil.copy2(ROOT / "Resources" / "AppIcon.png", resources)
    app = output / "app"
    app.mkdir()
    shutil.copy2(ROOT / "desktop" / "main.py", app)
    shutil.copytree(ROOT / "desktop" / "still_desktop", app / "still_desktop",
                    ignore=shutil.ignore_patterns("__pycache__", "*.pyc"))
    for source in ("LICENSE", "THIRD_PARTY_NOTICES.md", "desktop/README.md"):
        shutil.copy2(ROOT / source, output)
    shutil.copy2(ROOT / "Vendor" / "taglib-2.2.1" / "COPYING.MPL", output / "TagLib-COPYING.MPL")
    shutil.copy2(ROOT / "Vendor/taglib-2.2.1/3rdparty/utfcpp/LICENSE", output / "utfcpp-LICENSE")
    for name in ("python.exe", "pythonw.exe", "python.cat"):
        (output / name).unlink(missing_ok=True)
    if options.zip:
        options.zip.parent.mkdir(parents=True, exist_ok=True)
        shutil.make_archive(str(options.zip.with_suffix("")), "zip", output.parent, output.name)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--icon", type=Path)
    parser.add_argument("--python", type=Path)
    parser.add_argument("--wheels", type=Path)
    parser.add_argument("--native", type=Path)
    parser.add_argument("--mpv", type=Path)
    parser.add_argument("--output", type=Path)
    parser.add_argument("--zip", type=Path)
    options = parser.parse_args()
    if options.icon:
        make_icon(options.icon)
    elif all((options.python, options.wheels, options.native, options.output)):
        package(options)
    else:
        parser.error("Pass --icon or supply --python, --wheels, --native and --output.")


if __name__ == "__main__":
    main()
