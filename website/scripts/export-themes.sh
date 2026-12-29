#!/bin/bash
# Export the app's built-in themes as the CSS the editor receives from Swift.
set -euo pipefail
cd "$(dirname "$0")/../.."

out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT

swiftc -swift-version 5 -o "$out/export-themes" \
  website/scripts/export-themes/main.swift \
  md-preview/Theme/{ThemePreset,ThemeColorsSetting,ThemeSurfaceSetting,ThemeTypography,TaroThemeStyle}.swift \
  md-preview/Rendering/{ReaderLayoutSetting,DocumentFontSetting,TextAlignmentSetting,AppearanceMode}.swift
"$out/export-themes" > "$out/themes.json"
mv "$out/themes.json" website/src/themes.json
