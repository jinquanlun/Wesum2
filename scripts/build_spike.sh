#!/usr/bin/env bash
# 构建 P0-2 的 DemoHarness unsigned IPA。
# 用法：scripts/build_spike.sh [输出 ipa 路径]
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
HARNESS="$ROOT_DIR/spike/DemoHarness"
OUT_IPA="${1:-$HARNESS/dist/Wesum2Spike-unsigned.ipa}"

if command -v xcodegen >/dev/null 2>&1; then
  (cd "$HARNESS" && xcodegen generate)
elif [ -x /opt/homebrew/bin/xcodegen ]; then
  (cd "$HARNESS" && /opt/homebrew/bin/xcodegen generate)
fi

(cd "$HARNESS" && xcodebuild \
  -project DemoHarness.xcodeproj \
  -scheme DemoHarness \
  -configuration Release \
  -sdk iphoneos \
  -destination 'generic/platform=iOS' \
  -derivedDataPath "$HARNESS/build" \
  CODE_SIGNING_ALLOWED=NO \
  build)

APP_PATH="$HARNESS/build/Build/Products/Release-iphoneos/Wesum2Spike.app"
if [ ! -d "$APP_PATH" ]; then
  echo "Error: built app not found at $APP_PATH" >&2
  exit 1
fi

rm -rf "$HARNESS/ipa"
mkdir -p "$HARNESS/ipa/Payload" "$HARNESS/dist"
cp -R "$APP_PATH" "$HARNESS/ipa/Payload/"
rm -f "$OUT_IPA"
(cd "$HARNESS/ipa" && zip -qry "$OUT_IPA" Payload)
echo "Done: $OUT_IPA"
ls -lh "$OUT_IPA"
