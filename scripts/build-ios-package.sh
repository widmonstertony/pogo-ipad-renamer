#!/bin/zsh
set -euo pipefail

PROJECT_ROOT="$(cd -- "$(dirname -- "$0")/.." && pwd)"
IOS_ROOT="$PROJECT_ROOT/ios"
THEOS_ROOT="${THEOS:-$PROJECT_ROOT/.toolchains/theos}"
BUILD_CACHE="/private/tmp/pogo-organizer-build-cache"
if [[ -n "${POGO_PYTHON:-}" ]]; then
    PYTHON="$POGO_PYTHON"
elif [[ -x "$PROJECT_ROOT/.venv/bin/python" ]]; then
    PYTHON="$PROJECT_ROOT/.venv/bin/python"
else
    PYTHON="python3"
fi

if [[ ! -f "$THEOS_ROOT/makefiles/common.mk" ]]; then
    print -u2 "Theos was not found at $THEOS_ROOT. Set THEOS to a valid checkout."
    exit 1
fi

mkdir -p "$BUILD_CACHE/clang" "$BUILD_CACHE/swiftpm"

# An install restarts SpringBoard, so do not produce a deployable package from
# a partial test run.  Keep the complete offline suite in the build gate and
# reserve the single post-install session for real-device verification.
"$PYTHON" -m unittest discover -s "$PROJECT_ROOT/tests" -p 'test*.py'

# Reuse the established vector-drawn macOS icon instead of shipping an iPad
# app without SpringBoard icon artwork. The generated PNGs are deterministic
# build assets and live inside the package's Resources directory.
ICON_RENDERER="$BUILD_CACHE/render-icon"
ICONSET="$BUILD_CACHE/PokemonGoOrganizer.iconset"
mkdir -p "$ICONSET"
CLANG_MODULE_CACHE_PATH="$BUILD_CACHE/clang" \
SWIFTPM_MODULECACHE_OVERRIDE="$BUILD_CACHE/clang" \
XDG_CACHE_HOME="$BUILD_CACHE/swiftpm" \
/usr/bin/swiftc -target arm64-apple-macosx27.0 -framework AppKit \
    "$PROJECT_ROOT/macos/CreateIcon.swift" -o "$ICON_RENDERER"
"$ICON_RENDERER" "$ICONSET"
/usr/bin/sips -z 152 152 "$ICONSET/icon_512x512@2x.png" \
    --out "$IOS_ROOT/Resources/AppIcon76x76@2x.png" >/dev/null
/usr/bin/sips -z 167 167 "$ICONSET/icon_512x512@2x.png" \
    --out "$IOS_ROOT/Resources/AppIcon83.5x83.5@2x.png" >/dev/null
"$PYTHON" "$PROJECT_ROOT/scripts/export-ios-species.py" \
    "$PROJECT_ROOT/data/pokemon_species_names.csv" \
    "$IOS_ROOT/layout/usr/share/pogo-organizer/species-zh-Hant.txt"

cd "$IOS_ROOT"

CLANG_MODULE_CACHE_PATH="$BUILD_CACHE/clang" \
SWIFTPM_MODULECACHE_OVERRIDE="$BUILD_CACHE/clang" \
XDG_CACHE_HOME="$BUILD_CACHE/swiftpm" \
make clean package FINALPACKAGE=1 THEOS="$THEOS_ROOT"

PACKAGE_VERSION="$(sed -n 's/^Version:[[:space:]]*//p' "$IOS_ROOT/control" | head -n 1)"
PACKAGE="$IOS_ROOT/packages/com.tonytan.pogo-organizer_${PACKAGE_VERSION}_iphoneos-arm64.deb"
if [[ ! -f "$PACKAGE" ]]; then
    print -u2 "The build completed without producing $PACKAGE"
    exit 1
fi

/usr/bin/shasum -a 256 "$PACKAGE"
"$PYTHON" "$PROJECT_ROOT/scripts/verify-ios-package.py" "$PACKAGE"
print "Built: $PACKAGE"
