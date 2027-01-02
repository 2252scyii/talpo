# talpo

A hold-to-dictate menu bar app for Apple silicon and Intel Macs running macOS Ventura 13.4 or later.

The Universal 2 download includes both architectures. On Intel Macs and on Apple silicon before macOS 26, the bundled SenseVoice model provides offline previews and final text in English, Mandarin, Japanese and Korean. On Apple silicon with macOS 26 or later, the release offers nine languages through Apple Speech. The menu lists the options available to you.

## Set up

1. Open talpo.app and click **Allow Mic**. Choose Allow in the macOS prompt. If access was denied earlier, use **Mic Settings** to reopen the Microphone pane and turn on talpo.
2. Click **Accessibility**. Turn on **talpo** in System Settings → Privacy & Security → Accessibility. If it's missing, use **Show talpo in Finder** and drag talpo.app into the Accessibility list, or add it with the + button. An older app entry doesn't cover talpo.
3. Return to talpo. Each permission button disappears when its permission is granted. Use **Restart** if macOS has granted access but the mouse monitor hasn't started.

The talpo menu has independent shortcuts to the missing permissions. Apple controls the language of its own privacy prompts.

## Updates

Choose **Check for Updates…** in the menu bar to check GitHub now. If there’s a new version, **Open GitHub Release** takes you to the download page. Open the Universal DMG, save any history you need, quit talpo and replace your copy in Applications.

Starting in v1.9.7, talpo checks when it launches or wakes if at least 24 hours have passed since the last attempt. It also checks every 24 hours while running. A manual check restarts that interval. A background check only changes **View Releases…** to **Update Available (vX.Y.Z)** when there’s a new version. If the network is unavailable, the last known update stays in the menu. You can check again manually at any time.

The check uses GitHub’s public Releases API and compares versions locally. Only the last attempt time and any newer release tag are saved in your Mac’s preferences. There are no tracking identifiers or automatic installs.

## Dictate

1. Hold the left mouse button still on an empty area for 1.5 seconds. A ring fills beside the pointer. Keep holding through **Starting mic…** and speak when you see **Speak now…** or the waveform. The waveform shows the input reaching the speech engine. Releasing before activation cancels without recording. Pauses between phrases keep the microphone open.
2. Release to stop recording. The preview follows your pointer while transcription finishes. You can move freely or switch apps.
3. Click the text field itself. Over a recognized text field the preview changes to “Click the field to paste”. Move away to see your words again. A click on the field collapses the preview toward the insertion point. The preview shows the end of long transcripts. The paste uses the full text.

Press Esc or right-click to dismiss the preview. Clicking outside a recognized field keeps it available. The app ignores drags over 9 points before activation. The original app receives the initial press, so avoid starting on buttons.

Use **Dictation Language** in the talpo menu to choose your language. English is the default. The nine-language engine adds Spanish, French, German, Italian and Portuguese. Your choice persists through relaunches and updates. The app interface stays in English. If Apple Speech needs a language download, let it finish before recording. With microphone access alone, use the trial area in the talpo window. Closing the window keeps talpo in the menu bar. Choose **Disable** to stop listening for the gesture and **Enable** to turn it back on.

### If you see no words

- Check **System Settings → Sound → Input**. Select your microphone, unmute it and check that the input level moves when you speak. For a multichannel audio interface, talpo uses the strongest input in each audio buffer.
- If **Reconnecting mic…** appears after a headset switch, keep holding until the mic is ready again. Repeat any words spoken during the interruption.
- If audio arrived but you see no transcript, check **Dictation Language** and wait for the language model to finish downloading.

## History

Right-click the talpo icon in the menu bar and open **History**. Select a transcript to attach it to the pointer for a single paste. This selection leaves the clipboard alone. Each new finalized transcript is saved in memory, including a completed transcript dismissed before pasting. The list holds the 10 most recent distinct transcripts, newest first. Choose **Clear History** to remove all entries. Quitting also clears them.

If a paste fails, choose **Copy Transcript** in the menu bar. To copy any saved entry directly, open **History → Copy Text** and select the entry. Click the destination and press **⌘V**. An explicit copy replaces the clipboard and dismisses any attached transcript.

## Keyboard Shortcut

In **Transcription Setting…**, turn on **Keyboard Shortcut** and click **Record Shortcut…**. Press and release a single modifier such as **Right Option** or **Fn**, or use a combination such as **Control + Option + Space**. A single modifier distinguishes left from right. In a combination either side works. **Esc** cancels setup without changing the previous shortcut. Click the saved binding to record again. **Clear** removes it. Turning the switch off keeps the binding for next time.

Hold your shortcut anywhere to start without a countdown. The mic may still need a moment to start. Release to finish, then click a text field to paste or press **Esc** to discard. The original 1.5-second mouse gesture is always available when talpo is enabled.

- Use a dedicated combination. A single modifier starts the mic as soon as you press it, even if you intend to use it in another shortcut. Pressing another key cancels that dictation. **Qwen Live** can already have streamed audio by then.
- If the Globe key also opens a system feature, choose **Do Nothing** for the Globe key in **System Settings → Keyboard**, or choose another shortcut. Some combinations are reserved by macOS or other apps.
- For global shortcuts, check **Accessibility** and **Microphone** permissions first. talpo uses the same event monitor as the mouse gesture. It does not ask for another permission.

## Transcription options

Choose **Transcription Setting…** in the menu bar or click the sliders in the main window, then select a mode. The active mode is shown in the header. Viewing a tab alone does not change how audio is handled. Cloud API keys are kept separately in Keychain. The first real request checks each key.

- **Local** keeps audio on your Mac. The four-language engine uses SenseVoice for both live previews and the final result. It updates the preview in batches and splits long holds near pauses. The nine-language engine uses Apple for live text. Mandarin adds an offline second pass with SenseVoiceSmall on release, run in parallel with Apple finalization. The Local settings description shows SenseVoice once ready. Recordings longer than 120 seconds, unavailable models, timeouts or empty results fall back to Apple. The other eight languages use Apple alone. Add comma-separated terms under Vocabulary to guide spelling. Exact Latin names can recover their capitalization. Longer Mandarin phrases can correct a single homophone or near match, which may occasionally change a word you intended. Remove any unwanted terms and save. Choose **Use on-device only** to disable cloud access without deleting keys.
- **Qwen Live** streams audio and vocabulary to Alibaba Cloud over WebSocket and uses the live transcript directly. Enter a Beijing workspace ID, or a Beijing or Singapore Model Studio workspace base URL, and the API key for that region. Edit the example vocabulary, then choose **Save and enable**. Usage may incur charges. The app sends 16 kHz mono PCM in 100 ms frames to [Qwen Audio 3.1 ASR Flash Message](https://help.aliyun.com/zh/model-studio/qwen-asr-message-websocket-api). Automatic language detection and intermediate results are enabled. Automatic rewriting is off. If the stream fails or no final arrives within 1.5 seconds of finishing, talpo falls back to the on-device text if available. Choose a suitable backup language from the menu bar. Audio already streamed cannot be recalled by pressing Esc. Vocabulary and workspace identifiers are stored in local preferences. Do not enter secrets in your vocabulary.
- **DeepSeek** uses the completed recording. Enter your DeepSeek API key and select **Save and enable**. The two cloud modes never run together.

In DeepSeek mode the preview uses on-device recognition. Cloud transcription is off by default. When DeepSeek is enabled, talpo sends the complete recording to the [DeepSeek ASR API](https://api-docs.deepseek.com/guides/asr/) after release, as a mono 16 kHz PCM WAV. Check the provider’s billing terms before enabling uploads. If the service fails or audio exceeds 120 seconds, talpo uses the local transcript. Canceling after upload cannot undo that upload.

## Privacy and compatibility

Audio is processed in memory. The first use of a language may require a model download.

talpo checks the field under the pointer and the actual typing focus using macOS Accessibility. It skips recognized secure fields. Some custom editors and websites do not expose writable text controls. Native direct insertion leaves the clipboard untouched. For editors that need Command-V, talpo marks the text as transient and restores the previous clipboard after about 250 ms unless a newer copy takes priority. Clipboard managers may retain pasted text. talpo never presses Return.

## Build and test

Use Xcode Command Line Tools with Swift 5.9+ and the macOS 14 SDK or newer. Building with the macOS 26 SDK enables Apple Speech on supported Macs. Earlier SDKs build the four-language engine only. Run `bash test.sh` for local gesture and editor tests and synthetic English and Mandarin speech. The tests use example responses without contacting DeepSeek. Run `bash build.sh` to build a Universal 2 app. Each rebuild verifies the new app before swapping it with the previous `build/talpo.app` on APFS. A failed build leaves the old copy in place. Use an empty output directory on volumes without atomic swap support.

The first test or build fetches versioned SenseVoiceSmall int8 and sherpa-onnx assets into the adjacent talpo-assets directory, verifies file digests, and embeds the model and native runtime in the app. The distributed application needs no Python runtime or online ASR service. See [the bundled notices](../Native/Notices) for attribution and license terms.

The first build creates a self-signed identity in a private sibling directory named talpo-signing. Keep it private, outside source control and separate from any shared ZIP. This is a local development build. Reuse the same signing identity and bundle identifier for updates. A new identity can require fresh privacy permissions. The distributed source archive contains no signing key, secret or audio. The UI uses SwiftUI and AppKit, with interaction details informed by [StageShow](https://github.com/benjitaylor/skills/blob/main/stageshow/SKILL.md).
