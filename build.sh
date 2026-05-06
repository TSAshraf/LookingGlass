#!/bin/bash
# Builds LookingGlass.app into ./build without requiring Xcode (just Command Line Tools).
set -euo pipefail

APP_NAME="LookingGlass"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SOURCE_ROOT="$SCRIPT_DIR/$APP_NAME"
BUILD_DIR="$SCRIPT_DIR/build"
APP_BUNDLE="$BUILD_DIR/$APP_NAME.app"
CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

if ! command -v swiftc >/dev/null 2>&1; then
    echo "swiftc not found. Install Xcode Command Line Tools:"
    echo "  xcode-select --install"
    exit 1
fi

echo "==> Cleaning build directory"
rm -rf "$BUILD_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

echo "==> Compiling Swift sources"
SWIFT_FILES=()
while IFS= read -r -d '' file; do
    SWIFT_FILES+=("$file")
done < <(find "$SOURCE_ROOT" -name "*.swift" -print0)

swiftc -O \
    -framework AppKit \
    -framework SwiftUI \
    -framework AVFoundation \
    -framework Photos \
    -framework Combine \
    -framework Carbon \
    -framework ServiceManagement \
    -o "$MACOS_DIR/$APP_NAME" \
    "${SWIFT_FILES[@]}"

echo "==> Copying Info.plist"
cp "$SOURCE_ROOT/Info.plist" "$CONTENTS_DIR/Info.plist"

echo "==> Writing PkgInfo"
printf "APPL????" > "$CONTENTS_DIR/PkgInfo"

echo "==> Ad-hoc code signing"
codesign --force --deep --sign - --entitlements "$SOURCE_ROOT/LookingGlass.entitlements" "$APP_BUNDLE"

echo ""
echo "Built: $APP_BUNDLE"
echo "Run:   open '$APP_BUNDLE'"
