# Cutkind agent instructions

## Product

Cutkind is a local-first editor for vertical and landscape video. It is three native apps:

| App | Location | Stack | Project file |
| --- | --- | --- | --- |
| Mac | `src/`, `qml/`, `CMakeLists.txt` | C++20, Qt 6, QML, MLT 7, FFmpeg | `.cutkind` (JSON, references local media paths) |
| iPhone and iPad | `ios/` | Swift, SwiftUI, AVFoundation, iOS 18+ | `.cutkindios` (includes the source videos) |
| Android | `android/` | Kotlin, Jetpack Compose, Media3, Android 10+ | `.cutkindandroid` (includes sources) |

The apps share behavior, not code. On all three, editing, preview, project recovery, and MP4 export must work offline without an account or watermark. Transcription always runs on the device. Only model setup may download files.

## Parity across Mac, iOS, and Android

All three apps must offer the same features. A feature or fix requested for one platform is requested for all of them. It is complete only when it works and is tested on Mac, iPhone, iPad, and Android.

1. Before editing, read the feature's row in [docs/PLATFORM-PARITY.md](docs/PLATFORM-PARITY.md) and the matching code in each app.
2. Implement and test it on every platform in the same task. Match timing, value ranges, defaults, names, and rendered output. Adapt the interaction to touch or pointer.
3. If a platform lacks a prerequisite, such as multiple tracks, say so before starting and propose building the prerequisite first. If the user chooses to continue, mark the row **Open** with the reason. Do not call the feature complete.
4. Never add a disabled or non-working control as a placeholder.
5. Only operating system conventions are exempt, such as the menu bar, Finder, and the share sheet. The underlying action must still exist on every platform. Any other exception needs the user's approval, recorded in the parity table.
6. Update the parity table. End the task with the result and tests for each platform.

### Shared behavior

- Effect, transition, and blend IDs, names, ranges, and defaults come from the Mac catalogs in `src/effects.cpp`. Use the same IDs on every platform.
- Put cross-platform test projects and expected values in `shared/fixtures/`, starting with the next feature that is built on all platforms. Each app's tests must read the same files.
- Compare timing and durations exactly. Compare rendered frames with a stated tolerance, because each platform uses different encoders and color handling.

### Menu, submenu and dropdown contrast

- Pair foreground and background in every state. Keep the field, its arrow and inactive rows light on dark, even while the popup is open. On Mac, use dark ink (`#20122d`) for text, icons and checkmarks on the rose highlight (`#f0b4ca`, pressed `#d998ad`). Apply the same pairing to the initial selection, pointer hover, keyboard navigation and press. Keep the current choice identifiable when the highlight moves.
- Use `CutComboBox` for Mac dropdowns, `CutMenu` for every menu and submenu, and `CutMenuItem` for explicit and dynamically inserted rows. `CutMenu` supplies the same delegate for actions and submenu headers. Use the row's `ink` for custom labels and icons. Preserve the system menu bar on macOS and native SwiftUI and Material colors on mobile.
- Qt Basic uses `mid` for open fields and menu headings, and `light`/`midlight` for highlighted and pressed rows. Setting only `highlight` and `highlightedText` can leave white on white. Keep a dark selection fill wherever Qt retains light text, including built-in text editing menus.
- Verify rendered labels, shortcuts, arrows, checkmarks and icons with the control closed, open and after changing the choice. Exercise hover, arrow keys and press on Mac and tap on mobile. Run `menu-bar` (including Open Recent, Import, Export and Caption Style), `rhythm-ui` (Layers → Black & white) and `desktop-proof` (timeline menus).

### Existing differences to remove

Convert these deliberately, and keep existing drafts and projects readable.

| Concept | Mac | iOS |
| --- | --- | --- |
| Clip zoom | 25 to 400 (percent) | 0.25 to 8 (factor) |
| Position offset | Percent of the canvas | Fraction of the larger of canvas and picture |
| Clip volume | 0 to 200 | 0 to 100 |
| Linear audio join ID | `dissolve` | `linear` |
| Clip position | Stored start frame, gaps allowed | Derived from clip order, no gaps |

Do not copy the iOS single-sequence model into Android. Start Android with positioned clips on multiple tracks, as in `src/project.h`.

### iOS constraints

- Use AVFoundation, Core Image, Metal, and Accelerate. Do not add Qt, MLT, FFmpeg, or x264 without approval.
- Support iPhone portrait and all iPad orientations.
- Files from the picker need security-scoped access. Copy imported media into the app's storage, as `Movie.swift` does.

### Android constraints

- Use Media3 `Transformer` for export and `CompositionPlayer` for preview. Pin a stable Media3 version. `CompositionPlayer` has been marked experimental, so check its current status and limits before relying on it.
- Encoding uses the device's `MediaCodec`, so limits vary. Query encoder support before offering a resolution or format.
- Use the photo picker and Storage Access Framework. Copy imported media into app storage, and do not request broad storage permissions.
- Run long exports so they survive the app going to the background, with progress and cancel.
- Support phones, tablets, and foldables, including window resizing.
- Before a release, check Google Play's current target API level. Native libraries must support 16 KB memory pages.

### Both mobile platforms

- Link whisper.cpp as a library. Do not launch `whisper-cli`, which is for Mac only.
- Do not rely on hover, right-click, or a keyboard.
- Stream frames and audio during export. Do not load whole videos into memory.
- Save edits before the app is suspended. Assume the system can end it at any time.

## Where to work

- Use the Graft workflow in the parent instructions, starting from `graft/INDEX.md`, to locate code. Verify the source and its callers before editing.
- Mac: `src/project.*` owns the model and file format. `src/engine.*` builds the MLT timeline. `src/effects.*` holds the effect and transition catalogs, `src/visualeffects.cpp` and `src/transitions.cpp` the rendering, and `src/effectservices.cpp` the MLT registration. `src/editor.*` and `src/editor_captions.cpp` handle actions, undo, recovery, and caption generation. `src/captions.*` parses and validates captions. Register new QML files in CMake.
- iOS: `Timeline.swift` owns the model and draft storage. `Movie.swift` builds preview and export. `Soundtrack.swift` mixes audio. `Editor.swift` handles actions and undo. `ProjectFile.swift` handles saved projects. The remaining files are views.
- Android: see [android/README.md](android/README.md). Under `android/app/src/main/java/org/cutkind/editor/`, Timeline owns the model, Editor handles changes and history, ProjectStore handles storage, Movie builds preview and export, ExportService runs background exports, and MainActivity, Workspace and Inspector present the UI.
- `ios/project.yml` is the source of truth for the Xcode project. After changing it or adding files, run `xcodegen generate` in `ios/`. Do not edit `project.pbxproj` by hand.
- [README.md](README.md) and [ios/README.md](ios/README.md) cover setup and workflows. Update them when behavior changes.

## Editing and media

- Follow existing patterns. Keep project mutations in the model and editor layers so every UI action uses the same validation and undo.
- All apps use a 30 fps timebase. Store positions and durations as whole frames.
- Preview and export must match. Apply effects, framing, and captions through `src/engine.*` on Mac, `Movie.swift` on iOS, and one shared Media3 composition on Android.
- Keep source media intact. Preserve atomic saves, recovery, and media relinking.
- Older projects must keep opening. The Mac format is at version 10 and writes the lowest version that supports the features used. Gate each new field by version. The iOS timeline is at version 1 and uses optional fields for additions. If an older app would misread new data, raise the version and keep reading the old one.
- The current Mac and iOS project formats are not interchangeable. Do not claim or imply otherwise in the UI or store text.
- Caption generation transcribes the edited timeline audio. Discard results if the project changed meanwhile. Apply accepted results as one undoable edit.

## Build and verify

### Mac

Follow [README.md](README.md) for dependencies and the MLT `PKG_CONFIG_PATH`. Configure a fresh build directory if the checkout moved.

```sh
cmake --build build --parallel
ctest --test-dir build --output-on-failure
open build/Cutkind.app
```

| Change | Tests |
| --- | --- |
| Model, engine | `engine-proof` |
| Effects, transitions | `effects-proof`, `engine-proof` |
| Captions | `captions-proof`, and `captions-bundled` when whisper.cpp is set up |
| Export | `export-proof` |
| UI, menus, shortcuts | `desktop-proof`, `menu-bar`, `transport-shortcuts`, `edit-shortcuts` |

Run the full suite when a change crosses these areas. For native dialogs, menus, or drag and drop, also exercise the flow in the app.

### iPhone and iPad

List simulators with `xcrun simctl list devices available`, then run this for one iPhone and one iPad:

```sh
cd ios
xcodebuild -project Cutkind.xcodeproj -scheme Cutkind \
  -destination 'platform=iOS Simulator,name=<device name>' \
  -parallel-testing-enabled NO test
```

The simulator uses a substitute preview compositor. Confirm changes to preview, audio, or export on a real device, or report that this is still outstanding.

### Android

Run from `android/`. List devices with `adb devices`.

```sh
./gradlew lint test connectedAndroidTest
```

Test on one phone and one tablet. Emulators do not represent real encoders, so confirm preview, audio, and export on a device, or report that this is still outstanding.

### All platforms

- For export changes, inspect the rendered file and check streams, frame rate, dimensions, and duration with `ffprobe`.
- Use the same source clip and settings on every platform and compare the results.
- Report which checks ran on which platform, and what still needs verification. Never report a check that did not run.

## Workspace

- Keep edits scoped to the request. The working tree often has uncommitted work: do not discard, reset, stash, or overwrite it.
- Reuse `build/` for Mac work. Put temporary build directories under `/tmp`, not in the repository root.
- Keep build outputs, dependencies, generated media, and verification artifacts out of Git.

## Releases

- Upload, submit, or change App Store Connect or Google Play Console only when the user asks for that specific action.
- Build store packages from a recorded commit. Do not maintain a second copy of the source for packaging.
- Test the Mac store build with the App Sandbox on, including reopening a project and its media after relaunch.
- Cutkind's original code and artwork use GPL-3.0-or-later. The Mac build also contains third-party GPL components, including x264. Treat App Store distribution of those components as unresolved until the user confirms a licensing decision. Do not state that a build is cleared.
- Consult [docs/DEPENDENCIES.md](docs/DEPENDENCIES.md) when changing dependencies. Before a release, check the actual bundle against it.
- Do not release a version while a feature listed for it is **Open** on any platform, unless the user approves.
- Store text and screenshots must match what each platform's build does.
