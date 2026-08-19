#!/usr/bin/env bash
# make-app.sh — pakker den byggede binær som en rigtig FTPmote.app.
#
# LSUIElement = true gør at appen ikke får dock-ikon og ikke optræder i
# ⌘-Tab — den lever kun i menubaren.
#
# Brug:
#   ./Scripts/make-app.sh            # release-build, signeres ad-hoc
#   ./Scripts/make-app.sh --debug    # brug debug-binæren i stedet
#   ./Scripts/make-app.sh --install  # læg den i /Applications
#   ./Scripts/make-app.sh --open     # åbn appen når den er bygget

set -euo pipefail

cd "$(dirname "$0")/.."

CONFIG=release
OPEN=0
INSTALL=0
for arg in "$@"; do
  case "$arg" in
    --debug) CONFIG=debug ;;
    --open) OPEN=1 ;;
    --install) INSTALL=1 ;;
    -h|--help) sed -n '2,13p' "$0"; exit 0 ;;
    *) echo "Ukendt flag: $arg" >&2; exit 2 ;;
  esac
done

APP_NAME="FTPmote"
BUNDLE_ID="dk.ftpmote.FTPmote"
VERSION="1.0"
BUILD_DIR=".build/$CONFIG"
APP="build/$APP_NAME.app"

echo "==> Bygger ($CONFIG)"
swift build -c "$CONFIG"

BINARY="$BUILD_DIR/FTPmote"
[ -x "$BINARY" ] || { echo "Fandt ikke binæren på $BINARY" >&2; exit 1; }

echo "==> Samler $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

cp "$BINARY" "$APP/Contents/MacOS/$APP_NAME"

# App-ikonet tegnes i kode. Generér det hvis .icns-filen ikke findes endnu.
if [ ! -f Resources/AppIcon.icns ]; then
  echo "==> AppIcon.icns mangler, genererer"
  ./Scripts/make-icon.sh
fi
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

printf 'APPL????' > "$APP/Contents/PkgInfo"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>                  <string>$APP_NAME</string>
    <key>CFBundleDisplayName</key>           <string>FTPmote</string>
    <key>CFBundleExecutable</key>            <string>$APP_NAME</string>
    <key>CFBundleIdentifier</key>            <string>$BUNDLE_ID</string>
    <key>CFBundlePackageType</key>           <string>APPL</string>
    <key>CFBundleShortVersionString</key>    <string>$VERSION</string>
    <key>CFBundleVersion</key>               <string>$VERSION</string>
    <key>CFBundleInfoDictionaryVersion</key> <string>6.0</string>
    <key>CFBundleIconFile</key>              <string>AppIcon</string>
    <key>CFBundleIconName</key>              <string>AppIcon</string>
    <key>LSMinimumSystemVersion</key>        <string>14.0</string>

    <!-- Ingen dock-ikon, intet ⌘-Tab: appen lever kun i menubaren. -->
    <key>LSUIElement</key>                   <true/>

    <key>NSApplicationCategoryType</key>     <string>public.app-category.utilities</string>
    <key>NSHighResolutionCapable</key>       <true/>
    <key>NSHumanReadableCopyright</key>
    <string>Til personligt brug.</string>
</dict>
</plist>
PLIST

# Ad-hoc signering. Ingen entitlements-fil og ingen sandbox — så beholder
# processen fri netværksadgang og kan læse de mapper brugeren peger på.
echo "==> Signerer ad-hoc"
codesign --force --sign - --timestamp=none "$APP"
codesign --verify --verbose=1 "$APP" 2>&1 | sed 's/^/    /'

echo "==> Færdig: $APP"

if [ "$INSTALL" -eq 1 ]; then
  # Den kørende kopi skal lukkes først, ellers ender vi med to ikoner i
  # menubaren og en halvt overskrevet bundle.
  pkill -f "$APP_NAME.app/Contents/MacOS/$APP_NAME" 2>/dev/null || true
  rm -rf "/Applications/$APP_NAME.app"
  cp -R "$APP" /Applications/
  echo "==> Installeret i /Applications/$APP_NAME.app"
  TARGET="/Applications/$APP_NAME.app"
else
  echo "    Installér den med:  ./Scripts/make-app.sh --install"
  TARGET="$APP"
fi

if [ "$OPEN" -eq 1 ]; then
  echo "==> Åbner $TARGET"
  # Lige efter at bundlen er udskiftet kan Launch Services stadig holde på den
  # gamle og svare -600 (procNotFound). Et enkelt genforsøg er nok.
  if ! open "$TARGET" 2>/dev/null; then
    sleep 2
    open "$TARGET"
  fi
fi
