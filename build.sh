#!/bin/bash
# Builds AmiCopy.saver (universal arm64 + x86_64) into ./build
set -euo pipefail
cd "$(dirname "$0")"
OUT=build
SAVER="$OUT/AmiCopy.saver"
rm -rf "$OUT"; mkdir -p "$OUT/obj" "$SAVER/Contents/MacOS" "$SAVER/Contents/Resources"

for ARCH in arm64 x86_64; do
  T="$ARCH-apple-macos13.0"
  for c in Sources/*.c; do
    clang -c -O2 -target "$T" -ISources "$c" -o "$OUT/obj/$(basename "$c" .c)-$ARCH.o"
  done
  swiftc -O -swift-version 5 -target "$T" -parse-as-library -module-name AmiCopy \
    -import-objc-header Sources/SensorBridge.h \
    Sources/*.swift "$OUT"/obj/*-"$ARCH".o \
    -framework ScreenSaver -framework AppKit -framework AVFoundation -framework IOKit -framework CoreFoundation \
    -Xlinker -bundle -o "$OUT/obj/AmiCopy-$ARCH"
done
lipo -create "$OUT/obj/AmiCopy-arm64" "$OUT/obj/AmiCopy-x86_64" -output "$SAVER/Contents/MacOS/AmiCopy"
cp Resources/Info.plist "$SAVER/Contents/Info.plist"
[ -f Resources/thumbnail.png ] && cp Resources/thumbnail*.png "$SAVER/Contents/Resources/"
cp -R Resources/Sounds "$SAVER/Contents/Resources/"
codesign --force --deep -s - "$SAVER"

swiftc -O -swift-version 5 Tools/Preview.swift -framework ScreenSaver -framework AppKit -o "$OUT/Preview"
echo "Built $SAVER"
