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
  local app="$1" attributes
  # Explicit returns also protect callers on macOS's older Bash 3.2, whose
  # errexit behavior inside functions differs from current Bash versions.
  [[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")" == "$VERSION" ]] || {
    echo 'App version does not match VERSION.' >&2; return 1;
  }
  [[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$app/Contents/Info.plist")" == "$BUILD_NUMBER" ]] || {
    echo 'App build does not match BUILD_NUMBER.' >&2; return 1;
  }
  [[ -s "$app/Contents/Resources/Showndy.icns" && -s "$app/Contents/Resources/devops-wizards.svg" ]] || {
    echo 'Required bundled resources are missing.' >&2; return 1;
  }
  # macOS may recreate protected provenance on extraction; all other xattrs
  # must be absent, and no xattrs (including provenance) are archived below.
  attributes="$(xattr -r "$app" | sed '/: com\.apple\.provenance$/d')" || return 1
  [[ -z "$attributes" ]] || { echo 'Unexpected app extended attributes.' >&2; return 1; }
  xcrun lipo "$app/Contents/MacOS/Showndy" -verify_arch arm64 x86_64 || return 1
  codesign --verify --deep --strict --verbose=2 "$app" || return 1
}
verify_app "$APP" || exit 1

# ZIP the complete bundle, including _CodeSignature. Never zip the bare binary
# or use the Actions artifact service directly on the .app directory.
ditto -c -k --keepParent --norsrc --noextattr --noqtn "$APP" "$WORK/$ASSET"
/usr/bin/zipinfo -1 "$WORK/$ASSET" > "$WORK/zip-entries.txt"
if /usr/bin/grep -E '(^|/)__MACOSX(/|$)|(^|/)\._' "$WORK/zip-entries.txt" > /dev/null; then
  echo 'Unexpected AppleDouble metadata in ZIP.' >&2; exit 1;
fi
mkdir "$WORK/extracted"
ditto -x -k --noextattr --noqtn "$WORK/$ASSET" "$WORK/extracted"
verify_app "$WORK/extracted/Showndy.app" || exit 1
diff -qr "$APP" "$WORK/extracted/Showndy.app"
(
  cd "$WORK"
  shasum -a 256 "$ASSET" > "$ASSET.sha256"
  shasum -a 256 --check "$ASSET.sha256"
)
mv -f "$WORK/$ASSET" "$WORK/$ASSET.sha256" "$ROOT/dist/"
printf 'Packaged %s/dist/%s and %s.sha256\n' "$ROOT" "$ASSET" "$ASSET"
