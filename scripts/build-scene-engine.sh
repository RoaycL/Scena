#!/bin/bash
# 编译原生场景引擎（WallpaperMachine 的渲染器，GPL-3.0-only）为单独的动态库，仅 Apple 芯片、macOS 15+。
# 源码、Rust 工具链和中间产物都放在 SCENA_ENGINE_WORK（约 3 GB），不安装任何系统组件。
#   SCENA_ENGINE_WORK=/Volumes/ExternalSSD/Developer/ScenaNative scripts/build-scene-engine.sh
# 需要 Xcode、CMake，以及 rustup（用来在工作目录里安装固定版本的 Rust）。
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="$PWD/build/scene-engine"
WORK="${SCENA_ENGINE_WORK:-$PWD/build/scene-engine-work}"
RUST_VERSION=1.99.1
JOBS="$(sysctl -n hw.perflevel0.physicalcpu 2>/dev/null || echo 4)"
mkdir -p "$WORK"/{src,build,prefix,tmp} "$OUT"
WORK="$(cd "$WORK" && pwd)"
export TMPDIR="$WORK/tmp" RUSTUP_HOME="$WORK/rustup" CARGO_HOME="$WORK/cargo" CARGO_TARGET_DIR="$WORK/build/rust"
export PKG_CONFIG_LIBDIR="$WORK/prefix/lib/pkgconfig" PATH="$WORK/bin:$PATH"

# 仓库、标签、提交：提交对不上就停止，避免标签被移动后编译了别的代码
SOURCES=(
    "WallpaperMachine MMFoundation/WallpaperMachine v1.23.0 ee2ded5f3394b22fa2b07b577b26f2e1457f15dc"
    "quickjs quickjs-ng/quickjs v0.18.0 d7215b0ad3fc2c562e8317fd9bca058fd4863804"
    "json nlohmann/json v3.12.0 55f93686c01528224f448c19128836e7df245f72"
    "argparse p-ranav/argparse v3.2 3eda91b2e1ce7d569f84ba295507c4cd8fd96910"
    "lz4 lz4/lz4 v1.10.0 ebb370ca83af193212df4dcbadcc5d87bc0de2f0"
    "brotli google/brotli v1.2.0 028fb5a23661f123017c060daa546b55cf4bde29"
    "libpng pnggroup/libpng v1.6.59 cd952f49f95bb27154ae77dbb103032d95f6e580"
    "ninja ninja-build/ninja v1.13.2 3441b633c2fe2c494e958780ba0f4227b1327634"
)
for ENTRY in "${SOURCES[@]}"; do
    read -r NAME REPO TAG COMMIT <<<"$ENTRY"
    [[ -d "$WORK/src/$NAME" ]] || git -c advice.detachedHead=false clone -q --depth 1 --branch "$TAG" "https://github.com/$REPO.git" "$WORK/src/$NAME"
    [[ "$(git -C "$WORK/src/$NAME" rev-parse HEAD)" == "$COMMIT" ]] || { echo "error: $NAME 的源码不是预期的提交 $COMMIT" >&2; exit 1; }
    # 我们自己的修正放在 scripts/scene-engine-patches/<名称>.patch；源码只允许是原样或刚好打上这个补丁
    PATCH="$PWD/scripts/scene-engine-patches/$NAME.patch"
    CHANGES() { git -C "$WORK/src/$NAME" -c diff.noprefix=false -c diff.mnemonicPrefix=false -c core.abbrev=12 diff --no-ext-diff --no-color HEAD; }
    [[ -f "$PATCH" && -z "$(CHANGES)" ]] && git -C "$WORK/src/$NAME" apply "$PATCH"
    [[ "$(CHANGES)" == "$(cat "$PATCH" 2>/dev/null)" ]] || { echo "error: $NAME 的源码和预期的不一致（原版加上 scripts/scene-engine-patches 里的补丁）" >&2; exit 1; }
done

if [[ ! -x "$WORK/bin/ninja" ]]; then
    mkdir -p "$WORK/bin"
    cmake -S "$WORK/src/ninja" -B "$WORK/build/ninja" -DCMAKE_BUILD_TYPE=Release -DBUILD_TESTING=OFF >/dev/null
    cmake --build "$WORK/build/ninja" -j"$JOBS" --target ninja >/dev/null
    cp "$WORK/build/ninja/ninja" "$WORK/bin/"
fi
COMMON=(-G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=15.0)
dependency() { # 源码目录 cmake子目录 产物 选项...
    local name="$1" sub="$2" product="$3"; shift 3
    [[ -e "$WORK/prefix/$product" ]] && return
    cmake "${COMMON[@]}" -S "$WORK/src/$name/$sub" -B "$WORK/build/$name" -DCMAKE_INSTALL_PREFIX="$WORK/prefix" -DBUILD_SHARED_LIBS=OFF "$@" >/dev/null
    cmake --build "$WORK/build/$name" -j"$JOBS" --target install >/dev/null
}
dependency json . include/nlohmann/json.hpp -DJSON_BuildTests=OFF
dependency argparse . include/argparse/argparse.hpp -DARGPARSE_BUILD_TESTS=OFF -DARGPARSE_BUILD_SAMPLES=OFF
dependency quickjs . lib/libqjs.a
dependency lz4 build/cmake lib/liblz4.a -DBUILD_STATIC_LIBS=ON -DLZ4_BUILD_CLI=OFF
dependency brotli . lib/libbrotlidec.a -DBROTLI_DISABLE_TESTS=ON
dependency libpng . lib/libpng16.a -DPNG_SHARED=OFF -DPNG_FRAMEWORK=OFF -DPNG_TESTS=OFF -DPNG_TOOLS=OFF

[[ -d "$RUSTUP_HOME/toolchains" ]] || RUSTUP_NO_UPDATE_CHECK=1 rustup toolchain install "$RUST_VERSION" --profile minimal --no-self-update
TOOLCHAIN="$(echo "$RUSTUP_HOME"/toolchains/"$RUST_VERSION"-*/bin)"
[[ -x "$TOOLCHAIN/cargo" ]] || { echo "error: 找不到 Rust $RUST_VERSION" >&2; exit 1; }
SHADER="$CARGO_TARGET_DIR/release/libwm_shader.a"
(cd "$WORK/src/WallpaperMachine/Renderer" && PATH="$TOOLCHAIN:$PATH" MACOSX_DEPLOYMENT_TARGET=15.0 \
    cargo rustc --locked --release -q -p wm-shader --features ffi --crate-type staticlib)

ENGINE="$WORK/build/engine"
cmake "${COMMON[@]}" -S "$WORK/src/WallpaperMachine/Renderer/Engine" -B "$ENGINE" -DCMAKE_PREFIX_PATH="$WORK/prefix" \
    "-DCMAKE_IGNORE_PREFIX_PATH=/opt/homebrew;/usr/local" -DBUILD_TESTS=OFF -DBUILD_TESTING=OFF \
    -DRUST_SHADER_FFI=ON -DRUST_SHADER_STATICLIB="$SHADER" >/dev/null
cmake --build "$ENGINE" -j"$JOBS" --target wescene-renderer | tail -1

RENDERER="$ENGINE/src/libwescene-renderer.a"
nm -gU "$RENDERER" 2>/dev/null | awk '$2 == "T" && $3 ~ /^_owe_/ {print $3}' | sort -u > "$WORK/tmp/exports.txt"
[[ -s "$WORK/tmp/exports.txt" ]] || { echo 'error: 引擎没有导出接口' >&2; exit 1; }
LIBS=()
while IFS= read -r LIB; do [[ "$LIB" == "$RENDERER" ]] || LIBS+=("$LIB"); done < <(find "$ENGINE" -name '*.a' | sort)
FRAMEWORKS=()
for NAME in Accelerate AppKit AudioToolbox CoreAudio CoreFoundation CoreGraphics CoreImage CoreMedia CoreText CoreVideo \
    Foundation ImageIO IOSurface Metal MetalFX OpenGL QuartzCore VideoToolbox; do FRAMEWORKS+=(-framework "$NAME"); done
xcrun clang++ -dynamiclib -arch arm64 -mmacosx-version-min=15.0 -install_name @rpath/libScenaSceneEngine.dylib \
    -o "$OUT/libScenaSceneEngine.dylib" "-Wl,-force_load,$RENDERER" "${LIBS[@]}" "$SHADER" \
    "$WORK"/prefix/lib/{liblz4,libqjs,libpng16,libbrotlidec,libbrotlicommon}.a -lbz2 -lz -liconv "${FRAMEWORKS[@]}" \
    "-Wl,-exported_symbols_list,$WORK/tmp/exports.txt" -Wl,-dead_strip
if otool -L "$OUT/libScenaSceneEngine.dylib" | tail -n +3 | grep -vE '^\s*(/System/|/usr/lib/)'; then
    echo 'error: 引擎依赖了系统以外的动态库' >&2; exit 1
fi
PATH="$TOOLCHAIN:$PATH" python3 scripts/scene-engine-notices.py "$WORK" wallhaven/Resources/SceneEngine/scene-engine-licenses.txt "$TOOLCHAIN/cargo"
echo "Scene engine ready: $OUT/libScenaSceneEngine.dylib"
