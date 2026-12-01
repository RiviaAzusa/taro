#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "$0")/.."

npm --prefix editor run build

xcodebuild -project md-preview.xcodeproj -scheme Taro -configuration Debug \
    -destination 'platform=macOS' -derivedDataPath build/DerivedData \
    TARO_EDITOR_PREBUILT=YES CODE_SIGNING_ALLOWED=NO build
