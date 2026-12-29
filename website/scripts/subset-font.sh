#!/bin/bash
# Cut a display font down to the characters used on the page.
# usage: subset-font.sh <font.ttf>
set -euo pipefail
font=$(realpath "$1")
cd "$(dirname "$0")/.."

mkdir -p public/fonts
uv run --no-project --with fonttools --with brotli pyftsubset "$font" \
  --text-file=src/page.html --flavor=woff2 --layout-features='*' \
  --output-file=public/fonts/taro-round.woff2
