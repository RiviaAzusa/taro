#!/usr/bin/env bash
set -euo pipefail
cd -- "$(dirname -- "$0")/.."

release="$PWD/build/ReleaseData"
sparkle="$release/SourcePackages/artifacts/sparkle/Sparkle"
work=$(mktemp -d "$PWD/build/update-test.XXXXXX")
trap 'if [[ -n ${server:-} ]]; then kill "$server" || true; fi; rm -rf "$work"' EXIT
mkdir "$work/feed"
uv run --no-project python -u - "$work/feed" >"$work/port" <<'PY' &
import functools, http.server, sys
handler = functools.partial(http.server.SimpleHTTPRequestHandler, directory=sys.argv[1])
with http.server.ThreadingHTTPServer(("127.0.0.1", 0), handler) as server:
    print(server.server_port)
    server.serve_forever()
PY
server=$!
for i in {1..100}; do [[ -s "$work/port" ]] && break; sleep .1; done
url="http://127.0.0.1:$(cat "$work/port")/"
umask 077
swift -e 'import CryptoKit
let key = Curve25519.Signing.PrivateKey()
print(key.rawRepresentation.base64EncodedString())
print(key.publicKey.rawRepresentation.base64EncodedString())' >"$work/keys"
head -1 "$work/keys" >"$work/key"
app="$work/Taro.app"
ditto "$release/Build/Products/Release/Taro.app" "$app"
plist="$app/Contents/Info.plist"
plutil -replace SUPublicEDKey -string "$(tail -1 "$work/keys")" "$plist"
plutil -replace SUFeedURL -string "${url}appcast.xml" "$plist"
plutil -replace CFBundleIdentifier -string dev.azusa.taro.updatetest "$plist"
codesign -d --xml --entitlements - "$app" 2>/dev/null | sed 's/dev.azusa.taro-sp/dev.azusa.taro.updatetest-sp/g' >"$work/permissions"
sign() {
    plutil -replace CFBundleVersion -string "$1" "$plist"
    codesign --force --sign - --options runtime --entitlements "$work/permissions" "$app"
}
sign 2
ditto -c -k --keepParent "$app" "$work/feed/Taro.zip"
"$sparkle/bin/generate_appcast" --ed-key-file "$work/key" --download-url-prefix "$url" "$work/feed"
# Check the negative path using the same temporary key and signed archive.
signature=$(xmllint --xpath 'string(//enclosure/@*[local-name()="edSignature"])' "$work/feed/appcast.xml")
cp "$work/feed/Taro.zip" "$work/modified.zip"
printf x >>"$work/modified.zip"
if "$sparkle/bin/sign_update" --ed-key-file "$work/key" --verify "$work/modified.zip" "$signature" >/dev/null 2>&1; then
    echo "Modified archive passed verification" >&2
    exit 1
fi
swiftc -swift-version 6 -F "$sparkle/Sparkle.xcframework/macos-arm64_x86_64" \
    -Xlinker -rpath -Xlinker @executable_path/../Frameworks \
    tests/software-update.swift -o "$app/Contents/MacOS/Taro"
sign 1
"$app/Contents/MacOS/Taro"
for i in {1..100}; do
    if [[ $(plutil -extract CFBundleVersion raw "$plist") == 2 ]]; then
        codesign --verify --deep --strict "$app"
        echo "Installed build 2 on quit"
        exit 0
    fi
    sleep .1
done
exit 1
