#!/usr/bin/env bash
set -euo pipefail

cd -- "$SRCROOT"
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
if [[ ${TARO_EDITOR_PREBUILT:-NO} != YES ]]; then
    npm --prefix editor run build
fi

source_dir="$SRCROOT/editor/dist"
resource_dir="$BUILT_PRODUCTS_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH/EditorBundle"
test -f "$source_dir/index.html"
mkdir -p "$resource_dir"
/usr/bin/rsync -a --delete "$source_dir/" "$resource_dir/"
node scripts/verify-editor-bundle.mjs "$resource_dir"

# Both hosts load the same offline assets. Finder previews never fetch remote resources.
policy="default-src 'none'; script-src file:; style-src 'unsafe-inline'; img-src md-asset: data: blob:; font-src data:; base-uri md-asset:"
sed "s|<head>|<head><meta http-equiv=\"Content-Security-Policy\" content=\"$policy\">|" \
    "$resource_dir/index.html" > "$resource_dir/quick-look.html"
