# Still Music

A local music player for your own files, with synced lyrics, playlists, queue editing and an equalizer.

<img src="Resources/AppIcon.png" alt="Still Music: a blue ring with a white center dot" width="128">

**Desktop preview 0.3.0.** See the [release notes and SHA-256 checksums](https://github.com/bhone101/still-music/releases/tag/v0.3.0).

## Downloads

| Platform | Download | Requirements |
| --- | --- | --- |
| macOS | [![Apple silicon DMG](https://img.shields.io/badge/DMG-Apple_silicon-4775B5?style=for-the-badge&logo=apple&logoColor=white)](https://github.com/bhone101/still-music/releases/download/v0.3.0/Still-Music-0.3.0-arm64.dmg) [![Intel Mac DMG](https://img.shields.io/badge/DMG-Intel_Mac-555555?style=for-the-badge&logo=apple&logoColor=white)](https://github.com/bhone101/still-music/releases/download/v0.3.0/Still-Music-0.3.0-x86_64.dmg) | macOS 14 or later |
| Windows | [![Windows x64 ZIP](https://img.shields.io/badge/ZIP-Windows_x64-1769AA?style=for-the-badge&logoColor=white)](https://github.com/bhone101/still-music/releases/download/v0.3.0/Still-Music-0.3.0-windows-x64.zip) | Windows 10 or 11, x64. [Install libmpv for playback](desktop/README.md#install). |
| Linux | [![Linux x64 DEB](https://img.shields.io/badge/DEB-AMD64-D24726?style=for-the-badge&logo=linux&logoColor=white)](https://github.com/bhone101/still-music/releases/download/v0.3.0/Still-Music-0.3.0-linux-amd64.deb) [![Linux ARM64 DEB](https://img.shields.io/badge/DEB-ARM64-D24726?style=for-the-badge&logo=linux&logoColor=white)](https://github.com/bhone101/still-music/releases/download/v0.3.0/Still-Music-0.3.0-linux-arm64.deb) | Ubuntu 24.04 or compatible. Portable archives are listed in the release. |
| Android | [![Android preview APK](https://img.shields.io/badge/APK-Android_0.9.1-278652?style=for-the-badge&logo=android&logoColor=white)](https://github.com/bhone101/still-music/releases/download/android-v0.9.1/Still-Music-0.9.1-preview.apk) | Android 9 or later. Development-signed preview. |

**macOS:** Open the DMG and drag **Still Music** into **Applications**. The preview is ad-hoc signed and has no Apple notarization. If macOS blocks a download you trust, follow [Apple’s instructions](https://support.apple.com/en-us/102445).

**Windows and Linux:** See the [desktop installation guide](desktop/README.md) for audio setup, portable builds and source build instructions. The Windows ZIP is unsigned.

## What it does

- Plays local FLAC, ALAC, WAV, AIFF, MP3, AAC and CAF through macOS decoders.
- Browses songs, albums, artists, genres, composers and folders, with search and sorting.
- Includes favorites, saved playlists, an editable queue and system media controls.
- Displays local plain or synced lyrics, with optional online lookup through LRCLIB.
- Imports lyric drafts and explicitly writes or deletes embedded lyrics in FLAC, MP3 and M4A.
- Reads embedded artwork and lets you choose or search for covers; writing covers into FLAC, MP3 and M4A files is optional.
- Supports light/dark themes, keyboard controls and source audio-quality information.

No account or analytics. Automatic online lyrics and cover writing are off by default.

## Build and run

Requires **macOS 14 or later**, Apple's Command Line Tools (or Xcode), and CMake. The build uses the host Mac's architecture; it does not produce a universal binary.

```sh
xcode-select --install
# Install CMake if needed, for example with Homebrew:
brew install cmake

bash scripts/build-app.sh
open "build/Still Music.app"
```

TagLib's source is included in `Vendor/` and built automatically. No Android SDK, Java installation, downloaded music, or external TagLib installation is needed.

The app is locally ad-hoc signed. You may move it into Applications. Public binary distribution and notarization are separate from building the source.

### Android

The Android app is a separate Kotlin/Jetpack Compose project under [`android/`](android/). Android 0.9.1 (version code 17) is available as a development-signed [GitHub prerelease](https://github.com/bhone101/still-music/releases/tag/android-v0.9.1), with its SHA-256 checksum alongside the APK. See the [Android build and validation notes](android/README.md).

## Check a change

```sh
bash scripts/check.sh
```

This runs the standalone core checks using generated temporary audio and mock online services. It does not change hardware output rates. The optional hardware check is described in [development](Docs/Development.md).

## Listening and privacy

Use **Command-O** to add files/folders, **Space** to play/pause, and **Command-Left/Right** to skip tracks. Click the bottom player to expand lyrics and controls.

Audio stays in its original location. The library is stored under `~/Library/Application Support/Still/`. Lyrics/cover write actions do modify supported audio files; keep backups of music you edit.

Online lyrics sends search metadata to LRCLIB only when enabled or explicitly requested. See [privacy](PRIVACY.md) and the [user guide](Docs/UserGuide.md) for exact behavior.

## Limitations

- The quality display describes the source file, not verified DAC output. End-to-end bit-perfect output is not claimed.
- Automatic sample-rate matching can affect the shared output device; hardware-specific behavior needs testing.
- Gapless automatic transitions require compatible decoded formats. Manual skips and output-device changes can interrupt audio.
- DRM-protected downloads and WMA and DSD are outside the supported format list.
- Queue entries, order, shuffle/loop state, playlists and favorites persist.

## Documentation and contributions

- [User guide](Docs/UserGuide.md)
- [Development, architecture and release preparation](Docs/Development.md)
- [Audio verification and its limits](Docs/AudioVerification.md)
- [Contributing](CONTRIBUTING.md), [security reporting](SECURITY.md), and [changelog](CHANGELOG.md)

## License

Still Music's original code and repository artwork are released under the [MIT License](LICENSE).
Bundled dependencies retain their own licenses; see [third-party notices](THIRD_PARTY_NOTICES.md).
