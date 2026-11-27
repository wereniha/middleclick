#!/bin/bash
# Builds TrackpadMiddleDrag.app without Xcode, using only the Command Line
# Tools (xcode-select --install). Output: build/TrackpadMiddleDrag.app
#
# Usage: scripts/build.sh            # universal (arm64 + x86_64)
#        ARCHS=arm64 scripts/build.sh
set -euo pipefail

cd "$(dirname "$0")/.."
NAME=TrackpadMiddleDrag
SRC=$NAME
OUT=build
APP="$OUT/$NAME.app"
MIN=13.0
ARCHS=${ARCHS:-"arm64 x86_64"}

rm -rf "$APP" "$OUT/obj"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$OUT/obj"

SWIFT_FILES=(
  "$SRC/TrackpadMiddleDragApp.swift"
  "$SRC/AppController.swift"
  "$SRC/GestureEngine.swift"
  "$SRC/MouseEmulator.swift"
  "$SRC/EventFilter.swift"
  "$SRC/SystemChecks.swift"
  "$SRC/MenuView.swift"
  "$SRC/HelpView.swift"
  "$SRC/DiagnosticLog.swift"
)

BINARIES=()
for ARCH in $ARCHS; do
  echo "==> Building $ARCH"
  TARGET="$ARCH-apple-macos$MIN"
  clang -c -O2 -target "$TARGET" -Wall -Wextra "$SRC/MTBridge.c" -o "$OUT/obj/MTBridge-$ARCH.o"
  swiftc -O -wmo -parse-as-library \
    -target "$TARGET" \
    -import-objc-header "$SRC/$NAME-Bridging-Header.h" \
    -module-name "$NAME" \
    "${SWIFT_FILES[@]}" "$OUT/obj/MTBridge-$ARCH.o" \
    -framework AppKit -framework SwiftUI -framework ServiceManagement \
    -framework CoreFoundation -framework ApplicationServices -framework IOKit \
    -o "$OUT/obj/$NAME-$ARCH"
  BINARIES+=("$OUT/obj/$NAME-$ARCH")
done

lipo -create "${BINARIES[@]}" -output "$APP/Contents/MacOS/$NAME"

sed -e "s/\$(EXECUTABLE_NAME)/$NAME/" \
    -e "s/\$(PRODUCT_BUNDLE_IDENTIFIER)/local.$NAME/" \
    -e "s/\$(PRODUCT_NAME)/$NAME/" \
    -e "s/\$(MACOSX_DEPLOYMENT_TARGET)/$MIN/" \
    "$SRC/Info.plist" > "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"

# Ad-hoc signature ("Sign to Run Locally"). Required on Apple Silicon.
codesign --force --sign - --timestamp=none "$APP"
codesign --verify --verbose "$APP"

echo "==> Done: $APP"
lipo -info "$APP/Contents/MacOS/$NAME"
