#!/usr/bin/env bash
# Regenerate the native USB token artwork from the shared drawing with librsvg.
set -euo pipefail
cd "$(dirname "$0")/.."
art=design/usb-token/epass2003
rsvg-convert "$art.svg" -o "$art.png"
for dest in apple/Apps/Shared/Resources/TokenArtwork.xcassets/EPass2003.imageset/epass2003.png \
            android/app/src/main/res/drawable-nodpi/epass2003.png \
            windows/src/MoldSign.App/Assets/EPass2003.png; do
    cp "$art.png" "$dest"
done
