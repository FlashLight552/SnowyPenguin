#!/usr/bin/env bash
# Builds dist/SnowyPenguin.app with Swift Package Manager.
# By default the app is built for the host architecture (native slice).
# Pass --universal to cross-build arm64 + x86_64 and combine them with lipo.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP="$ROOT/dist/SnowyPenguin.app"
UNIVERSAL=0

usage() {
    cat <<'EOF'
Usage: Scripts/build_app.sh [--universal]

  (no flags)   Build a release binary for the host architecture (recommended for CI).
  --universal  Build arm64 and x86_64 slices separately and merge them with lipo.
  -h, --help   Show this help.

Environment:
  MARKETING_VERSION  Optional override for CFBundleShortVersionString.
  BUILD_NUMBER       Optional override for CFBundleVersion.
EOF
}

for arg in "$@"; do
    case "$arg" in
        --universal) UNIVERSAL=1 ;;
        -h|--help) usage; exit 0 ;;
        *) echo "error: unknown argument: $arg" >&2; usage >&2; exit 2 ;;
    esac
done

echo "==> Repository: $ROOT"
echo "==> Host architecture: $(uname -m)"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

if [[ "$UNIVERSAL" -eq 1 ]]; then
    echo "==> Building universal slices (arm64 + x86_64)"
    build_slice() {
        local arch="$1"
        local scratch="$ROOT/.build/universal-$arch"
        # Keep build logs off stdout so command substitution only captures the bin path.
        swift build --package-path "$ROOT" -c release --arch "$arch" --scratch-path "$scratch" 1>&2
        swift build --package-path "$ROOT" -c release --arch "$arch" --scratch-path "$scratch" --show-bin-path
    }

    ARM_BIN_DIR="$(build_slice arm64)"
    X86_BIN_DIR="$(build_slice x86_64)"
    ARM_BIN="$ARM_BIN_DIR/SnowyPenguin"
    X86_BIN="$X86_BIN_DIR/SnowyPenguin"
    RESOURCE_BIN_DIR="$ARM_BIN_DIR"

    if [[ ! -x "$ARM_BIN" || ! -x "$X86_BIN" ]]; then
        echo "error: one of the architecture slices is missing ($ARM_BIN / $X86_BIN)" >&2
        exit 1
    fi
    lipo -create "$ARM_BIN" "$X86_BIN" -output "$APP/Contents/MacOS/SnowyPenguin"
    lipo -info "$APP/Contents/MacOS/SnowyPenguin"
else
    echo "==> Building release binary for host architecture"
    swift build --package-path "$ROOT" -c release
    BIN_DIR="$(swift build --package-path "$ROOT" -c release --show-bin-path)"
    cp "$BIN_DIR/SnowyPenguin" "$APP/Contents/MacOS/SnowyPenguin"
    lipo -info "$APP/Contents/MacOS/SnowyPenguin" || true
    RESOURCE_BIN_DIR="$BIN_DIR"
fi

chmod +x "$APP/Contents/MacOS/SnowyPenguin"
cp "$ROOT/Support/Info.plist" "$APP/Contents/Info.plist"

# Copy SwiftPM resource bundles (penguin sprite PNGs) into Contents/Resources so Bundle.module
# resolves them inside the packaged .app.
shopt -s nullglob
for bundle in "$RESOURCE_BIN_DIR"/*.bundle; do
    if [[ -d "$bundle" ]]; then
        echo "==> Copying resource bundle: $(basename "$bundle")"
        cp -R "$bundle" "$APP/Contents/Resources/"
    fi
done
shopt -u nullglob
SPRITE_DIR="$(find "$APP/Contents/Resources" -type d -name PenguinSprites -print -quit 2>/dev/null || true)"
if [[ -z "$SPRITE_DIR" || ! -d "$SPRITE_DIR" ]]; then
    echo "error: penguin sprite resource bundle was not copied into $APP/Contents/Resources" >&2
    exit 1
fi

if [[ -n "${MARKETING_VERSION:-}" ]]; then
    # Accept both "1.2.3" and a tag-like "v1.2.3"; the app version must stay numeric for the updater.
    VERSION_VALUE="${MARKETING_VERSION#v}"
    /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString ${VERSION_VALUE}" "$APP/Contents/Info.plist"
fi
if [[ -n "${BUILD_NUMBER:-}" ]]; then
    /usr/libexec/PlistBuddy -c "Set :CFBundleVersion ${BUILD_NUMBER}" "$APP/Contents/Info.plist"
fi

plutil -lint "$APP/Contents/Info.plist"

# Ad-hoc signing: enough for local runs and CI artifacts. Not notarized for distribution.
codesign --force --sign - "$APP"
codesign --verify --deep --strict --verbose=2 "$APP"

echo "==> Built: $APP"
echo "==> Executable: $(file "$APP/Contents/MacOS/SnowyPenguin")"
