#!/bin/sh
# Builds a universal Release of Tuckaway and packages it in dist/<version>/ with the signed feed that installed copies update from.
# Raise MARKETING_VERSION in the project and add the version to CHANGELOG.md first. Needs the key made by Sparkle's `generate_keys --account tuckaway`.
# Signs with the Developer ID certificate in the keychain and has Apple notarize the disk image, so it opens on any Mac without a warning.
# Needs the login saved by `xcrun notarytool store-credentials notary`.
set -e
cd "$(dirname "$0")/.."

Checks/run.sh
rm -rf build/release
xcodebuild -project Tuckaway.xcodeproj -scheme Tuckaway -configuration Release \
    -derivedDataPath build/release ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO \
    CURRENT_PROJECT_VERSION="$(git rev-list --count HEAD)" CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO build -quiet # updates need a rising build number

app=build/release/Build/Products/Release/Tuckaway.app
sign() { codesign -f -s "Developer ID Application" --timestamp "$@"; }
# From the inside out: each signature covers the ones within it, and Xcode leaves Sparkle's helpers signed ad hoc.
sparkle="$app/Contents/Frameworks/Sparkle.framework"
for part in XPCServices/Installer.xpc XPCServices/Downloader.xpc Autoupdate Updater.app; do
    sign -o runtime "$sparkle/Versions/B/$part"
done
sign -o runtime "$sparkle"
entitlements=build/release/Tuckaway.entitlements
codesign -d --entitlements - --xml "$app" > "$entitlements"
/usr/libexec/PlistBuddy -c "Delete :com.apple.security.cs.disable-library-validation" "$entitlements" # only ad hoc builds need it
sign -o runtime --entitlements "$entitlements" "$app"
codesign --verify --deep --strict "$app"
version=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$app/Contents/Info.plist")

out="dist/$version"
rm -rf "$out"
mkdir -p "$out"
# Named like the disk image, so the feed shows these notes in the update window.
notes="$out/Tuckaway-$version.md"
awk -v v="$version" '/^## /{on = $2 == v; next} on' CHANGELOG.md | sed '1{/^$/d;}' > "$notes"
grep -q . "$notes" || { echo "CHANGELOG.md has nothing for $version" >&2; exit 1; }

stage=$(mktemp -d)
cp -R "$app" "$stage/"
ln -s /Applications "$stage/Applications"
hdiutil create -volname "Tuckaway $version" -srcfolder "$stage" -format UDZO -quiet "$out/Tuckaway-$version.dmg"
rm -rf "$stage"

# Before the feed is signed: stapling changes the file. If Apple refuses it, stapling fails and the script stops here.
dmg="$out/Tuckaway-$version.dmg"
sign "$dmg"
xcrun notarytool submit "$dmg" --keychain-profile notary --wait
xcrun stapler staple "$dmg" || { echo "Not notarized. For the reason: xcrun notarytool log <id above> --keychain-profile notary" >&2; exit 1; }
spctl --assess --type open --context context:primary-signature "$dmg"

build/release/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_appcast --account tuckaway --maximum-deltas 0 --embed-release-notes \
    --download-url-prefix "https://github.com/Kawixh/tuckaway-mac/releases/download/v$version/" "$out"
echo "Built $out. To publish it to everyone, push main and run:"
echo "gh release create v$version $out/Tuckaway-$version.dmg $out/appcast.xml -R Kawixh/tuckaway-mac --title 'Tuckaway $version' --notes-file $notes"
