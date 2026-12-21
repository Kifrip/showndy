<p align="center">
  <img src="docs/icon.png" width="104" height="104" alt="Showndy app icon">
</p>
<h1 align="center">Showndy</h1>
<p align="center"><strong>Show it. Say it. Share it.</strong></p>
<p align="center">
  <a href="https://github.com/Kifrip/showndy/releases/latest">Download for macOS</a>
  · <a href="#record-a-clip">Quick start</a>
  · <a href="#build-from-source">Build from source</a>
</p>

Showndy is a macOS menu bar recorder for showing a bug, explaining a change or sending a quick walkthrough. Press **Option + V** to record your screen and voice. Press it again and paste the video path into a chat with a local AI assistant.

## Install

Requires **macOS 15 or later** on Apple silicon or Intel.

1. Download the universal ZIP from the [latest release](https://github.com/Kifrip/showndy/releases/latest). The matching `.sha256` file lets you verify the download with `shasum -a 256 -c <checksum-file>` in the same folder.
2. Unzip it, move **Showndy.app** to Applications and open it. Look for the record icon in the menu bar.
3. On your first recording, grant screen recording access and, if enabled, microphone access. Restart Showndy if macOS asks.

The app is ad hoc signed. It has no Apple Developer ID signature or notarization. If macOS blocks the app, verify the download and follow [Apple’s instructions for opening a trusted app](https://support.apple.com/en-us/102445). You can also build from source.

## Record a clip

| Action | What happens |
| --- | --- |
| Press **⌥V** | Showndy prepares the capture. Wait for the red dot and timer before speaking. |
| Show the problem | The pointer and clicks are visible in the recording. The timer stays on screen. |
| Press **⌥V** again | Showndy finalizes the MP4. A green confirmation means the path is on the clipboard. |
| Press **⌘V** in your chat | Review the short request and the local video path before sending. |

The menu lets you record the display under your pointer, the front window or a selected area. For a region, drag to select it or press **Esc** to cancel. You can turn the microphone off. Showndy remembers your choices.

**A path only works if the recipient can read files on your Mac.** For a browser chat or another computer, attach the MP4 yourself. Showndy never sends the recording.

## Files and privacy

- Clips stay in `~/Movies/Showndy/` until you remove them. Recording starts on request. There is no rolling buffer. Showndy creates a private folder for your account. If you already have a folder with that name, it must be a directory you own with permissions set to `700`.
- The MP4 uses H.264 at up to 30 fps and 3840 × 2160. With the microphone on, the MP4 includes your voice. System audio is excluded.
- Showndy also saves a matching M4A in the background by copying the AAC audio without re-encoding it. You can start another recording immediately. With the microphone off you get just the silent MP4.
- Showndy does not transcribe speech. It copies a short English request and the MP4 path. Clipboard managers and Universal Clipboard may retain or sync that text.
- Before sharing, check the video for notifications, private windows and sensitive details. The microphone can pick up nearby conversations.

## Build from source

Install the Xcode Command Line Tools with a macOS 15 or newer SDK. The app uses Apple frameworks and has no third-party runtime dependencies.

```sh
git clone https://github.com/Kifrip/showndy.git
cd showndy
./build.sh
open build/Showndy.app
```

Run `./Tests/run.sh` to check clipboard delivery, audio extraction, overlapping recordings and the status indicator. The tests use FFmpeg to generate synthetic clips. They do not capture your screen or microphone.

## Releases

Every branch push runs tests and builds a universal app. A successful push to `main` publishes a stable [GitHub Release](https://github.com/Kifrip/showndy/releases). Pushes to other branches publish prereleases. Pull requests and manual runs produce [build artifacts](https://github.com/Kifrip/showndy/actions) only.

The workflow run number sets the build number. Build 1 is version 1.2.0, build 2 is 1.2.1, and so on. Version gaps are expected when a run does not publish. Each release includes a ZIP and SHA-256 checksum. To package a local build, run `./scripts/package-release.sh` after `./build.sh`.

## Reuse

This repository is public for inspection. No open-source license has been granted. Contact [DevOps Wizards](mailto:contact@devops-wizards.eu) about reuse or redistribution of the code or branding.

---

<img src="Resources/devops-wizards.svg" width="36" alt="DevOps Wizards">

Made by [DevOps Wizards ↗](https://devops-wizards.eu/) · [devops-wizards.eu](https://devops-wizards.eu/)

Want a tool like this? [contact@devops-wizards.eu](mailto:contact@devops-wizards.eu)
