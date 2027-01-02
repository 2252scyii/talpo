#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
out="$(mktemp -d)"
trap 'rm -rf "$out"' EXIT
source Native/prepare.sh
swiftc -swift-version 5 -target "$(uname -m)-apple-macosx$minimum" Sources/Updates.swift Tests/UpdateTests.swift -o "$out/update-tests"
"$out/update-tests"
swiftc -swift-version 5 -target "$(uname -m)-apple-macosx$minimum" Sources/{Shortcut,Core}.swift Tests/ShortcutTests.swift -o "$out/shortcut-tests"
"$out/shortcut-tests"
prepare_native "$out" "$(uname -m)"
ln -s "$assets" "$out/SenseVoice"
say -v Tingting -r 200 -o "$out/trial.aiff" '你好，今天下午三点我们开会。请帮我把这段文字放到输入框里。'
say -v Samantha -o "$out/english.aiff" 'Please put this text into the input field.'
speech=(Sources/{Realtime,Core,DeepSeek,Voice,LocalASR}.swift)
test_speech() {
  swiftc "$@" "${speech[@]}" Tests/Test.swift "${native[@]}" -o "$out/test"
  "$out/test" "$out/trial.aiff"
  "$out/test" "$out/english.aiff" en
  swiftc "$@" "${speech[@]}" Tests/Languages.swift "${native[@]}" -o "$out/languages"
  "$out/languages"
}
test_speech "${swift_flags[@]}"
# Also force the pre-26 path on a modern Apple silicon development Mac.
if [[ " ${swift_flags[*]} " == *" TALPO_APPLE_SPEECH "* ]]; then
  test_speech -swift-version 5 -target "arm64-apple-macosx$minimum"
fi
cat Sources/Drop.swift Tests/DropCheck.swift > "$out/Editors.swift"
swiftc "${swift_flags[@]}" -parse-as-library "$out/Editors.swift" -o "$out/editor-test"
"$out/editor-test"
sed 's/@main struct talpo/struct talpo/' Sources/App.swift > "$out/GestureTest.swift"
cat Tests/Gesture.swift >> "$out/GestureTest.swift"
swiftc "${swift_flags[@]}" -parse-as-library Sources/{Art,Drop,HUD,Home,Shortcut,Updates}.swift "${speech[@]}" "$out/GestureTest.swift" "${native[@]}" -o "$out/gesture-test"
"$out/gesture-test"
swiftc "${swift_flags[@]}" Sources/{Art,HUD}.swift Tests/Motion.swift -o "$out/motion"
(cd "$out" && ./motion)
afconvert -f WAVE -d LEI16@16000 -c 1 "$out/trial.aiff" "$out/trial.wav"
swiftc "${swift_flags[@]}" -O Sources/LocalASR.swift Tests/Offline.swift "${native[@]}" -o "$out/local-test"
"$out/local-test" "$assets" "$out/trial.wav"
swiftc "${swift_flags[@]}" Sources/{Art,HUD}.swift Tests/Center.swift -o "$out/center"
"$out/center"
