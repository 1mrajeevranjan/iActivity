#!/usr/bin/env bash
# script/package.sh — the branded MishoraStudio installer DMG, signed and notarized.
#
#   bash script/package_dmg.sh path/to/Exported.app   package an app exported from Xcode
#   NOTARIZE=0 bash script/package_dmg.sh ...         layout trial, skips Apple's notary
#
# Writes dist/<App-Name>-<version>.dmg and its checksum. The window: MishoraStudio
# background (redraw with Packaging/make_dmg_background.py), Applications on the
# left, the app on the right, the app icon as the volume icon. Finder lays the
# window out, so it briefly opens on screen.
set -euo pipefail

IDENTITY="Developer ID Application: Rajeev Ranjan (SG8NYPLMNY)"
TEAM_ID="SG8NYPLMNY"
NOTARY_PROFILE="shiftos-notary"
NOTARIZE="${NOTARIZE:-1}"

# An exported .app may be given relative to the caller's directory.
APP_PATH=""
if [ -n "${1:-}" ]; then APP_PATH="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"; fi
cd "$(dirname "$0")/.."
ART="$PWD/packaging"

WORK="$(mktemp -d)"
VOLUME=""
PATHBAR=""
STATUSBAR=""
# Finder's path and status bars are global settings: hiding one on the
# installer window hides it in every Finder window, so put them back on exit.
finder_bar() { [ "$(defaults read com.apple.finder "$1" 2>/dev/null)" = 1 ] && echo true || echo false; }
cleanup() {
    if [ -n "$VOLUME" ]; then hdiutil detach "$VOLUME" -quiet 2>/dev/null || true; fi
    if [ -n "$PATHBAR" ]; then
        osascript >/dev/null 2>&1 <<OSA || echo "warning: could not restore Finder's path and status bars" >&2
tell application "Finder"
    set w to make new Finder window to (POSIX file "$WORK" as alias)
    set pathbar visible of w to $PATHBAR
    set statusbar visible of w to $STATUSBAR
    close w
end tell
OSA
    fi
    rm -rf "$WORK"
}
trap cleanup EXIT

notarize() { # <zip or dmg>
    xcrun notarytool submit "$1" --keychain-profile "$NOTARY_PROFILE" --wait | tee "$WORK/notary.log"
    grep -q "status: Accepted" "$WORK/notary.log" || { echo "error: notarization was not accepted" >&2; exit 1; }
}

[ -n "$APP_PATH" ] || { echo "usage: $0 path/to/Exported.app" >&2; exit 1; }
[ -d "$APP_PATH" ] || { echo "error: $APP_PATH not found" >&2; exit 1; }
codesign --verify --deep --strict "$APP_PATH"
# The App Store build has no updater: shipped as a download, it would never update again (1.2.2 did).
if [ ! -d "$APP_PATH/Contents/Frameworks/Sparkle.framework" ] ||
    [ -z "$(/usr/libexec/PlistBuddy -c "Print SUFeedURL" "$APP_PATH/Contents/Info.plist" 2>/dev/null)" ]; then
    echo "error: $APP_PATH cannot update itself. Run script/build_and_package.sh, which builds iActivityDirect." >&2
    exit 1
fi

NAME="$(basename "$APP_PATH" .app)"
VERSION="$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$APP_PATH/Contents/Info.plist")"
DMG="$PWD/dist/${NAME// /-}-$VERSION.dmg"
[ -e "/Volumes/$NAME" ] && { echo "error: eject the mounted $NAME disk first" >&2; exit 1; }

# The app carries its own ticket, so it opens offline once dragged out.
if [ "$NOTARIZE" = 1 ] && ! xcrun stapler validate "$APP_PATH" >/dev/null 2>&1; then
    echo "==> Notarizing $NAME.app"
    ditto -c -k --keepParent "$APP_PATH" "$WORK/app.zip"
    notarize "$WORK/app.zip"
    xcrun stapler staple "$APP_PATH"
fi

echo "==> Staging $NAME $VERSION"
mkdir -p "$WORK/stage/.background" "$PWD/dist"
ditto "$APP_PATH" "$WORK/stage/$NAME.app"
ln -s /Applications "$WORK/stage/Applications"
tiffutil -cathidpicheck "$ART/dmg-background.png" "$ART/dmg-background@2x.png" \
    -out "$WORK/stage/.background/background.tiff" >/dev/null 2>&1

# A writable image first, so Finder can save the window layout into it.
SIZE_MB=$(( $(du -sm "$WORK/stage" | cut -f1) + 20 ))
hdiutil create -quiet -volname "$NAME" -srcfolder "$WORK/stage" \
    -fs HFS+ -format UDRW -size "${SIZE_MB}m" "$WORK/rw.dmg"
PATHBAR=$(finder_bar ShowPathbar)
STATUSBAR=$(finder_bar ShowStatusBar)
hdiutil attach -quiet -readwrite -noverify -noautoopen "$WORK/rw.dmg"
VOLUME="/Volumes/$NAME"
# Finder learns of a new disk a moment after it mounts; asking sooner fails.
for _ in $(seq 1 20); do
    [ "$(osascript -e "tell application \"Finder\" to exists disk \"$NAME\"")" = true ] && break
    sleep 0.5
done

echo "==> Laying out the installer window"
# 640×400 pt of content under macOS's 32 pt title bar; the icons sit either side
# of the background's curve.
osascript >/dev/null <<OSA
tell application "Finder"
    set theDisk to disk "$NAME"
    set w to make new Finder window to theDisk
    set current view of w to icon view
    set toolbar visible of w to false
    set statusbar visible of w to false
    set bounds of w to {200, 120, 840, 552}
    close w
    -- View options set on the folder's first window are never saved.
    set w to make new Finder window to theDisk
    -- Size and bars are saved from this window: unset, Finder keeps its default width.
    set toolbar visible of w to false
    set pathbar visible of w to false
    set statusbar visible of w to false
    set bounds of w to {200, 120, 840, 552}
    set vo to icon view options of w
    set arrangement of vo to not arranged
    set icon size of vo to 128
    set text size of vo to 13
    set background picture of vo to file ".background:background.tiff" of theDisk
    set position of item "$NAME.app" of theDisk to {480, 190}
    set position of item "Applications" of theDisk to {160, 190}
    close w
end tell
OSA
# Finder holds the view options in memory until asked to update the disk.
# pBBk is the background's bookmark: once it is saved, so is the layout.
for _ in $(seq 1 15); do
    sleep 1
    osascript -e "tell application \"Finder\" to update disk \"$NAME\" without registering applications" >/dev/null
    grep -q pBBk "$VOLUME/.DS_Store" 2>/dev/null && break
done
grep -q pBBk "$VOLUME/.DS_Store" 2>/dev/null || { echo "error: Finder did not save the window layout" >&2; exit 1; }
# After Finder is done with the disk, which otherwise drops the icon.
cp "$APP_PATH/Contents/Resources/AppIcon.icns" "$VOLUME/.VolumeIcon.icns"
xcrun SetFile -a C "$VOLUME"
sync
hdiutil detach "$VOLUME" -quiet
VOLUME=""

echo "==> Compressing and signing $(basename "$DMG")"
rm -f "$DMG"
hdiutil convert -quiet "$WORK/rw.dmg" -format UDZO -imagekey zlib-level=9 -o "$DMG"
codesign --sign "$IDENTITY" --timestamp "$DMG"

if [ "$NOTARIZE" = 1 ]; then
    echo "==> Notarizing the DMG"
    notarize "$DMG"
    xcrun stapler staple "$DMG"
    spctl -a -t open --context context:primary-signature -vv "$DMG"
fi
(cd dist && shasum -a 256 "$(basename "$DMG")" > "$(basename "$DMG").sha256")
echo "Done: $DMG"
