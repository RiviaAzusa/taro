#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "$0")/.."

if [[ -f editor/package.json ]]; then
    npm --prefix editor run build
fi

xcodebuild -project md-preview.xcodeproj -scheme Taro -configuration Debug \
    -destination 'platform=macOS' -derivedDataPath build/DerivedData \
    CODE_SIGNING_ALLOWED=NO build
