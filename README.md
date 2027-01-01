# Switcharoo

A keyboard-first macOS launcher, window switcher and workspace. The input stays put as you type. Its icon tells you what Return will do.

[![Switcharoo in action. Check the time, plot functions, browse files, dictate and control music.](assets/switcharoo-demo.gif)](assets/switcharoo-demo.mp4)

[Watch the 55-second walkthrough (MP4)](assets/switcharoo-demo.mp4) · [Light and dark launcher views](assets/launcher-modes.png)

The silent walkthrough uses offscreen app views with sample data and scripted interactions. Jump to **0:05** for calculations, **0:15** for window search, **0:20** for files, **0:28** for text and snippets, **0:35** for dictation, **0:41** for timers or **0:47** for layout and widgets.

## Try it

- Open the launcher with **⌥⌘Space** or your saved shortcut. Type `now` to check the time, then press Return to copy it. Toggle the shortcut to resume the current page, filter or draft. **Compact** opens with just a search field. Choose **Full** in **Settings · General** to start with a scrollable list.
- Press **⌘,**, type `layout` and press Return. Drag the bar itself, pull its lower-right corner to change its shape or use **Add widget**. Clocks, dates, batteries, music and the next running timer can appear with the launcher or stay on the desktop.
- In Settings, hover over the magnifier, press ⌘F or start typing to filter. Open **Window Management** to filter placements and edit shortcuts. Hover over each option in **Animations** to preview transitions. Try Instant, Fade, Smooth, Glide or Haze. Use the arrow keys to adjust animations and corners.
- Press **Tab** to search files, then **⌥Return** to open File Explorer. Navigate with H, J, K and L, press V for an outline or ⇧⌘N to detach the window.
- Open **Actions** with ⌘K on a result. Add a favorite to keep it at the top or reset the ranking for that item.
- Paste Markdown or Org notes and press Return to open **Text**. ⌘Q closes a standalone Text window and keeps Switcharoo running. Copy the raw text, open a separate window, or save a snippet.
- Hold **⌥Space** to talk and release to insert. Turn off **Hold shortcut to talk** under **Settings · Voice** for tap-to-toggle. Enable **Settings · Voice · Show live text** for a wider preview. Click the waveform or words to switch modes during a recording. Open **Voice Transcription** for review and click the history button to recover, edit or copy past dictations. Text is saved locally unless you turn off **Settings · Voice · Save dictations on this Mac**.
- Type `sin(x)` for a plot or `sin(x); cos(x)` to compare curves. Press Return to continue in Calculator. Type `today` to replace the graph with a date.
- Try `weather in London`, `BA1444`, `stock Apple` or `time from Paris to Lyon`. Return opens Google or Maps in the launcher. **Open in browser** continues in your default browser.
- Local clocks and dates follow macOS as you travel. Choose a city to pin that clock to a particular time zone.
- In **New timer**, enter a name and press Return. Type `in two hours and twenty minutes`, `90s` or `at 6:30 pm` and press Return again. The header shows the end time. Choose **Settings · Advanced · Show active timers in bar** to see the next countdown in the empty launcher. Click the time to open all timers.
- Use **⌥Tab** to find a window and **⌘Tab** to cycle. Use ⌃J and ⌃K to navigate results. Switcharoo combines on-screen windows, other Spaces and macOS Accessibility results.

[Corner options](assets/corners.png) · [Reference](docs/REFERENCE.md) · [Calculator coverage](CALCULATOR_PARITY.md)

## Build and check

Use macOS 14 or newer, a Swift toolchain with SwiftUI, CMake, Python 3 and stable Rust with rustfmt. A first build needs network access for the pinned SDK, Rust dependencies and ONNX Runtime.

```sh
./fetch-calculator-sdk.sh
./scripts/check.sh
```

The staged bundle is `.build/switcharoo.app`. The checks use hidden AppKit views. They do not install the app, download weights, record audio or send global keys. See [the test options](docs/REFERENCE.md#build-and-verify) before running interactive checks.

After building, install Pillow for Python 3 and run `./scripts/build-walkthrough.sh` to regenerate the README preview and walkthrough on macOS.

To install locally, use `./setup-dev-cert.sh` once for a stable signing identity and `./build.sh --install`. Grant Accessibility for switching and controlling windows. Calendar, microphone and notification permissions are requested by the corresponding tools.

Switcharoo source is MIT. The proprietary SoulverCore SDK is fetched separately for personal builds. Obtain the appropriate license before distributing an app containing it. See [notices](THIRD_PARTY_NOTICES.md) and [voice dependencies](lib/README.md).
