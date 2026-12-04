from hashlib import file_digest
from pathlib import Path
import re
import shutil
import sys
from zipfile import ZipFile

root = Path(".build/release-0.3.0")
mac = root / "native-macos"
desktop = root / "native-desktop"
output = root / "assets"
output.mkdir(exist_ok=True)
expected = {
    "Still-Music-0.3.0-arm64.dmg": mac,
    "Still-Music-0.3.0-x86_64.dmg": mac,
    "Still-Music-0.3.0-windows-x64.zip": desktop,
    "Still-Music-0.3.0-linux-amd64.deb": desktop,
    "Still-Music-0.3.0-linux-arm64.deb": desktop,
    "Still-Music-0.3.0-linux-amd64.tar.gz": desktop,
    "Still-Music-0.3.0-linux-arm64.tar.gz": desktop,
}
checksums = []
readme = Path("README.md").read_text()
linked = set(re.findall(r"/releases/download/v0\.3\.0/([^\s)]+)", readme))
assert linked == {name for name in expected if not name.endswith(".tar.gz")}, linked
selection = {"desktop":desktop, "mac":mac}.get(sys.argv[1] if len(sys.argv)>1 else "")
for name, folder in expected.items():
    if selection and selection != folder:
        continue
    files = list(folder.rglob(name))
    assert len(files) == 1, (name, files)
    source = files[0]
    with source.open("rb") as file:
        checksum = file_digest(file, "sha256").hexdigest()
    if name.endswith(".dmg"):
        sha_file = source.with_name(name + ".sha256")
        assert sha_file.read_text().split()[0] == checksum, sha_file
    if name.endswith(".zip"):
        with ZipFile(source) as archive:
            assert archive.testzip() is None
            names = set(archive.namelist())
            assert "Still Music/Still Music.exe" in names
            assert "Still Music/licenses/Qt-LGPL-3.0-only.txt" in names
            assert "Still Music/libmpv-2.dll" not in names
    shutil.copy2(source, output / name)
    checksums.append(f"{checksum}  {name}")
    print(f"Verified {name} ({source.stat().st_size:,} bytes)")
if not selection:
    (output / "SHA256SUMS.txt").write_text("\n".join(checksums) + "\n")
