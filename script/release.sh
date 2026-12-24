#!/bin/sh
# Builds a universal Release of Tuckaway and packages it in dist/<version>/ with the signed feed that installed copies update from.
# Raise MARKETING_VERSION in the project first. Needs the key made by Sparkle's `generate_keys --account tuckaway`.
# Signed ad hoc: it runs on this Mac, but other Macs need a Developer ID signature and notarization.
set -e
cd "$(dirname "$0")/.."

Checks/run.sh
rm -rf build/release
xcodebuild -project Tuckaway.xcodeproj -scheme Tuckaway -configuration Release \
    -derivedDataPath build/release ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO \
    CURRENT_PROJECT_VERSION="$(git rev-list --count HEAD)" CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO build -quiet # updates need a rising build number

app=build/release/Build/Products/Release/Tuckaway.app
codesign --verify --deep --strict "$app"
version=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$app/Contents/Info.plist")

stage=$(mktemp -d)
cp -R "$app" "$stage/"
ln -s /Applications "$stage/Applications"
out="dist/$version"
rm -rf "$out"
mkdir -p "$out"
hdiutil create -volname "Tuckaway $version" -srcfolder "$stage" -format UDZO -quiet "$out/Tuckaway-$version.dmg"
rm -rf "$stage"
build/release/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_appcast --account tuckaway --maximum-deltas 0 \
    --download-url-prefix "https://github.com/Kawixh/tuckaway-mac/releases/download/v$version/" "$out"
echo "Built $out. To publish it to everyone, push main and run:"
echo "gh release create v$version $out/Tuckaway-$version.dmg $out/appcast.xml -R Kawixh/tuckaway-mac --title 'Tuckaway $version' --generate-notes"
