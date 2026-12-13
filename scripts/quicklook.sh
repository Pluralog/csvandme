#!/bin/sh
# Packages the Quick Look extension (Finder space bar for CSV/TSV) into the app:
#   scripts/quicklook.sh <swift build dir> <app bundle> <app bundle ID>
# The extension gets its own bundle ID below the app's, the app's version, the compiled strings,
# and is signed sandboxed (required for app extensions). It must be signed before the app, and
# the app without --deep, or the extension would lose its entitlements.
set -e
BUILD="$1"; APP="$2"; ID="$3"
PLIST=/usr/libexec/PlistBuddy
EXT="$APP/Contents/PlugIns/CSVandMeQuickLook.appex"

mkdir -p "$EXT/Contents/MacOS" "$EXT/Contents/Resources"
cp "$BUILD/release/CSVandMeQuickLook" "$EXT/Contents/MacOS/"
cp Resources/QuickLook-Info.plist "$EXT/Contents/Info.plist"
VERSION=$($PLIST -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")
BUILDNR=$($PLIST -c 'Print :CFBundleVersion' "$APP/Contents/Info.plist")
$PLIST -c "Set :CFBundleIdentifier $ID.quicklook" \
       -c "Set :CFBundleShortVersionString $VERSION" \
       -c "Set :CFBundleVersion $BUILDNR" "$EXT/Contents/Info.plist"
cp -R "$APP/Contents/Resources/en.lproj" "$APP/Contents/Resources/de.lproj" "$EXT/Contents/Resources/"
codesign --force --sign - --entitlements Resources/QuickLook.entitlements "$EXT"
