# Mac refinement — November 18, 2026

This pass pairs a Big Sur-inspired appearance with a native Mac sidebar, keyboard
commands, native selection and a centered player layout.

## Changes

- Navigation: Library, For You and Playlists have distinct headings. The sidebar
  starts with 34-point rows and grows with the Text size setting. SF Symbols and single-line
  labels keep the sidebar readable. A muted marker shows keyboard focus.
  Playlist creation is a menu beside the Playlists heading, including smart playlists.
- Appearance: native System/Light/Dark segmented picker with opaque sidebar and
  playback surfaces in each theme. The library toolbar uses flat buttons with
  hover and press feedback. Search uses a thin outline with a stronger focused state.
- Motion: sidebar animation respects Reduce Motion. Existing lyric and player
  motion accommodations remain intact.
- Volume: a dedicated observed object updates only the volume controls. Audio gain
  changes immediately. Library persistence is delayed 250 ms after the last change,
  with cancellation of earlier requests and a final save/flush at shutdown.
- Keyboard: Command-F also returns from Library Health to searchable songs.

## Validation and limits

The focused model regression exercises 101 volume changes and verifies that they
publish no whole-player notifications. It also checks saved volume and smart rules,
selection, search and song-menu behavior. This is a targeted update-count check,
not an end-to-end frame-rate, energy or large-library benchmark. External DAC
behavior is outside this design pass.

## Apple references

- [Current design updates](https://developer.apple.com/design/whats-new/)
- [Toolbar background visibility](https://developer.apple.com/documentation/swiftui/toolbarcontent/sharedbackgroundvisibility(_:))
- [Understanding and improving SwiftUI performance](https://developer.apple.com/documentation/xcode/understanding-and-improving-swiftui-performance)

The release build and focused UI-model checks passed. On macOS 27.2.1, the
library was visually checked in light and dark mode, along with expanded Now
Playing in dark mode and the queue in light mode. The sidebar shortcut and
Command-F were verified in the running test build. Accessibility display modes
were outside that visual check.
