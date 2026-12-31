# Switcharoo reference

<img src="../Resources/AppIcon.png" width="96" height="96" alt="Switcharoo kangaroo logo">

## Launcher

The default shortcut is ⌥⌘Space. Existing shortcuts are preserved. To use ⌘Space, free it in Spotlight first, then open **Settings · Shortcuts**, choose Launcher and press the new combination. Right-click a shortcut to reset it.

| Key | Action |
| --- | --- |
| ⌘, | Open Settings in the active panel |
| ↓ or magnifier | Browse commands |
| ⌘K | Contextual actions for the current result or bar |
| ⌥Tab | Search windows |
| ⌘Tab | Cycle and release Command to switch |
| Shift with either switcher | Reverse direction |
| ⇧⌘D | Begin dictation for review |
| ⌃⌥⌘D | Start dictation or finish and insert |
| Esc | Clear a Settings filter, go back one page, or dismiss the launcher |

The default bar is 600 × 72 points with a blinking caret and a waveform button. The leading symbol changes with the input. Enter copies an answer, opens an HTTP(S) URL in the default browser, or opens a staged document. Bare domains use HTTPS. Dismissing the launcher preserves an unfinished query by default. Submitting clears it. Temporary documents are discarded on dismissal.

Use **Settings · General** to change appearance, motion, corners, login behavior and query retention. Type to filter the current page. ↑ and ↓ move, Return activates the selected row and Esc returns to the previous level. **Search** toggles applications, window commands, layouts, calculator, links, utility tools, snippets and appearance results. Settings stays reachable. **Menu bar** controls Switcharoo's own status menu. Click the arrows to reorder enabled commands or press ⌥Return to move down and ⇧⌥Return to move up.

## Layout and configuration

Drag the top or bottom margin of the bar to position it. Hold Option at release to bypass snapping. Choose **Settings · Layout** or right-click the magnifier and choose **Edit layout**. The launcher stays open while you arrange it. Drag the grip on the left to move it, including across displays. Pull the lower-right grip diagonally inward for rounder corners or outward for flatter ones. Use **Add widget** (⌘N) to place a clock, date or note and drag it into position. Right-click a widget to change its background or visibility or remove it. Positions and corners save when you release the mouse. Return or Esc leaves Layout.

In **Settings · General**, drag the Corners slider to preview a radius from 0 to 36 points. With an empty filter, use ↑ and ↓ to select Motion or Corners and ← and → to adjust the value. The number menu offers three preset shapes. Smooth is the default. Instant skips animation, Fade changes opacity, Glide adds vertical movement and Haze briefly softens content. macOS Reduce Motion overrides the stored preference.

Search results can grow upward near a screen edge. The input returns to its saved position when leaving a tall page.

Add clocks with time zones, a date or a short note. Each of the 12 available widget slots has an optional background and an **Always show** switch. The default is to appear with the launcher. Right-click the time result to add a local clock. Right-click a widget to remove it.

The directory is `~/Library/Application Support/switcharoo`. **Advanced** reveals or reloads the configuration. For external edits, start from a copy of `workspace.json`, or generate defaults for a new file. Validate the candidate before replacing the file atomically and sending the reload notification.

```sh
bin=.build/switcharoo.app/Contents/MacOS/switcharoo
"$bin" --default-workspace
"$bin" --validate-workspace /path/to/candidate.json
"$bin" --reload-workspace
```

`sources` and `menu` are arrays of unique IDs. The order in `menu` is the display order. An empty menu hides the status icon. `corners` accepts `rounded`, `soft` or `flat`. An optional numeric `radius` from 0 to 36 overrides the preset. The optional `motion` accepts `instant`, `fade`, `smooth`, `glide` or `haze`. The optional `position` stores `displayID`, `centerX` and `top`. The `clocks` array accepts a UUID `id`, a time zone `zone`, `label`, normalized center coordinates `x` and `y` measured from the bottom left, a numeric `display`, and optional `kind` (clock, date or text), `background` and `alwaysVisible`. Short notes are plaintext in this file. Secrets do not belong here.

## Reader and Snippets

Paste multiline text, a Markdown heading or more than 400 UTF-8 bytes. Reader accepts up to 2 MB and supports headings, lists, task markers, quotes, fenced code and inline formatting. Return opens Reader, ⌘O opens a detachable native window. Copy Markdown preserves the source. Documents stay in memory unless you save a snippet.

Snippets are stored separately as plaintext in `snippets.json`. Use ⌘F to search the library, ⌘N to start a draft, **Append** to add a second snippet and ⌘S to save. Esc returns to the library, where **Continue draft** reopens unsaved edits. Choosing a snippet from launcher results copies it. Insert uses the clipboard and checks the previous app's process ID, Accessibility permission and clipboard change count before sending Paste.

## Voice

**Settings · Voice** lists available Parakeet models. Automatic uses existing Handy weights when available. Downloads require an explicit action. Audio stays in memory for up to three minutes. Review, copy, insert or save the transcript. Switching away during recording cancels the session. [Model discovery and provenance](../lib/README.md) describes supported versions.

## Window management

40 built-in actions cover halves, quarters, thirds, two-thirds, fourths, sixths, maximize, maximize one axis, center, edge moves, grow/shrink, display moves, fullscreen, undo/redo, and a centered 800 × 1,000 point Chat Window. Repeating a half moves to the adjacent display by default, matching the audited Raycast setting. The defaults follow the Raycast bindings used during development, including Control+Option+Left/Right, Return to maximize, and C to center.

Settings support shortcut recording, custom point or percentage sizes and offsets, nine anchors, display targeting, desktop/tile gaps, repeated-half cycling, aliases, import/export, and saved layouts. Capture records visible windows; restore matches windows in running apps by title with an ordinal fallback. Closed windows and unavailable apps are reported; they are not launched. A disconnected saved display falls back to the current display.

Settings are stored in `~/Library/Application Support/switcharoo/window-management.json`, with the preceding saved version in `.json.previous`. Invalid settings remain on disk and disable global window shortcuts until repaired. For shortcut conflicts, disable matching bindings in other apps and choose **Retry Shortcuts**. Window commands remain accessible when global shortcuts are paused.

The external-window executor uses a bounded serial queue, AX timeouts, readback, and per-window undo/redo history. Switcharoo's own tool windows use AppKit on the main thread. Window switching remains independent of calendar loading and timer updates.

This is a first implementation, not a claim of full Raycast parity. It does not include drag-to-edge snapping, automatic tiling rules, moving windows between Spaces, or Raycast's full extension ecosystem. App minimum sizes and macOS fullscreen constraints still apply. Saved layouts currently exclude Switcharoo's own utility windows.

## Calculations

See [calculator coverage](../CALCULATOR_PARITY.md) for examples, actions, tests and limits. The app requests a currency pair from Google Finance for live quotes. Stale cached data is labeled.

## Utility windows

**My Schedule** displays events from calendars configured in macOS. Connect calendars in the window to grant access. Choose a day, search events, filter calendars, expand details, copy details, or open recognized meeting links. This version reads events; event creation and editing remain in Calendar. No permission prompt appears merely from starting Switcharoo.

**Timers** opens a list with the newest timer first. Press ⌘N or click **+** to create a timer. Type minutes or `mm:ss` or `hh:mm:ss` and press Return. The ring pauses or resumes a timer. The menu beside the time offers Rename, Restart and Delete. The app supports presets, custom durations from one second to 24 hours, pause/resume, persisted deadlines, and local notifications. Sleep does not slow the countdown. Notifications require macOS permission; when disabled, Switcharoo plays a sound at completion while it is running. Up to 64 independent named timers can run together. Each has separate pause/resume, restart, deletion, and notification state. System notification delivery may be affected by Focus settings.

Native tool windows share `ToolWindowHost`; new utilities can register a SwiftUI view without coupling it to window enumeration or the AX executor.

## Links

- `switcharoo://show` or `switcharoo://quick`
- `switcharoo://schedule` or `switcharoo://schedule?fullscreen=true`
- `switcharoo://timer` or `switcharoo://timer?fullscreen=true`
- `switcharoo://preferences`
- `switcharoo://window?id=right-half`
- `switcharoo://layout?id=LAYOUT_UUID`
- `switcharoo://resize?width=800&height=1000&anchor=center`
- `switcharoo://snap` renders the switcher to `/tmp/switcharoo-ui.png`
- `switcharoo://login-on` / `switcharoo://login-off`

## Build and verify

```sh
./fetch-calculator-sdk.sh
./scripts/check.sh
VOICE_TEST=1 ./scripts/check.sh
./scripts/build-walkthrough.sh
```

The check script runs Rust tests and Swift checks, stages and verifies a signed app, tests the calculator worker and checks the workspace and Settings with hidden native views. An AppKit session is required. The voice option needs an installed model and uses synthetic speech. To exercise a fresh model download in a temporary folder, run `cargo test --manifest-path lib/handy/Cargo.toml --release --locked fresh_install -- --ignored`.

The walkthrough script uses the staged bundle and offscreen sample panels. It generates `assets/switcharoo-demo.mp4` with scripted cursor movements and transitions, then verifies frame timing and keyframe spacing. It needs access to the macOS H.264 encoder. For local development only, `DESKTOP_TESTS=1 ./scripts/check.sh` additionally takes focus, opens a temporary fullscreen Space and moves disposable fixture windows. It requires Accessibility. Do not run it while the desktop is in use.

Use `./build.sh --build-only` to stage a bundle. `./build.sh --install` replaces and starts the installed app, keeping a backup in `.build/installed-backups`. A stable Switcharoo Dev identity is required to replace an existing installation. See [notices](../THIRD_PARTY_NOTICES.md) before sharing a build.

## Source map

`Sources/App` coordinates startup, `Launcher` owns presentation and search, `Switcher` owns discovery and focus, `Windows` handles geometry and actions, and `Shortcuts` registers bindings. `Workspace` holds Settings, persistence and tools. `Calculator` and `Dictation` talk to their separate workers. Native integration fixtures live in `Diagnostics`. Unit tests live in `Tests`.

The optional GitHub Actions configuration in `scripts/macos-checks.yml.example` is inactive. The local checks run independently of Actions.
