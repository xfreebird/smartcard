#!/usr/bin/env bash
# Regenerate native USB token artwork from the shared drawings with librsvg.
set -euo pipefail
cd "$(dirname "$0")/.."
render_token() {
    local asset=$1 name=$2
    local art="design/usb-token/$asset"
    rsvg-convert "$art.svg" -o "$art.png"
    cp "$art.png" "apple/Apps/Shared/Resources/TokenArtwork.xcassets/$name.imageset/$asset.png"
    cp "$art.png" "android/app/src/main/res/drawable-nodpi/$asset.png"
    cp "$art.png" "windows/src/MoldSign.App/Assets/$name.png"
}
render_token epass2003 EPass2003
render_token safenet SafeNet
