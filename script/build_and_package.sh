#!/bin/bash
# Builds the direct-download iActivity.dmg (outside the Mac App Store).
# The Mac App Store build is archived and uploaded from Xcode: Product ▸ Archive ▸ Distribute App.
set -euo pipefail
cd "$(dirname "$0")/.."

APP_NAME="iActivity"
UPDATES_DIR="build/updates"
STAGING_DIR=".build/dmg_temp"
DERIVED=".build/xcode-dmg"
APP="$DERIVED/Build/Products/Release/$APP_NAME.app"

# Notarization needs a "Developer ID Application" certificate (Xcode ▸ Settings ▸ Accounts ▸
# Manage Certificates ▸ +) and a stored notarytool profile, created once with:
#   xcrun notarytool store-credentials iActivity-notary --apple-id <id> --team-id SG8NYPLMNY
# Website releases require this certificate and a notarization profile.
IDENTITY="${DEVELOPER_ID:-$(security find-identity -v -p codesigning \
    | grep -o '"Developer ID Application: [^"]*"' | head -1 | tr -d '"' || true)}"
NOTARY_PROFILE="${NOTARY_PROFILE:-iActivity-notary}"

if [[ -z "$IDENTITY" ]]; then
    echo "A Developer ID Application certificate is required. Use script/build_and_run.sh for local builds." >&2
    exit 1
fi
if ! xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" >/dev/null 2>&1; then
    echo "Set up the '$NOTARY_PROFILE' notarytool profile before packaging a website release." >&2
    exit 1
fi

echo "------------------------------------------"
echo "  iActivity Build & Packaging Utility     "
echo "------------------------------------------"

# 1. Universal Release build from the Xcode project. Not sandboxed: the direct-download build
#    keeps the process lists and Move-to-Applications that the sandbox rules out.
#    CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO keeps out get-task-allow, which notarization rejects.
echo "🏗️  Building $APP_NAME (Release, universal)..."
xcodebuild -project iActivity.xcodeproj -scheme iActivityDirect -configuration Release \
    -derivedDataPath "$DERIVED" -destination "generic/platform=macOS" -quiet \
    CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= CODE_SIGN_ENTITLEMENTS= \
    CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO \
    build

SPARKLE_BIN="$DERIVED/SourcePackages/artifacts/sparkle/Sparkle/bin"
PUBLIC_KEY="$("$SPARKLE_BIN/generate_keys" --account iActivity -p)"
BUNDLED_KEY="$(/usr/libexec/PlistBuddy -c 'Print SUPublicEDKey' "$APP/Contents/Info.plist")"
if [[ "$PUBLIC_KEY" != "$BUNDLED_KEY" ]]; then
    echo "The iActivity Keychain signing key does not match packaging/Updates.xcconfig." >&2
    exit 1
fi
VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$APP/Contents/Info.plist")"
BUILD_NUMBER="$(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$APP/Contents/Info.plist")"
if [[ "$VERSION" != "$BUILD_NUMBER" ]]; then
    echo "Website release version and build number must match. Found $VERSION ($BUILD_NUMBER)." >&2
    exit 1
fi
DMG_NAME="$UPDATES_DIR/iActivity-$VERSION.dmg"
if [[ -e "$DMG_NAME" ]]; then
    echo "Release $VERSION already exists. Increment the marketing version before publishing." >&2
    exit 1
fi
WORK_DMG="$DERIVED/$(basename "$DMG_NAME")"

# 2. Symbol tables are ~60% of the binary and nothing reads them at runtime. Stripping drops the
#    signature, so re-sign — with the hardened runtime and a secure timestamp, both of which
#    notarization requires.
strip -rSTx "$APP/Contents/MacOS/$APP_NAME"
echo "🔏 Signing with $IDENTITY"
# Xcode's Code Sign on Copy does not re-sign Sparkle's nested helpers.
SPARKLE="$APP/Contents/Frameworks/Sparkle.framework"
for COMPONENT in XPCServices/Installer.xpc Autoupdate Updater.app; do
    codesign --force --options runtime --timestamp --sign "$IDENTITY" "$SPARKLE/Versions/B/$COMPONENT"
done
codesign --force --options runtime --timestamp --preserve-metadata=entitlements \
    --sign "$IDENTITY" "$SPARKLE/Versions/B/XPCServices/Downloader.xpc"
codesign --force --options runtime --timestamp --sign "$IDENTITY" "$SPARKLE"
codesign --force --options runtime --timestamp --sign "$IDENTITY" "$APP"
codesign --verify --deep --strict --verbose=2 "$APP"

# 3. Stage and create the DMG.
echo "💾 Generating Disk Image (DMG)..."
rm -rf "$STAGING_DIR"
mkdir -p "$STAGING_DIR"
mkdir -p "$(dirname "$DMG_NAME")"
ditto "$APP" "$STAGING_DIR/$APP_NAME.app"
ln -s /Applications "$STAGING_DIR/Applications"
hdiutil create -volname "$APP_NAME Installer" -srcfolder "$STAGING_DIR" -ov -format UDZO "$WORK_DMG"
rm -rf "$STAGING_DIR"

# 4. Notarize and staple, so Gatekeeper accepts the DMG offline on any Mac.
codesign --force --timestamp --sign "$IDENTITY" "$WORK_DMG"
echo "📨 Notarizing (usually a few minutes)..."
NOTARY_RESULT="$DERIVED/notarization.json"
xcrun notarytool submit "$WORK_DMG" --keychain-profile "$NOTARY_PROFILE" --wait --output-format json > "$NOTARY_RESULT"
if [[ "$(plutil -extract status raw -o - "$NOTARY_RESULT")" != Accepted ]]; then
    echo "Notarization failed. See $NOTARY_RESULT for the submission ID." >&2
    exit 1
fi
xcrun stapler staple "$WORK_DMG"
spctl --assess --type open --context context:primary-signature --verbose "$WORK_DMG"

# Sign after stapling: the website verifies the finished DMG against its signature.
SIGNATURE="$("$SPARKLE_BIN/sign_update" --account iActivity "$WORK_DMG")"
ED_SIGNATURE="$(printf '%s\n' "$SIGNATURE" | sed -n 's/.*edSignature="\([^"]*\)".*/\1/p')"
[[ -n "$ED_SIGNATURE" ]]
"$SPARKLE_BIN/sign_update" --account iActivity --verify "$WORK_DMG" "$ED_SIGNATURE"
mv "$WORK_DMG" "$DMG_NAME"
printf '%s\n' "$SIGNATURE" > "$DMG_NAME.signature"

echo "------------------------------------------"
echo "✅ SUCCESS: $DMG_NAME is ready!"
echo "Upload $DMG_NAME and $DMG_NAME.signature together in Mishora Studio's product admin, then add as update."
echo "------------------------------------------"
