# Sourced from build.sh and test.sh. Cache public build inputs outside the source tree.
assets="$PWD/../talpo-assets"
mkdir -p "$assets"
fetch_verified() {
  local path="$assets/$1" expected="$2" url="$3"
  if [[ ! -f "$path" ]]; then
    curl --fail --location --retry 3 --continue-at - --output "$path.part" "$url"
    echo "$expected  $path.part" | shasum -a 256 -c -
    mv "$path.part" "$path"
  fi
  echo "$expected  $path" | shasum -a 256 -c -
}
base=https://huggingface.co/csukuangfj/sherpa-onnx-sense-voice-zh-en-ja-ko-yue-2024-07-17/resolve/2365baeacb507f821a0c8120fcee3d484dba7a07
fetch_verified model.int8.onnx c71f0ce00bec95b07744e116345e33d8cbbe08cef896382cf907bf4b51a2cd51 "$base/model.int8.onnx"
fetch_verified tokens.txt f449eb28dc567533d7fa59be34e2abca8784f771850c78a47fb731a31429a1dc "$base/tokens.txt"
# The runtime floor comes from the app manifest. Both ONNX Runtime archives
# require 13.4. Only the optional Apple Speech engine needs the macOS 26 SDK.
minimum="$(plutil -extract LSMinimumSystemVersion raw Info.plist)"
sdk_version="$(xcrun --sdk macosx --show-sdk-version)"
prepare_native() {
  local dir="$1" arch="$2" archive target
  case "$arch" in
    arm64)
      archive=sherpa-static.tbz
      fetch_verified "$archive" 49105e206cf229f1c4cb4707275bc904874c899a1304c506707ba56b40580123 https://github.com/k2-fsa/sherpa-onnx/releases/download/v1.13.3/sherpa-onnx-v1.13.3-osx-arm64-static-no-tts-lib.tar.bz2
      ;;
    x86_64)
      archive=sherpa-x64-static.tbz
      fetch_verified "$archive" 887803fc313c49601916172e981d824074b157f426c9af2106deabb9bd7d1af4 https://github.com/k2-fsa/sherpa-onnx/releases/download/v1.13.3/sherpa-onnx-v1.13.3-osx-x64-static-no-tts-lib.tar.bz2
      ;;
    *) echo "Unsupported Mac architecture: $arch" >&2; return 1 ;;
  esac
  target="$arch-apple-macosx$minimum"
  swift_flags=(-swift-version 5 -target "$target")
  if [[ "$arch" == arm64 && "${sdk_version%%.*}" -ge 26 ]]; then
    swift_flags+=(-D TALPO_APPLE_SPEECH)
  fi
  mkdir -p "$dir/sdk"
  tar xjf "$assets/$archive" -C "$dir/sdk" --strip-components 1
  clang -target "$target" -ffile-prefix-map="$PWD"=/src/talpo -O3 -c Native/Decoder.c -o "$dir/Decoder.o"
  native=(-import-objc-header Native/Decoder.h "$dir/Decoder.o" "$dir"/sdk/lib/*.a -lc++ -framework Accelerate -framework CoreML -framework Foundation -Xlinker -dead_strip)
}
