# Switcharoo reference

<img src="../Resources/AppIcon.png" width="96" height="96" alt="Switcharoo kangaroo logo">

## Launcher

The default shortcut is ⌥⌘Space. Existing shortcuts are preserved. To use ⌘Space, free it in Spotlight first, then open **Settings · Shortcuts**, choose Launcher and press the new combination. Right-click a shortcut to reset it.

| Key | Action |
| --- | --- |
| ⌘, | Open Settings in the active panel |
| ↓ or magnifier | Browse commands |
| Tab / ⇧Tab | Cycle search modes forward or backward, keeping the current query |
| ⌥Return in Files | Explore the selected folder or locate the file in its parent |
| ⌘Return in Files | Open a folder in Finder or reveal a file |
| ⌥⌘C in Files | Copy the selected path |
| ⌘K | Open or close Actions inside the launcher |
| ⇧⌘P | Add or remove the selected favorite |
| ⌃J / ⌃K | Move down / up in launcher results, Settings, Actions, Favorites or the window list |
| ⌘Q | Close the current tool window or dismiss the launcher. In a switcher, quit the highlighted app |
| ⌥Tab | Search windows |
| ⌘Tab | Cycle and release Command to switch |
| Shift with either switcher | Reverse direction |
| ⇧⌘D | Begin dictation for review |
| ⌥Space | Hold to dictate, release to insert |
| Esc | Clear a Settings filter, go back one page, or dismiss the launcher |

The default bar is 600 × 72 points with a magnifier and a blinking caret. The leading symbol changes with the input. Enter copies an answer, opens an HTTP(S) URL in the default browser, or opens a staged document. Bare domains use HTTPS. The launcher shortcut hides and resumes the same panel, including the current page, selection, filter and temporary document. Hiding a recording cancels capture. Submitting clears the search. Leaving Text discards the temporary document. Clicking elsewhere leaves the panel open.

Favorites appear first when browsing and searching. Exact titles still win when you type the full name. Existing pins carry over. The search bar stays clear and regular rows have no badges. Select a result and press **⌘K** or right-click it to add or remove a favorite. Open **⌘K → Manage Favorites** from an empty compact bar to edit several at once. Type to filter, then press Return to toggle the selected entry. **Reset Ranking** forgets only that item’s launch count and last use. It keeps the item’s favorite status and is unavailable if there is no history to clear.

Press **Tab** in the launcher to search Files, including folders. Press it again to return, or use **Esc** to leave any alternate mode. Right-click the leading icon to jump to a mode. In Files, an empty field shows recent documents. Return opens the selection. Use **Settings · Search · Tab modes** to disable Files, add a dedicated Snippets mode, or turn off content or semantic matches. Snippets searches both titles and bodies. Return copies and ⌘Return inserts.

Files uses Spotlight’s existing index under the home folder. The first time you enter Files, Switcharoo requests access to iCloud Drive, Desktop, Documents and Downloads in the background. macOS manages the permissions. You can decline any prompt and continue searching the locations you allowed. A grant refreshes your current search. Cloud-only names can appear if Spotlight knows about them. Opening one may download it. To verify an exact folder match with the app’s existing permissions, launch the signed bundle via Launch Services with `--folder-check "Folder Name"`. It skips hidden paths, app packages, node_modules and most of Library, with exceptions for cloud storage. Name matches appear first, then indexed contents, then related terms. The optional semantic search uses local English word embeddings to find related words and a sentence model to rank matching filenames when available. It does not upload queries or maintain a second copy of file contents. Coverage depends on Spotlight indexing, permissions and locally available language models. To run the integration checks on an indexed volume, use `FILE_SEARCH_TEST=1 ./test.sh`. The workspace keys are `filesMode`, `snippetsMode`, `fileContents` and `relatedFiles`.

Search the launcher for **Toggle System Appearance**, **dark mode** or **light mode** and press Return to switch the whole Mac. Auto stays enabled if it was on. This uses the private SkyLight session API, so a future macOS update could make the command unavailable. Switcharoo’s own theme preference is independent.

Use **Settings · General** to change appearance, animations, corners, login behavior and launcher size. Compact starts with the bar alone. Full opens the scrollable list. Browsing with ↓ or the magnifier does not change this preference. Select System, Light or Dark using the swatches. In **Animations**, hover or use ↑ and ↓ to preview a style. Replay repeats the sample and 1× toggles half speed. The checkmark shows the saved style. Click or press Return to apply the highlighted style. Hover over the magnifier to reveal the filter. Click it or press ⌘F to keep it open. Typing filters the current page immediately, even when the field is collapsed. ↑ and ↓ move, Return activates the selected row and Esc returns to the previous level. **Search** toggles applications, calculator, links, Google lookups, utility tools and snippets. Switcharoo’s own appearance and window management are configured only in Settings. Settings stays reachable. **Menu bar** controls Switcharoo's own status menu. Click the arrows to reorder enabled commands or press ⌥Return to move down and ⇧⌥Return to move up.

Choose **Restart Switcharoo** from the kangaroo menu bar icon to relaunch. A bundled helper waits for the app to exit. If Switcharoo stops unexpectedly, the helper offers **Restart Switcharoo** and **Dismiss** in a recovery menu. It exits on a normal quit, and it does not install a login item. Use **Quit Switcharoo** in the menu bar to stop the background app. My Schedule stays hidden from the launcher, menu bar and Settings. Its saved position in the menu is retained.

## Hidden Bar

Enable **Settings · Menu bar · Hidden Bar** (workspace key `hiddenBar`) on macOS 27 with the app in Applications and Accessibility enabled. Start with the bar expanded. Hold ⌘ and drag the pouch between the icons you want to hide on the left and keep on the right. Click the pouch to hide or show icons. It fills when icons are hidden, leaving a small line across the neck. The kangaroo follows the same rule. Expand the pouch to reach Restart, or ⌘-drag the kangaroo to the right to keep it visible. The independent recovery menu still appears after an unexpected exit. **Show All Menu Bar Icons** is also in Switcharoo’s menu and Settings. Run one menu bar organizer at a time.

Switcharoo reads icon positions through Accessibility. macOS groups icons by app, so a visible icon keeps the same app’s other icons visible. On macOS 27.2 the pouch also checks the positions of Keyboard Brightness, Screen Mirroring, Display, Bluetooth, Sound, Battery and Wi-Fi. The pouch, clock and Control Center remain available. Other system extras, including AirDrop and Now Playing, can disappear on either side because the native interface does not offer independent controls for them.

The native restriction can obscure the name of the app using the microphone or camera. Switcharoo shows all icons throughout capture and while the pointer is near the clock so you can open Notification Center. It restores the collapsed layout afterward unless you choose **Show All Menu Bar Icons**. Clicking the pouch during capture queues a collapse for when capture ends. A second click cancels it. An idle microphone or camera does not trigger expansion. Switcharoo releases the restriction on exit. This private macOS interface can change in future releases and may hide apps running outside Applications.

The `--menu-check` diagnostic checks icon placement, cancellation, capture handling and recovery signals without hiding real menu items.

## File Explorer

Press Tab for quick file search, then ⌥Return to explore the selection. With no selection, Explorer opens Home. You can also run **File Explorer** from the main launcher. Esc backs out of a filter, preview or marks before returning to your search. The back arrow returns directly.

| Key | Action |
| --- | --- |
| J / K or ↓ / ↑ | Move down or up |
| H / L or ← / → | Go to the parent or enter a folder. In Outline, collapse or expand a branch |
| V | Switch between Columns and Outline |
| Space | Expand or close the preview |
| Return | Open the item in its default application |
| ⌘Return | Open a folder in Finder or select a file there |
| ⇧⌘N | Move the current session into a separate window |
| / or ⌘F | Filter the visible list by name. Esc clears the filter |
| Tab / ⇧Tab | With the filter open, switch between editing the query and navigating matches with H/J/K/L. Both the query and selection stay in place |
| A | Visit Applications. The locations menu also includes System Applications |
| ⌘D | Add or remove the current folder from Favorites |
| M | Mark or unmark an item. The menu can reveal marked items together |
| ⌥⌘C | Copy marked paths or the current path |
| R | Rename the selection. Return confirms and Esc cancels. Existing names cannot be overwritten |
| ⌘R | Refresh the directory |
| ⇧⌘. | Show or hide hidden files |

Drag the lower-right handle to resize the launcher’s Explorer. Use the arrow in the top right to detach it. The two surfaces remember their sizes separately. Detached windows support normal macOS resizing, minimizing, full screen and ⌘W. Opening an item keeps a detached window available. Drag a row to another app to share the file.

Directory listings run in the background. Columns uses Quick Look thumbnails, a scrollable text excerpt (up to 128 KiB) and native PDF previews. It shows application icons and paths and lists a few names for folders. Files reported as undownloaded by iCloud show a placeholder. The diagnostic flag `--explorer-check` exercises the native views offscreen with temporary fixtures and records open/reveal requests without launching applications.

## Calculator

Type directly in the launcher or open Calculator. A date, conversion or arithmetic expression shows just its answer. A function such as `sin(x)`, `y = x²` or `f(x) = 2x + 1` produces a plot. Use `plot 4` for a horizontal line. An equation such as `x² = 4` goes to the solver. A relation such as `x² + y² = 4` draws its contour.

Press Return on a plot to open Calculator with that input. Use a semicolon between curves, for example `sin(x); cos(x)`. Click a curve label to hide or show it. Hover to inspect the nearest sampled point, drag to pan and use the zoom and reset controls beneath the graph. Single-letter parameters such as `a` and `b` in `a*x+b` get sliders. Switching back to `today` clears the graph.

## Google lookups

The launcher recognizes `weather in London`, `stock Apple`, `$AAPL`, `BA1444 tomorrow` and `time from Paris to Lyon by car`. Press Return or click the lookup control to send that query to Google in a nonpersistent WebKit session. Esc returns to the original query. **Open in browser** (⌘Return) opens the page externally. A selected external result needs confirmation. Google controls availability, consent, freshness, and formatting. The embedded pages cannot feed figures back into an equation. Turn recognition off in **Settings · Search · Google lookups**. Workspaces saved with an older source list can opt in there.

## Layout and configuration

**Settings · General · Corner infill** adds black outer corners to each screen. This optional display overlay lets clicks through and stays separate from the launcher’s corner slider. Set `cornerInfill` to true to enable it in the workspace file.

**Layout · Add widget · Music** follows the macOS Now Playing session, including browser players that publish media controls. Click the pill to show artwork, transport controls and a draggable timeline. Live streams and players without seeking have a read-only timeline. The latest item stays in memory when playback ends. Removing the last music widget stops the listener and clears it. The integration uses the bundled MediaRemote Adapter and a private macOS interface that may change after a system update.

Both the pill and the expanded waveform follow the current player’s measured audio by default. Drag the circular handle or click the timeline to seek. Pause, silence and unavailable audio leave a flat line. Click the waveform button to turn levels off or back on. Switcharoo remembers this choice across players and restarts.

macOS 14.2 and later may ask for audio capture permission. Switcharoo only taps the active player or its bundled output helper during playback while the widget is visible. Tabs sharing the same audio process may contribute to the levels. Audio is discarded after measurement. Only recent levels and the current track’s peak history stay in memory. Protected streams and some browser helpers may provide no audio. If the waveform icon is crossed out, check macOS audio capture permissions and toggle levels off and on to retry.

Drag the top or bottom margin of the bar to position it. Hold Option at release to bypass snapping. Choose **Settings · Layout** or right-click the magnifier and choose **Edit layout**. The launcher stays open with the same alignment guides used during a normal bar drag. Drag the grip on the left to move it, including across displays. Pull the lower-right grip diagonally inward for rounder corners or outward for flatter ones. Use **Add widget** (⌘N) to place a clock, date, battery readout or timer and drag it into position. Preview Compact, Standard or Large before adding a widget. Right-click a widget to change its style, background or visibility, or to remove it. A compact clock shows the time alone. Large adds the weekday and date in the chosen zone. Use **Settings · Advanced · Bar clock** for the time format inside the launcher. The optional per-widget `style` and global `barClockStyle` accept `compact`, `standard` or `large`. Existing widgets default to Standard. Positions and corners save when you release the mouse. Return or Esc leaves Layout.

In **Settings · General**, drag the Corners slider to preview a radius from 0 to 36 points. With an empty filter, use ↑ and ↓ to select Animations or Corners and ← and → to adjust the value. The number menu offers three preset shapes. Smooth is the default. Instant skips animation, Fade changes opacity, Glide adds vertical movement and Haze briefly softens content. macOS Reduce Motion overrides the stored preference.

Search results can grow upward near a screen edge. The input returns to its saved position when leaving a tall page.

Timers shows the nearest running deadline. Batteries shows the Mac and connected accessories with battery data reported by macOS, rotating through three readings at a time. A shared background refresh runs every two minutes while the widget is visible. Device readings stay in memory. Local clocks use `"zone": "system"`. The clock picker defaults to **Follow system time zone**. Explicit city clocks keep their zone. Date widgets, `now` and the bar clock follow macOS. The calculator worker restarts on the next evaluation after a time zone change. Each of the 12 available widget slots has an optional background and an **Always show** switch. The default is to appear with the launcher. Right-click the time result to add a local clock. Right-click a widget to remove it.

The directory is `~/Library/Application Support/switcharoo`. **Advanced** reveals or reloads the configuration. For external edits, start from a copy of `workspace.json`, or generate defaults for a new file. Validate the candidate before replacing the file atomically and sending the reload notification.

```sh
bin=.build/switcharoo.app/Contents/MacOS/switcharoo
"$bin" --default-workspace
"$bin" --validate-workspace /path/to/candidate.json
"$bin" --reload-workspace
```

`fullLauncher`, `showTimers` and `showTime` default to false. `saveDictations` defaults to true. Older `clearOnDismiss` and `showVoice` flags are ignored. These keys contain preferences only.

`sources` and `menu` are arrays of unique IDs. The order in `menu` is the display order. An empty menu hides the status icon. `corners` accepts `rounded`, `soft` or `flat`. An optional numeric `radius` from 0 to 36 overrides the preset. The optional `motion` accepts `instant`, `fade`, `smooth`, `glide` or `haze`. The optional `position` stores `displayID`, `centerX` and `top`. The `clocks` array accepts a UUID `id`, a time zone `zone`, `label`, normalized center coordinates `x` and `y` measured from the bottom left, a numeric `display`, and optional `kind` (clock, date, batteries, music or timers), `background` and `alwaysVisible`. Legacy text widgets remain readable in this file. Secrets do not belong here.

## Text and Snippets

Paste multiline text, a Markdown or Org heading, or more than 400 UTF-8 bytes. Org display supports titles, outlines, tasks, common inline styles, links, quotes and source blocks. It never runs code or expands includes. Text accepts up to 2 MB and supports headings, lists, task markers, quotes, fenced code and inline formatting. Return opens Text. ⌘O opens a detachable native window. **Copy raw text** preserves the source. Documents stay in memory unless you save a snippet.

Snippets are stored separately as plaintext in `snippets.json`. Use ⌘F to search the library, ⌘N to start a draft, and ⌘S to save. Esc returns to the library, where **Continue draft** reopens unsaved edits. Choosing a snippet from launcher results copies it. Insert uses the clipboard and checks the previous app's process ID, Accessibility permission and clipboard change count before sending Paste.

## Voice

Hold **⌥Space** to record. The 172 × 40 point waveform appears centered on the display under the pointer, 15 points above the bottom of the work area. The recording light is black in Light mode and white in Dark mode. It lights up when audio samples arrive and stays lit through silence. The meter shows about two seconds of speech and attenuates quiet background noise. Release to transcribe and insert. The light becomes a ring and a pulse travels across the meter while processing, keeping both the pill and the live-text view at their original sizes. Instant and Reduce Motion use a static indicator. Under **Settings · Voice**, disable **Hold shortcut to talk** to press once to start and again to finish. **Copy only** leaves the dictation on the clipboard. **Restore clipboard after pasting** restores previous items if the clipboard has not changed. The configuration keys are `pushToTalk`, `copyVoiceOnly` and `restoreVoiceClipboard`. Esc cancels. Automatic paste needs Accessibility and the same editable field focused before and after dictation. Finder, the desktop, secure or read-only controls, uncertain targets and focus changes leave the transcript on the clipboard. Clipboard restoration only runs after sending Paste. If another app owns the shortcut, release it there or change **Settings · Shortcuts · Voice Transcription**. Your saved binding takes precedence.

**Settings · Voice · Vocabulary** accepts one name or phrase per line. Use ⌘S to save. Disable cleanup to keep fillers and stutters. If enabled, leave the filler list empty for language defaults or replace it with your own words. These lists are stored in local app preferences. **Play recording sounds** and **Add a space after dictation** are off by default.

**Settings · Voice · Show live text** adds a wider preview above the waveform. It estimates the last six seconds of speech locally, up to once a second. Provisional words can change. The complete recording is decoded separately before saving or pasting, and provisional predictions are never saved. Click the waveform to see words or click the words to switch back for this recording. The waveform skips preview inference. The optional configuration key is `liveDictation`.

Open **Voice Transcription** in the launcher to record for review. Use the history icon (⇧⌘H) to search recent text, copy a row, open and edit an entry, save with ⌘S, or delete it. Esc steps back to your current draft. History records each finished utterance before delivery, even when the previous app does not accept Paste. A combined review draft is separate from individual recordings.

Switcharoo saves text and timestamps by default in a local SQLite file, `~/Library/Application Support/switcharoo/Voice/history.sqlite3`. The file is owner-only and unencrypted. Entries remain until deleted. **Settings · Voice · Save dictations on this Mac** controls future saves. Turning it off leaves existing entries available. Switcharoo does not import Handy transcripts or store audio files. The microphone feeds a serial worker in chunks, preferring pauses after 25 seconds and cutting at about 50 seconds. There is no total duration limit. Continuous speech at the boundary can split a word. A partial result is held for review.

**Settings · Voice** selects or downloads Parakeet V2 or V3. **On this Mac** indicates an external model. To become independent of Handy's data directory, choose **Keep a copy in Switcharoo**, wait for **In Switcharoo**, then verify a dictation. The original model and Handy history remain untouched. See [model discovery](../lib/README.md).

## Window management

40 built-in actions cover halves, quarters, thirds, two-thirds, fourths, sixths, maximize, maximize one axis, center, edge moves, grow/shrink, display moves, fullscreen, undo/redo, and a centered 800 × 1,000 point Chat Window. Repeating a half moves to the adjacent display by default, matching the audited Raycast setting. The defaults follow the Raycast bindings used during development, including Control+Option+Left/Right, Return to maximize, and C to center.

In **Settings · Window Management**, type to filter, press Return to edit and ⌘S to save. The ellipsis menu offers custom commands, layout capture, import and export. Settings support shortcut recording, custom point or percentage sizes and offsets, nine anchors, display targeting, desktop/tile gaps, repeated-half cycling, aliases, import/export, and saved layouts. Capture records visible windows; restore matches windows in running apps by title with an ordinal fallback. Closed windows and unavailable apps are reported; they are not launched. A disconnected saved display falls back to the current display.

Shortcuts first check the focused window and the window containing the focused control. A brief focus gap gets one retry. A switcher selection always targets its exact window. Switcharoo never substitutes another process with the same bundle ID. If macOS disables window access after an app update, save your work and reopen the affected app. Run `.build/switcharoo.app/Contents/MacOS/switcharoo --wm-target-check` for the selection checks and offscreen warning previews. Add a process ID to test that app’s window lookup without moving anything.

Settings are stored in `~/Library/Application Support/switcharoo/window-management.json`, with the preceding saved version in `.json.previous`. Invalid settings remain on disk and disable global window shortcuts until repaired. For shortcut conflicts, disable matching bindings in other apps and choose **Retry Shortcuts**. Window commands remain accessible when global shortcuts are paused.

**Window Search** (⌥Tab by default) uses the launcher’s 600 × 72 point field and corner setting. Type a window title or app name to filter the list. Use ↑ and ↓ to select a window and Return to focus it. **Quick Switcher** (⌘Tab by default) uses the same 600-point list and 42-point rows without the search field and commits on modifier release. Both bindings can be changed in **Settings · Shortcuts**. Run `.build/switcharoo.app/Contents/MacOS/switcharoo --window-search-preview` to render sample windows in both themes under `/tmp/switcharoo-style-window-*.png` without opening a panel onscreen.

The switcher takes one WindowServer snapshot, separates visible and other-Space windows and combines them with background Accessibility results. Standard windows and fullscreen documents remain eligible. Known panels, helpers and unconfirmed transparent or tiny surfaces are filtered. A fullscreen ID may remain available for up to ten minutes after a missing AX reply. Both switchers keep every running foreground app available across Spaces. If macOS only reports auxiliary windows, Switcharoo picks one plausible WindowServer surface or offers the app itself. Each confirmed document remains independently selectable. The index combines the app’s window list with its main and focused windows by ID, then revalidates previously seen windows when changing Spaces. For apps such as Books that can omit a fullscreen reader at startup, a unique document command in the app’s Window menu can restore the missing target without opening the menu. Quick Switcher freezes its list until you release the modifier. Run `.build/switcharoo.app/Contents/MacOS/switcharoo --index-benchmark` to time read-only enumeration without changing focus. Append `--expect-windows ID1 ID2` to verify that one app has exactly those titled windows before and after refresh. The opt-in fullscreen test requires both a desktop window and a fullscreen window in the same process.

The external-window executor uses a bounded serial queue, AX timeouts, readback, and per-window undo/redo history. Switcharoo's own tool windows use AppKit on the main thread. Window switching remains independent of calendar loading and timer updates.

This is a first implementation, not a claim of full Raycast parity. It does not include drag-to-edge snapping, automatic tiling rules, moving windows between Spaces, or Raycast's full extension ecosystem. App minimum sizes and macOS fullscreen constraints still apply. Saved layouts currently exclude Switcharoo's own utility windows.

## Calculations

See [calculator coverage](../CALCULATOR_PARITY.md) for examples, actions, tests and limits. The app requests a currency pair from Google Finance for live quotes. Stale cached data is labeled.

## Utility windows

**My Schedule** displays events from calendars configured in macOS. Connect calendars in the window to grant access. Choose a day, search events, filter calendars, expand details, copy details, or open recognized meeting links. This version reads events; event creation and editing remain in Calendar. No permission prompt appears merely from starting Switcharoo.

Enable **Settings · Advanced · Show active timers in bar** to show the soonest remaining time and the number of other running timers. Click the indicator for the complete list. The same page controls the clock.

**Timers** opens a list with the newest timer first. Press ⌘N or click **+** to create a timer. Name the timer and press Return to move to When. Enter minutes, `mm:ss`, `hh:mm:ss`, `90s`, `1h 15m`, `two hours and twenty minutes` or `at 7:30 pm`. Use `at` or `until` for local clock times. A past time targets the next occurrence within 24 hours. The chevron opens common durations. Check the local end time and press Return or click Play. The circle on the left pauses or resumes a timer. The menu beside the time offers Rename, Restart and Delete. The app supports custom durations from one second to 24 hours, pause/resume, persisted deadlines, and local notifications. Sleep does not slow the countdown. Notifications require macOS permission; when disabled, Switcharoo plays a sound at completion while it is running. Up to 64 independent named timers can run together. Each has separate pause/resume, restart, deletion, and notification state. System notification delivery may be affected by Focus settings.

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
LONG_VOICE_TEST=1 VOICE_TEST=1 ./scripts/check.sh
./scripts/build-walkthrough.sh
```

The check script runs Rust tests and Swift checks, stages and verifies a signed app, tests the calculator worker and checks the workspace and Settings with hidden native views. An AppKit session is required. The voice option needs an installed model and uses synthetic speech. The long test also checks that 208 seconds of speech survive chunking and a read from a temporary history database. To exercise a fresh model download in a temporary folder, run `cargo test --manifest-path lib/handy/Cargo.toml --release --locked fresh_install -- --ignored`.

Run `.build/switcharoo.app/Contents/MacOS/switcharoo --lookup-check` to load a sample London weather query from Google in a hidden web view. This opt-in diagnostic needs a network connection.

The walkthrough script uses the staged bundle and offscreen sample panels. It generates `assets/switcharoo-demo.mp4` with scripted cursor movements and transitions, then verifies frame timing and keyframe spacing. It needs access to the macOS H.264 encoder. For local development only, `DESKTOP_TESTS=1 ./scripts/check.sh` additionally takes focus, opens a temporary fullscreen Space and moves disposable fixture windows. It requires Accessibility. Do not run it while the desktop is in use.

Use `./build.sh --build-only` to stage a bundle. `./build.sh --install` replaces and starts the installed app, keeping a backup in `.build/installed-backups`. A stable Switcharoo Dev identity is required to replace an existing installation. See [notices](../THIRD_PARTY_NOTICES.md) before sharing a build.

## Source map

`Sources/App` coordinates startup, `Launcher` owns presentation and search, `Switcher` owns discovery and focus, `Windows` handles geometry and actions, and `Shortcuts` registers bindings. `Workspace` holds Settings, persistence and tools. `Calculator` and `Dictation` talk to their separate workers. Native integration fixtures live in `Diagnostics`. Unit tests live in `Tests`.

The optional GitHub Actions configuration in `scripts/macos-checks.yml.example` is inactive. The local checks run independently of Actions.
