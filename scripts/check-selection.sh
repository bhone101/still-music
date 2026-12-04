#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
bash scripts/build-taglib.sh
export CLANG_MODULE_CACHE_PATH="$PWD/.build/clang-cache"
swift build -c release --product StillMusic --scratch-path .build
BIN_DIR="$(swift build -c release --scratch-path .build --show-bin-path)"
CHECK_DIR="$PWD/.build/selection-checks"
mkdir -p "$CHECK_DIR"
cat > "$CHECK_DIR/module.modulemap" <<MAP
module StillTagBridge {
    header "$PWD/Sources/StillTagBridge/include/StillTagBridge.h"
    export *
}
MAP
swiftc -parse-as-library -module-cache-path "$CLANG_MODULE_CACHE_PATH" \
    -I "$BIN_DIR" -I "$CHECK_DIR" \
    Sources/Still/PlayerModel.swift Sources/Still/ArtworkStore.swift Sources/Still/SongSelection.swift Sources/Still/SongActionMenu.swift \
    Sources/Still/PlayerVolumeView.swift Sources/Still/Palette.swift Sources/Still/SongTable.swift \
    Sources/Still/LyricsView.swift Sources/Still/LyricsScrolling.swift Sources/Still/PlayerPopover.swift \
    Tests/StillUIChecks/SelectionChecks.swift Tests/StillUIChecks/LyricsScrollingChecks.swift \
    "$BIN_DIR/StillCore.o" "$BIN_DIR/StillTagBridge.o" \
    -L "$PWD/.build/taglib/lib" -ltag -lz -lc++ -o "$CHECK_DIR/run"
"$CHECK_DIR/run"
