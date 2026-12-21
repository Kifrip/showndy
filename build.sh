#!/bin/bash
set -euo pipefail

# Run from any directory. VERSION/BUILD_NUMBER are optional for local builds.
ROOT="$(cd "$(dirname "$0")" && pwd -P)"
cd "$ROOT"
BUILD_NUMBER="${BUILD_NUMBER:-${GITHUB_RUN_NUMBER:-1}}"
[[ "$BUILD_NUMBER" =~ ^[1-9][0-9]{0,8}$ ]] || { echo 'Invalid BUILD_NUMBER.' >&2; exit 1; }
VERSION="${VERSION:-1.2.$((BUILD_NUMBER - 1))}"
[[ "$VERSION" == "1.2.$((BUILD_NUMBER - 1))" ]] || {
  echo 'VERSION must be 1.2.(BUILD_NUMBER - 1).' >&2; exit 1;
}
[[ "$(uname -s)" == Darwin ]] || { echo 'Building requires macOS.' >&2; exit 1; }
for input in Resources/Info.plist Resources/Showndy.icns Resources/devops-wizards.svg; do
  [[ -f "$input" && -s "$input" && ! -L "$input" ]] || { echo "Missing regular input: $input" >&2; exit 1; }
done
shopt -s nullglob
SOURCES=(Sources/*.swift)
(( ${#SOURCES[@]} > 0 )) || { echo 'No Sources/*.swift files found.' >&2; exit 1; }
[[ ! -L build ]] || { echo 'Refusing a symlinked build directory.' >&2; exit 1; }
mkdir -p build
WORK="$(mktemp -d "$ROOT/build/.showndy-build.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
APP="$WORK/Showndy.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$ROOT/build/module-cache"
SDK="$(xcrun --sdk macosx --show-sdk-path)"

for arch in arm64 x86_64; do
  xcrun swiftc -swift-version 5 -O -module-name Showndy \
    -sdk "$SDK" -target "$arch-apple-macos15.0" \
    -module-cache-path "$ROOT/build/module-cache" \
    -file-compilation-dir /Showndy \
    -file-prefix-map "$ROOT=/Showndy" -debug-prefix-map "$ROOT=/Showndy" \
    -framework AppKit -framework AVFoundation -framework ScreenCaptureKit \
    "${SOURCES[@]}" -o "$WORK/Showndy-$arch"
done
xcrun lipo -create "$WORK/Showndy-arm64" "$WORK/Showndy-x86_64" \
  -output "$APP/Contents/MacOS/Showndy"
xcrun strip -S "$APP/Contents/MacOS/Showndy"
xcrun lipo "$APP/Contents/MacOS/Showndy" -verify_arch arm64 x86_64

COPYFILE_DISABLE=1 cp Resources/Info.plist "$APP/Contents/Info.plist"
COPYFILE_DISABLE=1 cp Resources/Showndy.icns Resources/devops-wizards.svg "$APP/Contents/Resources/"
plutil -replace CFBundleShortVersionString -string "$VERSION" "$APP/Contents/Info.plist"
plutil -replace CFBundleVersion -string "$BUILD_NUMBER" "$APP/Contents/Info.plist"
plutil -replace CFBundleExecutable -string Showndy "$APP/Contents/Info.plist"
plutil -replace CFBundleName -string Showndy "$APP/Contents/Info.plist"
plutil -replace CFBundleDisplayName -string Showndy "$APP/Contents/Info.plist"
plutil -replace CFBundleIconFile -string Showndy "$APP/Contents/Info.plist"
plutil -replace LSMinimumSystemVersion -string 15.0 "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"
plutil -lint "$APP/Contents/Info.plist"

# Remap compiler paths and reject leaked local/runner paths before signing.
LC_ALL=C /usr/bin/strings -a "$APP/Contents/MacOS/Showndy" > "$WORK/binary-strings.txt"
for private_path in "$ROOT" "${HOME:-/Users/}" /Users/ /home/runner/; do
  if /usr/bin/grep -F "$private_path" "$WORK/binary-strings.txt" > /dev/null; then
    echo 'The executable contains a private build path; refusing to package it.' >&2
    exit 1
  fi
done
find "$APP" -type d -exec chmod 755 {} +
find "$APP" -type f -exec chmod 644 {} +
chmod 755 "$APP/Contents/MacOS/Showndy"
xattr -cr "$APP"
codesign --force --sign - --timestamp=none "$APP"
codesign --verify --deep --strict --verbose=2 "$APP"
# Some macOS hosts immediately recreate this protected OS bookkeeping attribute
# even after xattr -cr. It is not distributed (ditto --noextattr in packaging).
ATTRIBUTES="$(xattr -r "$APP" | sed '/: com\.apple\.provenance$/d')"
[[ -z "$ATTRIBUTES" ]] || {
  echo 'Unexpected app extended attributes.' >&2; exit 1;
}

# Only replace the generated app after all validation succeeds. The cleanup trap
# touches the mktemp directory only, including any previous generated app.
if [[ -e build/Showndy.app || -L build/Showndy.app ]]; then
  mv build/Showndy.app "$WORK/previous.app"
fi
mv "$APP" build/Showndy.app
printf 'Built %s/build/Showndy.app (version %s, build %s; arm64 + x86_64)\n' "$ROOT" "$VERSION" "$BUILD_NUMBER"
