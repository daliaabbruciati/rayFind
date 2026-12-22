#!/usr/bin/env bash
# Builds RayFind.app from source.
#   ./scripts/build.sh            -> builds build/RayFind.app and launches it
#   ./scripts/build.sh --install  -> copies to /Applications and launches it
set -euo pipefail
cd "$(dirname "$0")/.."

APP_NAME="RayFind"
CONFIG="release"

echo "Building $APP_NAME ($CONFIG)..."
swift build -c "$CONFIG" --product "$APP_NAME"

BIN_PATH="$(swift build -c "$CONFIG" --show-bin-path)/$APP_NAME"
APP_DIR="build/$APP_NAME.app"

rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"
cp "$BIN_PATH" "$APP_DIR/Contents/MacOS/$APP_NAME"
cp "Resources/Info.plist" "$APP_DIR/Contents/Info.plist"
if [ -f "Resources/AppIcon.icns" ]; then
    cp "Resources/AppIcon.icns" "$APP_DIR/Contents/Resources/AppIcon.icns"
fi

# Ad-hoc signature: enough to run locally and to keep TCC permissions stable.
codesign --force --sign - "$APP_DIR" >/dev/null 2>&1 || true

if [[ "${1:-}" == "--install" ]]; then
    TARGET="/Applications/$APP_NAME.app"
    echo "Installing to $TARGET..."
    rm -rf "$TARGET"
    cp -R "$APP_DIR" "$TARGET"
    echo "Done. Launching $TARGET"
    open "$TARGET"
else
    echo "Done. Launching $APP_DIR"
    open "$APP_DIR"
fi
