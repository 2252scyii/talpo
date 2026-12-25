#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
dest="${1:-$PWD/build}"
mkdir -p "$dest"
stage="$(mktemp -d "$dest/.talpo.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
app="$stage/talpo.app"
mkdir -p "$app/Contents/"{MacOS,Resources} "$stage/talpo.iconset"
cp Info.plist "$app/Contents/"
cp -R Brand "$app/Contents/Resources/"
swiftc Sources/Art.swift Tests/Icon.swift -o "$stage/makeicon"
"$stage/makeicon" "$stage/talpo.iconset"
iconutil --convert icns "$stage/talpo.iconset" --output "$app/Contents/Resources/talpo.icns"
source Native/prepare.sh "$stage"
mkdir -p "$app/Contents/Resources/SenseVoice"
cp "$assets/model.int8.onnx" "$assets/tokens.txt" "$app/Contents/Resources/SenseVoice/"
cp -R Native/Notices "$app/Contents/Resources/"
swiftc -swift-version 5 -O -target arm64-apple-macos26.0 Sources/*.swift "${native[@]}" -o "$app/Contents/MacOS/talpo"
bash local-sign.sh "$app"
codesign --verify --strict "$app"
if [[ -e "$dest/talpo.app" ]]; then
  echo "Choose an empty destination to avoid overwriting talpo.app."; exit 1
fi
mv "$app" "$dest/"
echo "Built $dest/talpo.app"
