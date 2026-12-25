#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
out="$(mktemp -d)"
trap 'rm -rf "$out"' EXIT
say -v Tingting -r 200 -o "$out/trial.aiff" '你好，今天下午三点我们开会。请帮我把这段文字放到输入框里。'
swiftc -swift-version 5 Sources/Realtime.swift Sources/Core.swift Sources/DeepSeek.swift Sources/Voice.swift Tests/Test.swift -o "$out/test"
"$out/test" "$out/trial.aiff"
say -v Samantha -o "$out/english.aiff" 'Please put this text into the input field.'
"$out/test" "$out/english.aiff" en
cat Sources/Drop.swift Tests/DropCheck.swift > "$out/Editors.swift"
swiftc -parse-as-library "$out/Editors.swift" -o "$out/editor-test"
"$out/editor-test"
source Native/prepare.sh "$out"
sed 's/@main struct talpo/struct talpo/' Sources/App.swift > "$out/GestureTest.swift"
cat Tests/Gesture.swift >> "$out/GestureTest.swift"
swiftc -swift-version 5 -parse-as-library Sources/{Art,Core,DeepSeek,Drop,HUD,Home,Realtime,Voice,LocalASR}.swift "$out/GestureTest.swift" "${native[@]}" -o "$out/gesture-test"
"$out/gesture-test"
swiftc Sources/{Art,HUD}.swift Tests/Motion.swift -o "$out/motion"
(cd "$out" && ./motion)
afconvert -f WAVE -d LEI16@16000 -c 1 "$out/trial.aiff" "$out/trial.wav"
swiftc -swift-version 5 -O Sources/LocalASR.swift Tests/Offline.swift "${native[@]}" -o "$out/local-test"
"$out/local-test" "$assets" "$out/trial.wav"
swiftc Sources/{Art,HUD}.swift Tests/Center.swift -o "$out/center"
"$out/center"
swiftc -swift-version 5 Sources/{Realtime,Core,DeepSeek,Voice}.swift Tests/Languages.swift -o "$out/languages"
"$out/languages"
