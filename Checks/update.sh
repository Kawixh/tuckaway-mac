#!/bin/sh
# Updates a test copy from a feed on this Mac: a badly signed update must be refused, a good one must install and restart by itself.
# Uses its own bundle id and signing key, so your settings, folders and real key aren't touched.
set -e
cd "$(dirname "$0")/.."

xcodebuild -project Tuckaway.xcodeproj -scheme Tuckaway -configuration Release -derivedDataPath build/update-check \
    PRODUCT_BUNDLE_IDENTIFIER=local.tuckaway.test ONLY_ACTIVE_ARCH=YES build -quiet
built=build/update-check/Build/Products/Release/Tuckaway.app
tools=build/update-check/SourcePackages/artifacts/sparkle/Sparkle/bin

work=$(cd "$(mktemp -d)" && pwd -P)
trap 'pkill -f "$work/installed/" || true; kill $server; wait $server 2>/dev/null || true; rm -rf "$work"' EXIT
mkdir -p "$work/installed" "$work/new" "$work/www"
swift -e 'import CryptoKit; let k = Curve25519.Signing.PrivateKey(); print(k.rawRepresentation.base64EncodedString(), k.publicKey.rawRepresentation.base64EncodedString())' > "$work/keys"
read -r private public < "$work/keys"
echo "$private" > "$work/private"

python3 -u -c 'import functools, http.server as h, sys
s = h.ThreadingHTTPServer(("127.0.0.1", 0), functools.partial(h.SimpleHTTPRequestHandler, directory=sys.argv[1]))
print(s.server_port); s.serve_forever()' "$work/www" > "$work/port" 2> "$work/requests" &
server=$!
until [ -s "$work/port" ]; do sleep 0.1; done
feed="http://localhost:$(cat "$work/port")"

make_app() { # folder, build number
    ditto "$built" "$1/Tuckaway.app"
    for change in "Set :CFBundleVersion $2" "Set :CFBundleShortVersionString 0.$2" "Set :SUFeedURL $feed/appcast.xml" "Set :SUPublicEDKey $public" \
        "Add :NSAppTransportSecurity:NSAllowsLocalNetworking bool true"; do
        /usr/libexec/PlistBuddy -c "$change" "$1/Tuckaway.app/Contents/Info.plist"
    done
    codesign -f -s - --preserve-metadata=entitlements,flags "$1/Tuckaway.app" 2> /dev/null
}
make_app "$work/installed" 1
make_app "$work/new" 2
hdiutil create -volname Tuckaway -srcfolder "$work/new" -format UDZO -quiet "$work/www/Tuckaway.dmg"
"$tools/generate_appcast" --ed-key-file "$work/private" --download-url-prefix "$feed/" --maximum-deltas 0 "$work/www" > /dev/null
cp "$work/www/appcast.xml" "$work/good.xml"

app="$work/installed/Tuckaway.app"
build() { /usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$app/Contents/Info.plist" 2> /dev/null || true; }
running() { pgrep -f "$app/Contents/MacOS/Tuckaway" || true; }
fail() { echo "FAILED: $1" >&2; cat "$work/requests" >&2; exit 1; }
launch() { # as if it last checked long ago
    open -g -n "$app" --args -SULastCheckTime '<date>2001-01-01T00:00:00Z</date>'
    for _ in $(seq 20); do [ -n "$(running)" ] && return; sleep 0.5; done
    fail "the app didn't start"
}

# A signature that isn't ours.
sed -E 's/(edSignature=")[^"]{8}/\1AAAAAAAA/' "$work/good.xml" > "$work/www/appcast.xml"
launch
for _ in $(seq 40); do grep -q "GET /Tuckaway.dmg" "$work/requests" && break; sleep 0.5; done
grep -q "GET /Tuckaway.dmg" "$work/requests" || fail "the update wasn't downloaded"
sleep 8 # longer than the good update below takes to install
[ "$(build)" = 1 ] || fail "a badly signed update was installed"
old=$(running)
[ -n "$old" ] || fail "the app quit after refusing an update"
kill $old
while [ -n "$(running)" ]; do sleep 0.2; done
echo "Refused a badly signed update"

cp "$work/good.xml" "$work/www/appcast.xml"
launch
old=$(running)
started=$(date +%s)
for _ in $(seq 60); do [ "$(build)" = 2 ] && [ -n "$(running)" ] && [ "$(running)" != "$old" ] && break; sleep 0.5; done
[ "$(build)" = 2 ] || fail "the update wasn't installed"
[ -n "$(running)" ] && [ "$(running)" != "$old" ] || fail "the app didn't restart"
codesign --verify --deep --strict "$app"
echo "Update checks passed: installed and restarted in $(($(date +%s) - started))s"
