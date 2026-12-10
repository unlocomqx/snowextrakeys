#!/usr/bin/env bash
set -euo pipefail

APP="${HOME}/Library/Application Support/Steam/steamapps/common/SnowRunner/SnowRunner.app"
MODE=install
for arg in "$@"; do
  case "$arg" in
    --uninstall) MODE=uninstall ;;
    *) APP="$arg" ;;
  esac
done

FW="$APP/Contents/Frameworks"
LIB="$FW/lib_MR2_SpinTires.dylib"
NEXT="$FW/lib_MR2_SpinTires_extrakeys_next.dylib"
LEGACY_NEXT="$FW/lib_MR2_SpinTires_snowcam_next.dylib"
SRC="$(cd "$(dirname "$0")" && pwd)/lib_MR2_SpinTires.dylib"

is_ours() { grep -qE "(SnowExtraKeys|SnowCamReset) loaded \(macOS\)" "$1" 2>/dev/null; }

if [ ! -f "$LIB" ]; then
  echo "Game library not found: $LIB"
  echo "Usage: $0 [path/to/SnowRunner.app] [--uninstall]"
  exit 1
fi

if pgrep -xq SnowRunner; then
  echo "Close SnowRunner first."
  exit 1
fi

if is_ours "$LIB" && [ ! -f "$NEXT" ] && [ -f "$LEGACY_NEXT" ]; then
  mv -f "$LEGACY_NEXT" "$NEXT"
fi

if [ "$MODE" = uninstall ]; then
  if ! is_ours "$LIB"; then
    echo "SnowExtraKeys is not installed."
    exit 0
  fi
  [ -f "$NEXT" ] || { echo "Backup missing: $NEXT. Verify game files in Steam."; exit 1; }
  mv -f "$NEXT" "$LIB"
  echo "SnowExtraKeys removed."
  exit 0
fi

[ -f "$SRC" ] || { echo "Missing $SRC"; exit 1; }

if is_ours "$LIB"; then
  [ -f "$NEXT" ] || { echo "Backup missing: $NEXT. Verify game files in Steam, then run this again."; exit 1; }
else
  mv -f "$LIB" "$NEXT"
fi

cp -f "$SRC" "$LIB"
xattr -d com.apple.quarantine "$LIB" 2>/dev/null || true
codesign -f -s - "$LIB" >/dev/null 2>&1 || true
echo "SnowExtraKeys installed into $FW"
echo "Run this again after every game update."
