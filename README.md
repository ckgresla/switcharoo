# Switcharoo

A keyboard-first macOS launcher, window switcher and workspace. The input stays put as you type. Its icon tells you what Return will do.

![Light and dark launcher states](assets/launcher-modes.png)

## Try it

- Open the launcher with **⌥⌘Space** or your saved shortcut. Type `now` to check the time, then press Return to copy it. Dismiss an unfinished search and reopen it to resume.
- Press **⌘,**, type `layout` and press Return. Drag the bar itself, pull its lower-right corner to change its shape or use **Add widget**. Clocks, dates and short notes can appear with the launcher or stay on the desktop.
- Choose **Motion** in Settings. Try Instant, Fade, Smooth, Glide or Haze. Use the arrow keys to fine-tune Motion and Corners.
- Paste Markdown and press Return to read it privately. Open it in its own window or save it as a snippet. Open a snippet and choose **Append** to combine prompts.
- Open **Settings · Voice** to select or download a local Parakeet model. **⌃⌥⌘D** starts dictation and a second press inserts it. Use the waveform to review text first.
- Use **⌥Tab** to find a window and **⌘Tab** to cycle. Switcharoo combines on-screen windows, other Spaces and macOS Accessibility results.

[Offscreen walkthrough (MP4)](assets/switcharoo-demo.mp4) · [Corner options](assets/corners.png) · [Reference](docs/REFERENCE.md) · [Calculator coverage](CALCULATOR_PARITY.md)

## Build and check

Use macOS 14 or newer, a Swift toolchain with SwiftUI, Python 3 and stable Rust with rustfmt. A first build needs network access for the pinned SDK, Rust dependencies and ONNX Runtime.

```sh
./fetch-calculator-sdk.sh
./scripts/check.sh
```

The staged bundle is `.build/switcharoo.app`. The checks use hidden AppKit views. They do not install the app, download weights, record audio or send global keys. See [the test options](docs/REFERENCE.md#build-and-verify) before running interactive checks.

To install locally, use `./setup-dev-cert.sh` once for a stable signing identity and `./build.sh --install`. Grant Accessibility for switching and controlling windows. Calendar, microphone and notification permissions are requested by the corresponding tools.

Switcharoo source is MIT. The proprietary SoulverCore SDK is fetched separately for personal builds. Obtain the appropriate license before distributing an app containing it. See [notices](THIRD_PARTY_NOTICES.md) and [voice dependencies](lib/README.md).
