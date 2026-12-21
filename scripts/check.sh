#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "$0")/.."

uv run --no-project python tests/test-pr-image.py

npm --prefix editor run typecheck
npm --prefix editor test
npm --prefix editor run build
uv run --no-project python tests/test-markdown-typing.py
swift test --package-path tests/swift-tests --parallel

xcodebuild -project md-preview.xcodeproj -scheme Taro -configuration Debug \
    -destination 'platform=macOS' -derivedDataPath build/DerivedData \
    TARO_EDITOR_PREBUILT=YES CODE_SIGNING_ALLOWED=NO build

./scripts/test-quick-look.sh
