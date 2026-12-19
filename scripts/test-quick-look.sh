#!/usr/bin/env bash
set -euo pipefail
cd -- "$(dirname -- "$0")/.."

app="${1:-$PWD/build/DerivedData/Build/Products/Debug/Taro.app}"
preview="$app/Contents/PlugIns/TaroQuickLook.appex"
test -x "$preview/Contents/MacOS/TaroQuickLook"
types=$(plutil -extract CFBundleDocumentTypes.0.LSItemContentTypes json -o - "$app/Contents/Info.plist")
test "$types" = "$(plutil -extract NSExtension.NSExtensionAttributes.QLSupportedContentTypes json -o - "$preview/Contents/Info.plist")"

# Run the real controller with the extension's sandbox without changing Finder's provider.
probe=build/QuickLookProbe.app
mkdir -p "$probe/Contents/MacOS"
plist="$probe/Contents/Info.plist"
plutil -create xml1 "$plist"
plutil -insert CFBundleIdentifier -string dev.azusa.taro.dev.preview-probe "$plist"
plutil -insert CFBundleExecutable -string Probe "$plist"
plutil -insert CFBundlePackageType -string APPL "$plist"
swiftc -parse-as-library -swift-version 6 -default-isolation MainActor -D DEBUG \
    quick-look/PreviewViewController.swift tests/quick-look.swift \
    md-preview/Rendering/{MarkdownAssetURL,MarkdownAssetSchemeHandler,PreviewSettings,URLSchemeTaskCallbackGate}.swift \
    -o "$probe/Contents/MacOS/Probe"
codesign --force --sign - --entitlements quick-look/QuickLook.entitlements "$probe"
"$probe/Contents/MacOS/Probe" "$(cd "$app" && pwd)"
