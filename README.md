<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Brand/talpo-logo-white.svg">
    <img src="Brand/talpo-logo-black.svg" width="180" alt="talpo">
  </picture>
</p>

<p align="center">
  <strong>On-device dictation for Mac</strong>
</p>

<p align="center">
  <a href="https://github.com/2252scyii/talpo/releases/download/v1.9.9/talpo-1.9.9-universal.dmg"><img src="docs/download-mac.svg" width="248" height="46" alt="Download talpo 1.9.9 for Mac (DMG)"></a><br>
  <sub>macOS 13.4+ · Apple silicon &amp; Intel · <a href="#install-the-dmg">Installation guide</a></sub><br>
  <sub>4 offline languages on all supported Macs · 9 on Apple silicon with macOS 26+</sub>
</p>

<p align="center">
  <img src="docs/demo.gif" width="640" alt="Hold the left mouse button and say “Coffee at 3?” Release to move the transcript with the cursor, then click the message field to paste.">
</p>

<p align="center">
  Hold the left mouse button for 1.5 seconds. Speak when the mic is ready.<br>
  Release and your words follow the cursor. Click a text field to paste.
</p>

<p align="center">
  <a href="#get-started">Get started</a> ·
  <a href="docs/guide.md">Guide</a> ·
  <a href="https://github.com/2252scyii/talpo/releases">Releases</a> ·
  <a href="https://github.com/2252scyii/talpo/issues/new?template=bug.yml">Report&nbsp;a&nbsp;bug</a>
</p>

## Get started

The Universal 2 installer runs on **macOS Ventura 13.4 or later**. Choose **About This Mac** from the Apple menu to check your system before downloading. No API key is needed for local dictation.

| Mac | Local dictation |
| --- | --- |
| Intel on macOS 13.4+ or Apple silicon on macOS 13.4–15 | English, Mandarin, Japanese and Korean using the bundled SenseVoice model |
| Apple silicon on macOS 26+ | All nine languages below using Apple Speech, with a local Mandarin second pass |

### Install the DMG

[Download talpo 1.9.9](https://github.com/2252scyii/talpo/releases/download/v1.9.9/talpo-1.9.9-universal.dmg), open the DMG and drag **talpo** to **Applications**. The app is signed with Developer ID and notarized by Apple. The [release notes](https://github.com/2252scyii/talpo/releases/tag/v1.9.9) include the SHA-256 checksum.

Save any History entries you need before quitting an older version. Allow **Microphone** for dictation and **Accessibility** for the gesture and text insertion. If you previously built from source, check both permissions after switching to the signed app.

### Check for updates

Choose **Check for Updates…** from the talpo menu to check now. Starting with v1.9.7, talpo also checks quietly at launch if due and every 24 hours while running. If a newer release is available, choose **Update Available (vX.Y.Z)** to open its GitHub page. You decide when to download and install it.

### Build from source

Use Xcode Command Line Tools with Swift 5.9 or newer and the macOS 14 SDK or newer. The macOS 26 SDK enables the nine-language Apple Speech path. With an earlier SDK the build uses the four-language engine on both architectures. In Terminal, run

```sh
git clone https://github.com/2252scyii/talpo.git
cd talpo
bash build.sh
open build/talpo.app
```

The first build downloads the speech model and native runtime, verifies checksums, and creates a local signing identity. Keep the adjacent `talpo-signing` folder private. Run `bash build.sh` again to replace the previous `build/talpo.app` after compilation and signature verification succeed. Use `bash build.sh another-folder` for a separate copy. Use a local volume that supports atomic directory swaps, such as APFS.

### Dictation languages

English (US) is the default on a fresh install. The menu bar remembers the last selection. The interface is in English.

| Language | Region | Language | Region | Language | Region |
| --- | --- | --- | --- | --- | --- |
| English | US | Mandarin | Mainland China | Japanese | Japan |
| Korean | South Korea | Spanish | Spain | French | France |
| German | Germany | Italian | Italy | Portuguese | Brazil |

Select one language at a time in **Dictation Language**. The menu shows the languages available on your Mac. The built-in compatibility engine works offline and updates the preview in batches. Apple Speech may download or refresh a model when you switch. If a download stalls, select another language or use **Retry** in the main window. The selection controls local recognition. Optional cloud services handle language detection independently.

### Try your first sentence

1. Allow **Microphone** to dictate and **Accessibility** for the mouse gesture and editor detection. You can test dictation inside talpo with microphone access alone.
2. Choose **Dictation Language** in the menu bar. Hold the left mouse button still on a blank area for 1.5 seconds. When the ring fills and the waveform appears, speak.
3. Release to stop. Move to a supported text field, wait for the preview to change, then click the field once. Press **Esc** to dismiss.

Some custom editors do not expose a writable field. Use **History** in the menu bar to recall the last ten distinct transcripts. For manual paste, open **History → Copy Text**, choose a transcript and press **⌘ + V** in the editor. This replaces the clipboard. History clears when you quit.

### Prefer the trackpad?

Open **Transcription Setting…** from the menu bar. Turn on **Keyboard Shortcut**, click **Record Shortcut…** and press and release **Right ⌥**, **🌐** or a combination such as **⌃ + ⌥ + Space**. Click the binding to change it, **Clear** to remove it or **Esc** to cancel recording a shortcut.

Hold the shortcut to start dictation immediately, without the mouse countdown. Speak when the mic is ready. Release, move the preview and click a text field to paste. **Esc** cancels. The shortcut is off by default. The 1.5-second mouse gesture works either way. See the [shortcut guide](docs/guide.md#keyboard-shortcut) for conflicts and Fn settings.

## Privacy

Shortcut matching uses the existing Accessibility permission. Only the selected key code, modifier flags and on/off setting are saved locally. The matcher never reads typed text.

The update check reads the [latest public release](https://api.github.com/repos/2252scyii/talpo/releases/latest) from GitHub. GitHub sees your IP address. The request contains no audio, transcripts, credentials, device ID or installed version. Version comparison happens on your Mac.

| Mode | What leaves your Mac |
| --- | --- |
| Local (default) | Audio stays on the Mac. Depending on your Mac and OS, talpo uses Apple Speech or the bundled SenseVoice model. |
| Qwen Live | Sends audio and vocabulary to the selected cloud workspace as you speak. |
| DeepSeek | Sends a completed recording after you release the mouse or shortcut. |

Cloud modes require your own API key, stored in macOS Keychain. Provider fees may apply. Canceling cannot retract data already sent. See the [transcription guide](docs/guide.md#transcription-options) for limitations and fallback behavior.

Where supported, talpo inserts text directly. For editors that require a paste, it temporarily uses the clipboard and restores its previous contents unless you copy something new. Clipboard managers may keep a copy. talpo never presses Return.

## Feedback

Choose **Report a Bug…** in the menu bar or open the [bug report form](https://github.com/2252scyii/talpo/issues/new?template=bug.yml). Include the version, target app, language and steps to reproduce. Use an invented sentence. Keep private transcripts, audio, keys and workspace IDs out of public reports.

## Development

Run `bash test.sh` from a signed-in macOS desktop session. It exercises English and Mandarin speech with synthetic audio, local recognition, keyboard and mouse gestures, history, editor detection, clipboard restoration, animation and update scheduling. Cloud and update tests use fixtures. See [Contributing](CONTRIBUTING.md) and [Pointer feedback](REHEARSAL.md).

## License

The original code is available under the [MIT License](LICENSE). The talpo name and logo identify the official project. Please use distinctive branding for independently distributed forks. The license grants no trademark rights.

The native header, runtime and model have [separate notices](Native/Notices/Sources.txt). The model and runtime binaries are fetched at build time.
