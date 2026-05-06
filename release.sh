#!/bin/bash
# Builds LookingGlass at the given version and produces a zip ready for GitHub Releases.
#
# Usage:    ./release.sh <version>
# Example:  ./release.sh 1.0.1
#
# After this finishes, upload the zip in the GitHub release UI, or run:
#   gh release create v<version> build/LookingGlass-<version>.zip --title <version> --notes "..."
set -euo pipefail

if [ $# -ne 1 ]; then
    echo "Usage: $0 <version>"
    echo "Example: $0 1.0.1"
    exit 1
fi

VERSION="$1"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
INFO_PLIST="$SCRIPT_DIR/LookingGlass/Info.plist"

echo "==> Setting version to $VERSION in Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$INFO_PLIST"

# Bump CFBundleVersion (build number) too — monotonic integer.
CURRENT_BUILD="$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$INFO_PLIST")"
NEXT_BUILD=$((CURRENT_BUILD + 1))
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $NEXT_BUILD" "$INFO_PLIST"
echo "    CFBundleShortVersionString = $VERSION"
echo "    CFBundleVersion            = $NEXT_BUILD"

"$SCRIPT_DIR/build.sh"

ZIP_PATH="$SCRIPT_DIR/build/LookingGlass-$VERSION.zip"
echo "==> Creating zip at $ZIP_PATH"
ditto -c -k --sequesterRsrc --keepParent \
    "$SCRIPT_DIR/build/LookingGlass.app" \
    "$ZIP_PATH"

echo ""
echo "Release ready: $ZIP_PATH"
echo ""

# Detect the GitHub repo from the git remote so this script isn't tied to one user.
REPO_PATH=$(git -C "$SCRIPT_DIR" remote get-url origin 2>/dev/null \
    | sed -E 's|^git@github\.com:|https://github.com/|; s|\.git$||' \
    | sed -E 's|^https://github\.com/||' || true)

if [ -n "${REPO_PATH:-}" ]; then
    echo "Upload via the GitHub UI at https://github.com/$REPO_PATH/releases/new"
    echo "or run:"
    echo "  gh release create v$VERSION '$ZIP_PATH' --title '$VERSION' --notes 'Release notes…'"
else
    echo "Upload to your repo's GitHub Releases page, or run:"
    echo "  gh release create v$VERSION '$ZIP_PATH' --title '$VERSION' --notes 'Release notes…'"
fi
