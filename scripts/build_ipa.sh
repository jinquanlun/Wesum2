#!/usr/bin/env bash
# 一键构建 Wesum2（Wesum）unsigned IPA。
# 用法：scripts/build_ipa.sh [输出 ipa 路径]
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

OUT_IPA="${1:-$ROOT_DIR/Wesum-unsigned.ipa}"

if command -v xcodegen >/dev/null 2>&1; then
  echo "[1/4] Regenerating Wesum2.xcodeproj via XcodeGen..."
  xcodegen generate
elif [ -x /opt/homebrew/bin/xcodegen ]; then
  echo "[1/4] Regenerating Wesum2.xcodeproj via /opt/homebrew/bin/xcodegen..."
  /opt/homebrew/bin/xcodegen generate
else
  echo "[1/4] xcodegen not found, using committed Wesum2.xcodeproj"
fi

echo "[2/4] Resolving Swift packages..."
xcodebuild -project "$ROOT_DIR/Wesum2.xcodeproj" -scheme Wesum2 -resolvePackageDependencies >/dev/null

echo "[3/4] Building Release iOS app (unsigned)..."
xcodebuild \
  -project "$ROOT_DIR/Wesum2.xcodeproj" \
  -scheme Wesum2 \
  -configuration Release \
  -sdk iphoneos \
  -destination 'generic/platform=iOS' \
  -derivedDataPath "$ROOT_DIR/build" \
  CODE_SIGNING_ALLOWED=NO \
  build | tee /tmp/xcodebuild.log | grep -E "error:|BUILD"
BUILD_STATUS=${PIPESTATUS[0]}
if [ "$BUILD_STATUS" -ne 0 ]; then
  echo "xcodebuild FAILED (exit $BUILD_STATUS)!" >&2
  exit "$BUILD_STATUS"
fi

APP_PATH="$ROOT_DIR/build/Build/Products/Release-iphoneos/Wesum2.app"
if [ ! -d "$APP_PATH" ]; then
  echo "Error: built app not found at $APP_PATH" >&2
  exit 1
fi

echo "[4/4] Packaging IPA -> $OUT_IPA"
rm -rf "$ROOT_DIR/ipa"
mkdir -p "$ROOT_DIR/ipa/Payload"
cp -R "$APP_PATH" "$ROOT_DIR/ipa/Payload/Wesum2.app"
test -f "$ROOT_DIR/ipa/Payload/Wesum2.app/Wesum2" || { echo "Error: executable Payload/Wesum2.app/Wesum2 missing!" >&2; exit 1; }
chmod 755 "$ROOT_DIR/ipa/Payload/Wesum2.app/Wesum2"
ls -lh "$ROOT_DIR/ipa/Payload/Wesum2.app/Wesum2"
file "$ROOT_DIR/ipa/Payload/Wesum2.app/Wesum2"
plutil -p "$ROOT_DIR/ipa/Payload/Wesum2.app/Info.plist"
rm -f "$OUT_IPA"
(cd "$ROOT_DIR/ipa" && zip -qry "$OUT_IPA" Payload)
echo "Done! Built IPA:"
ls -lh "$OUT_IPA"
