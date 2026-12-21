#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
TEST_ROOT="$(mktemp -d "$PWD/build/tests.XXXXXX")"
trap 'rm -rf "$TEST_ROOT"' EXIT
SDK="$(xcrun --sdk macosx --show-sdk-path)"
ARCH="$(uname -m)"
# This tool is used only to create tiny synthetic fixtures, never by the app.
FIXTURE_TOOL="$(command -v ffmpeg || true)"
if [[ -z "$FIXTURE_TOOL" ]]; then
  printf 'Offline tests require ffmpeg for synthetic fixtures only.\n' >&2
  exit 1
fi
"$FIXTURE_TOOL" -nostdin -hide_banner -loglevel error -f lavfi -i 'color=c=navy:s=64x64:r=10:d=1' \
  -an -c:v libx264 -pix_fmt yuv420p "$TEST_ROOT/silent.mp4"
"$FIXTURE_TOOL" -nostdin -hide_banner -loglevel error -i "$TEST_ROOT/silent.mp4" \
  -f lavfi -i 'sine=frequency=440:sample_rate=48000:duration=1' \
  -f lavfi -i 'sine=frequency=880:sample_rate=48000:duration=1' \
  -map 0:v:0 -map 1:a:0 -map 2:a:0 -c:v copy -c:a aac -b:a 96k "$TEST_ROOT/voice fixture Ω.mp4"
for TEST in ClipProcessor ClipDelivery; do
  xcrun swiftc -swift-version 5 -parse-as-library -sdk "$SDK" -target "$ARCH-apple-macos15.0" \
    -framework AVFoundation Sources/ClipProcessor.swift Sources/ClipDelivery.swift "Tests/${TEST}Tests.swift" -o "$TEST_ROOT/$TEST"
  "$TEST_ROOT/$TEST" "$TEST_ROOT"
done
xcrun swiftc -swift-version 5 -sdk "$SDK" -target "$ARCH-apple-macos15.0" \
  Sources/RecordingHUDState.swift Tests/RecordingHUDTests.swift -o "$TEST_ROOT/RecordingHUD"
"$TEST_ROOT/RecordingHUD"
