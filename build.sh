#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
dest="${1:-$PWD/build}"
mkdir -p "$dest"
dest="$(cd "$dest" && pwd -P)"
output="$dest/talpo.app"
stage="$(mktemp -d "$dest/.talpo.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
app="$stage/talpo.app"
mkdir -p "$app/Contents/"{MacOS,Resources} "$stage/talpo.iconset"
cp Info.plist "$app/Contents/"
cp -R Brand "$app/Contents/Resources/"
swiftc Sources/Art.swift Tests/Icon.swift -o "$stage/makeicon"
"$stage/makeicon" "$stage/talpo.iconset"
iconutil --convert icns "$stage/talpo.iconset" --output "$app/Contents/Resources/talpo.icns"
source Native/prepare.sh
for arch in arm64 x86_64; do
  prepare_native "$stage/$arch" "$arch"
  swiftc "${swift_flags[@]}" -O -file-prefix-map "$PWD"=/src/talpo -debug-prefix-map "$PWD"=/src/talpo \
    Sources/*.swift "${native[@]}" -o "$stage/$arch/talpo"
done
exe="$app/Contents/MacOS/talpo"
lipo -create "$stage/arm64/talpo" "$stage/x86_64/talpo" -output "$exe"
lipo "$exe" -verify_arch arm64 x86_64
mkdir -p "$app/Contents/Resources/SenseVoice"
cp "$assets/model.int8.onnx" "$assets/tokens.txt" "$app/Contents/Resources/SenseVoice/"
cp -R Native/Notices "$app/Contents/Resources/"
bash local-sign.sh "$app"
codesign --verify --strict --all-architectures "$app"

# Both paths are on the same volume. Publish in one rename, keeping the
# previous app intact on any failure. Never remove an unrelated folder.
if [[ -e "$output" || -L "$output" ]]; then
  if [[ -L "$output" || ! -d "$output" ]] ||
     [[ "$(plutil -extract CFBundleIdentifier raw "$output/Contents/Info.plist" 2>/dev/null)" != local.talpo.mac ]]; then
    echo "Refusing to replace an unrelated file, directory or symlink at $output" >&2
    exit 1
  fi
  swift - "$app" "$output" <<'SWIFT'
import Darwin
if renamex_np(CommandLine.arguments[1], CommandLine.arguments[2], UInt32(RENAME_SWAP)) != 0 {
    perror("Could not swap talpo.app on this volume")
    exit(1)
}
SWIFT
else
  mv "$app" "$output"
fi
echo "Built $output (Universal 2, macOS $minimum+)"
