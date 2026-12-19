#!/bin/sh
# Export all desktop examples from synthetic data without screen capture,
# keystrokes, a microphone or a live model. Use from the repository root.
set -eu

ROOT=$(cd "$(dirname "$0")/../.." && pwd)
DEST=${1:-"$ROOT/.scratch/seeddive-views"}
mkdir -p "$DEST"
DEST=$(cd "$DEST" && pwd)
STUB=$(mktemp -d)
trap 'rm -rf "$STUB"' EXIT
trap 'exit 130' INT TERM

cd "$ROOT"
swift build --package-path app --product FreefallApp
swift build --package-path app --product FixtureApp
swift build --package-path app --product seeddive-client
BIN=$(swift build --package-path app --show-bin-path)
export HOME="$STUB" CFFIXED_USER_HOME="$STUB"
export FREEFALL_KEYCHAIN_SERVICE="com.starixs.SeedDive.preview"
for lang in zh-Hans en; do
  export SEEDDIVE_LANGUAGE="$lang"
  "$BIN/FreefallApp" --render-onboarding "$DEST/$lang/setup"
  "$BIN/FreefallApp" --render-catalog "$DEST/$lang/views"
done
mkdir -p "$DEST/annotations"
"$BIN/FixtureApp" --render "$DEST/annotations/fixture-light.png"
"$BIN/FixtureApp" --render "$DEST/annotations/fixture-dark.png" --dark
"$BIN/seeddive-client" draw-shots --fixture "$DEST/annotations/fixture-light.png" \
  --fixture-dark "$DEST/annotations/fixture-dark.png" --out "$DEST/annotations"
