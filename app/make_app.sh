#!/bin/sh
# Build TouchMac.app (release): the app, the root helper next to its binary, and Sparkle.
#
#   sh make_app.sh                    ad-hoc signed, for this Mac
#   SIGN_ID="Developer ID Application: Name (TEAMID)" NOTARY_PROFILE=touchmac sh make_app.sh
#                                     signed, notarized and stapled, plus build/TouchMac-<version>-macos.zip
# Make the notary profile once: xcrun notarytool store-credentials touchmac
set -e
cd "$(dirname "$0")"

# Command Line Tools 27 ship an SDK where SwiftUI's @State is a macro, but not the
# macro plugin, so the app target fails to compile. Fall back to the 26 SDK they also ship.
DEV=$(xcode-select -p)
if [ -z "$SDKROOT" ] && [ -d "$DEV/SDKs" ] && ! ls "$DEV"/usr/lib/swift/host/plugins/*SwiftUIMacros* >/dev/null 2>&1; then
  for sdk in "$DEV"/SDKs/MacOSX26*.sdk; do [ -d "$sdk" ] && SDKROOT="$sdk"; done
  [ -n "$SDKROOT" ] && export SDKROOT && echo "using $SDKROOT (CLT has no SwiftUI macro plugin)"
fi

swift build -c release
APP=build/TouchMac.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
cp .build/release/TouchMac .build/release/touchmacd "$APP/Contents/MacOS/"
cp Info.plist "$APP/Contents/"
cp AppIcon.icns "$APP/Contents/Resources/"
# ditto keeps the framework's symlinks
ditto .build/release/Sparkle.framework "$APP/Contents/Frameworks/Sparkle.framework"

if [ -z "$SIGN_ID" ]; then
  # no hardened runtime here: it would refuse Sparkle, which has another signer. Sparkle ships signed.
  codesign --force -s - "$APP/Contents/MacOS/touchmacd"
  codesign --force -s - --entitlements TouchMac.entitlements "$APP"
else
  sign() { codesign --force --options runtime --timestamp -s "$SIGN_ID" "$@"; }
  # inside out, as Sparkle documents
  S="$APP/Contents/Frameworks/Sparkle.framework/Versions/B"
  sign "$S/XPCServices/Installer.xpc"
  sign --preserve-metadata=entitlements "$S/XPCServices/Downloader.xpc"
  sign "$S/Autoupdate"
  sign "$S/Updater.app"
  sign "$APP/Contents/Frameworks/Sparkle.framework"
  sign "$APP/Contents/MacOS/touchmacd"
  sign --entitlements TouchMac.entitlements "$APP"
fi
codesign --verify --deep --strict "$APP"

if [ -n "$NOTARY_PROFILE" ]; then
  VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Info.plist)
  ZIP="build/TouchMac-$VERSION-macos.zip"
  rm -f "$ZIP"
  ditto -c -k --keepParent "$APP" "$ZIP"
  xcrun notarytool submit "$ZIP" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$APP"
  rm "$ZIP"
  ditto -c -k --keepParent "$APP" "$ZIP" # again, now with the ticket inside
  spctl --assess --type execute -v "$APP"
  echo "ready to upload: $(pwd)/$ZIP"
fi
echo "built: $(pwd)/$APP"
