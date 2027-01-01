# Contributing to talpo

For a bug, reproduce it with a short, invented sentence. Include the macOS and talpo versions, language, transcription mode and target app. Redact screenshots. Keep recordings, private transcripts, keychain exports, signing assets and credentials out of public discussions.

For a code change, keep the patch focused. Describe the behavior before and after it. Run `bash test.sh` on a supported Mac. For build changes, run `bash build.sh` twice and verify both slices with `lipo -archs build/talpo.app/Contents/MacOS/talpo`. Mention which macOS versions and architectures you tested. For UI changes include light and dark previews with test data. Check Reduce Motion for animation changes.

The app has access to a microphone, the pointer and focused editors. Preserve the 1.5-second hold, one-shot paste, handling of password fields, clipboard restoration and explicit opt-in for cloud transcription. Test with an empty document and a disposable clipboard.

Please avoid publishing exploit details or personal data in a public issue. Use GitHub's private vulnerability reporting option if it is enabled.
