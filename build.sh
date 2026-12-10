#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build dist
clang++ -std=c++20 -O2 -Wall -Wextra -fobjc-arc -fvisibility=hidden \
  -arch arm64 -arch x86_64 -mmacosx-version-min=11.0 \
  -dynamiclib -install_name @rpath/lib_MR2_SpinTires.dylib \
  -Wl,-exported_symbol,_main -Wl,-dead_strip -Wl,-x \
  -framework Foundation -framework AppKit -framework GameController \
  -o build/lib_MR2_SpinTires.dylib src/snowextrakeys.mm
cp build/lib_MR2_SpinTires.dylib install.sh README.md dist/
rm -f SnowExtraKeys-mac.zip
(cd dist && zip -qr ../SnowExtraKeys-mac.zip .)
echo "dist/ and SnowExtraKeys-mac.zip ready"
