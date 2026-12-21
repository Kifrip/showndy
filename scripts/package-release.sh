#!/bin/bash
set -euo pipefail

# Package an already-built app; use the same VERSION/BUILD_NUMBER as build.sh.
ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
cd "$ROOT"
BUILD_NUMBER="${BUILD_NUMBER:-${GITHUB_RUN_NUMBER:-1}}"
[[ "$BUILD_NUMBER" =~ ^[1-9][0-9]{0,8}$ ]] || { echo 'Invalid BUILD_NUMBER.' >&2; exit 1; }
VERSION="${VERSION:-1.2.$((BUILD_NUMBER - 1))}"
[[ "$VERSION" == "1.2.$((BUILD_NUMBER - 1))" ]] || {
  echo 'VERSION must be 1.2.(BUILD_NUMBER - 1).' >&2; exit 1;
}
APP="$ROOT/build/Showndy.app"
[[ -d "$APP" && ! -L "$APP" && ! -L build ]] || { echo 'Build Showndy.app first.' >&2; exit 1; }
[[ ! -L dist ]] || { echo 'Refusing a symlinked dist directory.' >&2; exit 1; }
mkdir -p dist
WORK="$(mktemp -d "$ROOT/dist/.showndy-package.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
ASSET="Showndy-$VERSION-universal.zip"

verify_app() {
  local app="$1"
  [[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")" == "$VERSION" ]]
  [[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$app/Contents/Info.plist")" == "$BUILD_NUMBER" ]]
  [[ -s "$app/Contents/Resources/Showndy.icns" && -s "$app/Contents/Resources/devops-wizards.svg" ]]
  # macOS may recreate protected provenance on extraction; all other xattrs
  # must be absent, and no xattrs (including provenance) are archived below.
  [[ -z "$(xattr -r "$app" | sed '/: com\.apple\.provenance$/d')" ]]
  xcrun lipo "$app/Contents/MacOS/Showndy" -verify_arch arm64 x86_64
  codesign --verify --deep --strict --verbose=2 "$app"
}
verify_app "$APP"

# ZIP the complete bundle, including _CodeSignature. Never zip the bare binary
# or use the Actions artifact service directly on the .app directory.
ditto -c -k --keepParent --norsrc --noextattr --noqtn "$APP" "$WORK/$ASSET"
/usr/bin/zipinfo -1 "$WORK/$ASSET" > "$WORK/zip-entries.txt"
if /usr/bin/grep -E '(^|/)__MACOSX(/|$)|(^|/)\._' "$WORK/zip-entries.txt" > /dev/null; then
  echo 'Unexpected AppleDouble metadata in ZIP.' >&2; exit 1;
fi
mkdir "$WORK/extracted"
ditto -x -k --noextattr --noqtn "$WORK/$ASSET" "$WORK/extracted"
verify_app "$WORK/extracted/Showndy.app"
diff -qr "$APP" "$WORK/extracted/Showndy.app"
(
  cd "$WORK"
  shasum -a 256 "$ASSET" > "$ASSET.sha256"
  shasum -a 256 --check "$ASSET.sha256"
)
mv -f "$WORK/$ASSET" "$WORK/$ASSET.sha256" "$ROOT/dist/"
printf 'Packaged %s/dist/%s and %s.sha256\n' "$ROOT" "$ASSET" "$ASSET"
