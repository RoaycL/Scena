#!/bin/bash
# 把原生场景引擎放进 App 的 Frameworks。先运行 scripts/build-scene-engine.sh。
set -euo pipefail
SCENA_ENGINE="$SRCROOT/build/scene-engine/libScenaSceneEngine.dylib"
SCENA_DEST="$TARGET_BUILD_DIR/$FRAMEWORKS_FOLDER_PATH/libScenaSceneEngine.dylib"
if [[ ! -f "$SCENA_ENGINE" ]]; then
    if [[ "$CONFIGURATION" == Release ]]; then
        echo 'error: Build the scene engine first: scripts/build-scene-engine.sh' >&2
        exit 1
    fi
    echo 'warning: Scene engine is absent; scenes use the WebGL renderer. Run scripts/build-scene-engine.sh.'
    exit 0
fi
mkdir -p "$(dirname "$SCENA_DEST")"
cp -f "$SCENA_ENGINE" "$SCENA_DEST"
SCENA_IDENTITY="${EXPANDED_CODE_SIGN_IDENTITY:--}"
[[ -n "$SCENA_IDENTITY" ]] || SCENA_IDENTITY='-'
/usr/bin/codesign --force --sign "$SCENA_IDENTITY" --options runtime --timestamp=none "$SCENA_DEST"
