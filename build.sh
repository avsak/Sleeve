#!/bin/bash
# Builds Sleeve.app.
#   ./build.sh            — Xcode if it is installed, SwiftPM otherwise
#   ./build.sh spm        — force SwiftPM (Command Line Tools are enough)
set -euo pipefail

cd "$(dirname "$0")"

APP="Sleeve.app"
MODE="${1:-auto}"
XCODE="/Applications/Xcode.app/Contents/Developer"

if [[ "$MODE" != "spm" && -d "$XCODE" ]]; then
  echo "==> Building with Xcode"
  # The exit code comes from xcodebuild rather than from the grep at the end of the
  # pipeline, or a failed build would look successful.
  set +e
  DEVELOPER_DIR="$XCODE" xcodebuild \
    -project Sleeve.xcodeproj \
    -scheme Sleeve \
    -configuration Release \
    -derivedDataPath .build/xcode \
    build | grep -E '^\*\*|error:|warning:'
  STATUS=${PIPESTATUS[0]}
  set -e
  [[ $STATUS -eq 0 ]] || { echo "Build failed (xcodebuild: $STATUS)"; exit 1; }

  BUILT=".build/xcode/Build/Products/Release/$APP"
  # The bundle folder survives a failed build — check the executable instead.
  [[ -x "$BUILT/Contents/MacOS/Sleeve" ]] || { echo "Build failed: no executable"; exit 1; }
  rm -rf "$APP"
  cp -R "$BUILT" "$APP"
else
  echo "==> Building with SwiftPM"
  swift build -c release
  BIN="$(swift build -c release --show-bin-path)/Sleeve"

  rm -rf "$APP"
  mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
  cp "$BIN" "$APP/Contents/MacOS/Sleeve"
  cp Resources/Info.plist "$APP/Contents/Info.plist"
  cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
  cp Resources/MenuIcon.png Resources/MenuIcon@2x.png "$APP/Contents/Resources/"
  printf 'APPL????' > "$APP/Contents/PkgInfo"
  codesign --force --sign - "$APP" >/dev/null 2>&1 || \
    echo "    warning: could not sign"
fi

echo "==> Done: $(pwd)/$APP"
echo "    Run:     open $APP"
echo "    Install: cp -R $APP /Applications/"
