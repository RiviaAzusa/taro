#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "$0")/.."
if [[ $# -gt 1 || ( $# -eq 1 && $1 != --updates ) ]]; then
    echo "usage: $0 [--updates]" >&2
    exit 2
fi
npm --prefix editor run build
xcodebuild -project md-preview.xcodeproj -scheme Taro -configuration Release \
    -destination 'generic/platform=macOS' -derivedDataPath build/ReleaseData \
    TARO_EDITOR_PREBUILT=YES ONLY_ACTIVE_ARCH=NO CODE_SIGNING_ALLOWED=NO build

app=build/ReleaseData/Build/Products/Release/Taro.app
plist="$app/Contents/Info.plist"
test "$(plutil -extract CFBundleIdentifier raw "$plist")" = dev.azusa.taro
version=$(plutil -extract CFBundleShortVersionString raw "$plist")
build=$(plutil -extract CFBundleVersion raw "$plist")
preview="$app/Contents/PlugIns/TaroQuickLook.appex"
test "$(plutil -extract CFBundleIdentifier raw "$preview/Contents/Info.plist")" = dev.azusa.taro.quicklook
preview_archs=$(lipo -archs "$preview/Contents/MacOS/TaroQuickLook")
archs=$(lipo -archs "$app/Contents/MacOS/Taro")
for arch in arm64 x86_64; do
    grep -qw "$arch" <<< "$archs" || { echo "Missing $arch" >&2; exit 1; }
    grep -qw "$arch" <<< "$preview_archs" || { echo "Quick Look missing $arch" >&2; exit 1; }
done
node scripts/verify-editor-bundle.mjs "$app/Contents/Resources/EditorBundle"

stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
# Ad hoc signatures have no Team ID for library validation.
cp md-preview/md-preview.entitlements "$stage/adhoc.plist"
/usr/libexec/PlistBuddy -c "Add :com.apple.security.cs.disable-library-validation bool true" "$stage/adhoc.plist"
sparkle=build/ReleaseData/SourcePackages/artifacts/sparkle/Sparkle
framework="$app/Contents/Frameworks/Sparkle.framework"
cp "$sparkle/LICENSE" "$app/Contents/Resources/Sparkle-LICENSE.txt"
# Xcode strips headers from the binary package when embedding the framework.
codesign --force --sign - --timestamp=none --options runtime "$framework"
codesign --force --sign - --timestamp=none --options runtime \
    --entitlements quick-look/QuickLook.entitlements "$preview"
codesign --force --sign - --timestamp=none --options runtime \
    --entitlements "$stage/adhoc.plist" "$app"
codesign --verify --deep --strict "$app"

output="$stage/output"
destination=build/releases
if [[ ${1:-} == --updates ]]; then
    destination="$destination/v$version-$build"
    public=$("$sparkle/bin/generate_keys" --account dev.azusa.taro -p)
    test "$public" = "$(plutil -extract SUPublicEDKey raw "$plist")" || {
        echo "Sparkle key does not match Taro" >&2
        exit 1
    }
fi
mkdir -p "$output"
base="Taro-$version-$build-universal-adhoc"
mkdir "$stage/dmg"
ditto "$app" "$stage/dmg/Taro.app"
ln -s /Applications "$stage/dmg/Applications"
hdiutil create -ov -format UDZO -fs HFS+ -volname "Taro $version" \
    -srcfolder "$stage/dmg" "$output/$base.dmg"
ditto -c -k --keepParent "$app" "$output/$base.zip"
(
    cd "$output"
    hdiutil verify "$base.dmg"
    unzip -tq "$base.zip"
    for archive in "$base.dmg" "$base.zip"; do
        shasum -a 256 "$archive" > "$archive.sha256"
        shasum -a 256 -c "$archive.sha256"
    done
)

if [[ ${1:-} == --updates ]]; then
    mkdir "$stage/feed"
    cp "$output/$base.zip" "$stage/feed/"
    "$sparkle/bin/generate_appcast" --account dev.azusa.taro --maximum-deltas 0 \
        --download-url-prefix "https://github.com/RiviaAzusa/taro/releases/download/v$version/" \
        "$stage/feed"
    feed="$stage/feed/appcast.xml"
    "$sparkle/bin/sign_update" --account dev.azusa.taro --verify "$feed"
    signature=$(xmllint --xpath 'string(//enclosure/@*[local-name()="edSignature"])' "$feed")
    "$sparkle/bin/sign_update" --account dev.azusa.taro --verify "$output/$base.zip" "$signature"
    cp "$feed" "$output/appcast.xml"
fi
mkdir -p "$destination"
mv "$output"/* "$destination/"
echo "Built $destination"
