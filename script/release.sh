#!/bin/sh
# Builds a universal Release of Tuckaway and packages it as dist/Tuckaway-<version>.dmg.
# Signed ad hoc: it runs on this Mac, but other Macs need a Developer ID signature and notarization.
set -e
cd "$(dirname "$0")/.."

Checks/run.sh
rm -rf build/release
xcodebuild -project Tuckaway.xcodeproj -scheme Tuckaway -configuration Release \
    -derivedDataPath build/release ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO build -quiet

app=build/release/Build/Products/Release/Tuckaway.app
codesign --verify --deep --strict "$app"
version=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$app/Contents/Info.plist")

stage=$(mktemp -d)
cp -R "$app" "$stage/"
ln -s /Applications "$stage/Applications"
mkdir -p dist
rm -f "dist/Tuckaway-$version.dmg"
hdiutil create -volname "Tuckaway $version" -srcfolder "$stage" -format UDZO -quiet "dist/Tuckaway-$version.dmg"
rm -rf "$stage"
echo "dist/Tuckaway-$version.dmg"
