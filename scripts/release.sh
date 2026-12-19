#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "$0")/.."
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

codesign --force --sign - --timestamp=none --options runtime \
    --entitlements quick-look/QuickLook.entitlements "$preview"
codesign --force --sign - --timestamp=none --options runtime \
    --entitlements md-preview/md-preview.entitlements "$app"
codesign --verify --deep --strict "$app"

mkdir -p build/releases
base="Taro-$version-$build-universal-adhoc"
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
ditto "$app" "$stage/Taro.app"
ln -s /Applications "$stage/Applications"
hdiutil create -ov -format UDZO -fs HFS+ -volname "Taro $version" \
    -srcfolder "$stage" "build/releases/$base.dmg"
ditto -c -k --keepParent "$app" "build/releases/$base.zip"
cd build/releases
hdiutil verify "$base.dmg"
unzip -tq "$base.zip"
for archive in "$base.dmg" "$base.zip"; do
    shasum -a 256 "$archive" > "$archive.sha256"
    shasum -a 256 -c "$archive.sha256"
done
