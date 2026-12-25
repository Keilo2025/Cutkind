# Platform parity

Goal: every feature on Mac, iPhone, iPad, and Android. Update this table in the same change as the code. First compiled on 25 December 2026 from the source and READMEs, without running the apps.

The [Android editor](../android/README.md) is a development build. A row is **Done** only when all platforms match and are tested, including real devices.

| Feature | Mac | iPhone and iPad | Android | Status |
| --- | --- | --- | --- | --- |
| Local launch | Xcode defaults to the build Mac's major and minor OS version | iOS and iPadOS 18+ | Android 10+ | Open — physical device checks pending |
| Offline user guide | Help → Cutkind Help | Welcome question mark or Cutkind → Cutkind Help | Welcome or Cutkind → Cutkind Help | Open — search and enlarged screenshots verified in Qt, on iPhone and iPad simulators and in Android phone and tablet emulator layouts. Physical mobile checks pending. |
| Clip menu | Right-click to split, extract or show audio, and add transitions. Hover, arrow keys and press show dark text and icons on rose. | Long-press the filmstrip or an extracted clip to open the system menu | Long-press a clip to open the Material menu | Open — mobile transition choices and hardware checks |
| Dropdown and submenu contrast | Dark labels, arrows, shortcuts, icons and checkmarks on rose in app menus. Dropdowns keep the current choice bold. Built-in text editing menus keep light text on dark. | Native dark picker and menu selection | Material menus and selected chips | Open — Mac menu, submenu and picker checks passed. Verified clip and transition menus on iPhone and iPad simulators and Android phone and tablet emulators. Physical mobile devices still need verification. |
| Extract audio | Automatic on placement, manual for combined clips and missing sound | Independent audio lanes from video | Independent audio tracks from video | Open — automatic placement differs and device checks pending |
| Split, trim, delete | Yes | Yes | Yes, positioned edits | Open |
| Undo and redo | Yes | Yes | Yes, 50 edits | Open |
| Autosaved recovery | Yes | Yes, one draft | Yes, one atomic draft | Open |
| 9:16 and 16:9, Fit and Fill | Yes | Yes | Yes | Open |
| Zoom and reposition | 25 to 400% | 0.25 to 8x, ranges differ | 25 to 400%, sliders | Open |
| Animated framing (keyframes) | Yes | No | No | Open |
| Multiple video and audio tracks | Yes | One picture sequence, positioned extracted audio | Positioned tracks, top visible picture and mixed audio | Open |
| Separate audio files | Yes | No | Yes | Open |
| Hide and mute tracks | Yes | Mute per clip only | Yes | Open |
| Clip volume | Drag the audio clip line or use Inspector, 0–400% | Drag the waveform or extracted clip line or use Audio, 0–400% | Drag the audio clip line or use Audio, 0–400% | Open — 100% default, shared volume-line fixture, physical device checks pending |
| Sound fades | Yes | Yes | Yes | Open |
| Track volume, timeline keyframes and track fades | Clip inspector → Audio mixer | Cutkind → Audio mixer, V1 and extracted lanes | Mixer in editing toolbar | Open — shared mixer fixture, physical device checks pending |
| Dialogue, Music and Effects submix buses, automatic music ducking | Signal-driven, 3-frame attack and 9-frame release | Same | Same gain curve, see Android export timing below | Open — Android timing and physical device checks pending |
| Noise reduction and speech cleanup | Soft gate and speech compressor | Same | Same | Open — physical device checks pending |
| Audio joins (linear, equal power, smooth, dip) | Yes | Yes | Yes | Open |
| Sound effects | 18, stackable | 4, one per clip | Echo, Slapback, Room, Tremolo, one per clip | Open |
| Waveform | No | Yes | No | Open |
| Still images | Yes | No | JPEG, PNG, WebP | Open |
| Playback speed | 25 to 400% | 25 to 400% | 25 to 400% | Open — hardware checks pending |
| Speed ramps and freeze frames | Source keys, held picture and matching sound | Source keys, held picture and embedded sound | Source keys, held picture and embedded sound | Open — compare playback, freeze and audio on physical devices |
| Beat and marker alignment | Manual markers, BPM grid, jump, split and pointer snapping | Manual markers, BPM grid, jump and split | Manual markers, BPM grid, jump and split | Open — device checks pending |
| Color correction & grading | Inspector → Effects, version 12 | Color, version 5 | Color, version 3 | Open — Mac, iPhone and iPad simulator grading checks passed. Android phone and tablet playback and export, and physical iPhone and iPad checks remain. |
| Image adjustments | Yes | No | No | Open |
| Visual effects with keyframes | 50 | No | No | Open |
| Video transitions | 36 | Dip to black and Dip to white | Dip to black and Dip to white | Open — 34 more styles on Mac |
| Blend modes | 13 | No | No | Open |
| Clip picture fades | Yes | No | No | Open |
| [Motion graphics and typography](MOTION-GRAPHICS.md) | Graphics, project v14+ | Graphics, timeline v9+ | Graphics, timeline v9+ | Open — title and lower-third transform and mask keyframes. Mac and both Apple simulators match the shared export fixture within two pixels. Android startup timed out. Mobile hardware checks pending. |
| Safe-margin guides | 5% action, 10% title | Same | Same | Open — preview only. Mac and both Apple simulator exports omit the guides. Mobile display checks pending. |
| Titles and reusable styles | Headline, Lower third, Editorial, Caption format, legacy Original | Same four new styles | Same four new styles | Open — verify text metrics and placement on devices |
| Caption animation | Auto, None, Fade, Pop | Same | Same | Open — hardware checks pending |
| Adjustment layers | Timed Black & white, Sepia, Negative | Same | Same | Open — compare rendered colors on devices |
| Captions: edit, style, burn-in | Yes | Manual cues, preview and MP4 | Manual cues, preview and MP4 | Open — physical device checks pending |
| Correct a caption in the list | Click the text to edit in place. Return or Apply saves, Escape cancels. Click the timestamp to select the whole cue. | Tap a line under Other captions and choose Apply | Same | Open — correction passed on Mac, iPhone and iPad simulators, and Android phone and tablet emulators. Verify the keyboard and scrolling on physical devices. |
| SRT import and export | Yes | No | No | Open |
| On-device transcription | Yes | No | No | Open |
| MP4 export | Yes | Yes | Media3, H.264 and AAC | Open |
| Share a finished video | Open the site and drag the saved file or use its file picker | Share the MP4 or save to Photos and open the app or site | Send the saved MP4 to an app, use the system chooser or open the site | Open — verify installed social apps, sign-in and attachment on physical devices |
| MOV export | Yes | No | No | Open |
| MKV and WebM export | Yes | No | No | Open |
| Export resolution | 360p to 4K, custom | 1080p | 360p, 720p, 1080p or 4K after encoder check | Open |
| Save to photo library | No | Yes | MediaStore or Files | Open |
| Open the same project on every platform | No | No | No | Open |
| Self-contained project file | No, references media | Yes | Yes, `.cutkindandroid` | Open |

## Help coverage

For each new feature or changed platform behavior, update its [Help instructions](HELP.md)
and recapture affected screens in the same change. Run `python3 scripts/check-help.py`
before release. The shared [Help fixture](../shared/fixtures/help.json) checks the entry
topic, searching inside steps and the final export topic. Check that Help works offline,
that screenshots enlarge and that returning to the editor preserves the current cut.

## Export sharing checks

[Export destinations](../shared/fixtures/export-sharing.json) lists TikTok, YouTube,
Instagram, Facebook and X in display order. Run `export-proof` on Mac,
`ExportSharingTests` and `EditorTests.testShareExport` on iPhone and iPad,
and `ExportSharingTest` on Android. Test destinations without posting. Opening a
site must never include a local path. The system share sheet should offer the
finished MP4, with read access on Android. Keep the choice available when the
user returns. Check cancellation and failed saves, including a previous success.
Sharing does not re-encode the file or grant Cutkind access to a social account.

Mac, iPhone and iPad simulator checks verified the five choices after export.
Android tests used phone and tablet layouts on one emulator, checked both save
locations and intercepted the outgoing intents. No accounts were used. On all
five configurations the same clip produced 60 H.264 frames at 30 fps, displayed
at 1080 × 1920, with AAC audio. At 1 second, a 16 × 16 red patch starting at
(82, 376) decoded to RGB (250, 0, 0) on Mac and Android and (255, 23, 0) on
the Apple simulators. The 23-level green difference exceeds the 20-level
tolerance and is consistent with the existing clip volume comparison below.

## Clip volume checks

[volume-line.json](../shared/fixtures/volume-line.json) starts at 100%. Drag up
past 200%, clamp at 400%, then return through 100% to silence. Keep the cut,
fades and playhead unchanged. Only levels above 200% require Mac project
version 16 or mobile timeline version 11. Track and bus levels are independent.

Run `desktop-proof`, `AudioTests.testVolumeLine`, `VolumeLineTest`,
`WorkspaceTest.dragVolumeWithoutScrubbing` and `MovieTest.renderBoostedVolume`.
For identical input, copy the desktop proof's `volume-source.mp4` to the iOS
test bundle and Android test assets. The mobile tests can also generate their
own signals. Check for exactly 60 frames at 30 fps and an exported RMS level
of 4.00 times the source (±0.12 for AAC), using the same channel mix for both.

The shared stereo clip measured 3.999× on Mac, 4.000× on iPhone and iPad
simulators, and 3.997× on Android phone and tablet emulators. Each H.264
picture stream lasted exactly 2 seconds at 1080 × 1920 displayed. The AAC
durations were 2.005, 1.998 and 2.031 seconds respectively. The red patch
still differs across platforms by up to 30 levels per channel, above the
20-level tolerance. The Mac patch matched its unboosted render exactly.
Physical device checks remain open.

## Audio mixer checks

[mixer.json](../shared/fixtures/mixer.json) defines the mix and expected music gain at each sampled frame.
Run `mixer-proof` on Mac, `AudioTests.testMixer` on iPhone and iPad, and `MixerTest` and
`MovieTest.mixerRender` on Android. To compare identical input, include the Mac proof's
`signal.mp4` as `mixer-source.mp4` in the iOS test bundle and Android test assets for that run.
Otherwise the mobile tests generate the calibration signal locally. Keep generated media out of Git.

The bed and dialogue use consecutive two-second cuts played together. The dialogue is active
from frame 20 through 34. Check 60 output frames at 30 fps and two seconds of video.
Compare decoded mono RMS in 1,600-sample windows at 48 kHz, relative to frame 10.
Frames 0 and 59 should be below 0.18. Expect 1.86 ± 0.22 at frame 30 and 0.48 ± 0.08 at
frame 50. Allow up to 0.25 and 0.10 respectively on Android for encoder variation.
On real devices, compare playback and the saved file and confirm that muting Dialogue
restores Music without changing its automation.

With the same source MP4, the Mac and both Apple simulators rendered the dialogue
from 667 to 1,167 ms. The Android emulator at phone and tablet sizes rendered it from
697 to 1,197 ms. All videos were exactly 60 frames. The AAC stream lasted 2.005 s on
Mac, 1.998 s on iOS and 2.041 s on Android. The Android difference still needs
verification on hardware before changing codec timing.

## Grading checks

Each picture clip has one static grade with exposure and white balance wheels,
an RGB histogram and luma waveform, an embedded 3D LUT, a tonal range and
an optional feathered ellipse or rectangle. Inspect the clip before overlays
and transitions. Check Apply, undo, redo and reopening with the LUT file offline.

[grade.json](../shared/fixtures/grade.json) defines a 30-frame swatch at 30 fps.
Compare the off-center ellipse at 50% across, 30% down with the untouched
picture at 50% across, 70% down. The MP4 tolerance is 12 levels per 8-bit
channel for conversion and encoder differences. Compare duration exactly.
Mac uses `grade-proof`, Apple mobile uses `GradeTests`, and Android uses
`GradeTest` and `MovieTest.gradedMovie`.

## Rhythm and template checks

[Timing and styles](RHYTHM.md) use the [same 57-frame project](../shared/fixtures/rhythm.json). Generate its 60-frame input with `bash tests/rhythm-source.sh /tmp/cutkind-rhythm-source.mp4`. Check the frame boundaries exactly, including a silent hold on source frame 30 over output frames 24–38. For the flat patch at 89% width and 10% height, compare each RGB channel with the unadjusted render at the same size, within 20 of 255 levels. During frames 12–44, check gray against 54 with the same tolerance. Check motion and text separately from the swatch.

| Platform | Verified | Still open |
| --- | --- | --- |
| Mac | All 15 checks passed across runs, including `rhythm-ui` and `rhythm-proof`. Retries used longer test waits. | Red measured 253 in the SD preview and 228 in the MP4. The unadjusted HD render also showed the shift. |
| iPhone | All 32 checks passed across runs on the 17e simulator, including four rhythm tests and the UI flow. A separate Swift check preserved all 56 split points. | Physical playback, sound and export |
| iPad | All 32 checks passed across runs on the A16 simulator, including preview, export, long-press split and the rhythm UI flow. | Physical playback, sound and export |
| Android | Lint finished with 19 warnings and no errors. All 21 unit tests and 14 connected tests per emulator passed across runs. Phone and tablet checks included playback through the final frame, caption editing and both render checks, including 36 frames from nine at 25% speed. | Physical playback, sound and export. Check player release delays seen during rapid edits under load. |

All five outputs displayed 1080 × 1920 H.264 at 30 fps for exactly 57 frames (1.900 s). Android encoded landscape with a rotation tag. At 48 kHz, every 1,600-sample window during the hold measured below 0.001 RMS on a 0–1 scale. All moving frames exceeded 0.06 RMS. AAC track metadata measured 1.920 s on Mac, 1.898345 s on both Apple simulators and 1.9325 s on both Android emulators. The Apple test allows one 600 Hz tick for AAC metadata and checks video and movie duration exactly.

The gray patch measured 47 on Mac, 61 on iOS and 52 on Android. Outside the layer, the red patch measured (228, 0, 1), (252, 22, 0) and (250, 0, 0) respectively. The red differences exceed the 20-level tolerance across platforms. Keep the comparison open for hardware verification.

## Exempt

Operating system conventions only: the Mac menu bar, Finder integration, and window controls, and the mobile share sheet.

## Decisions needed

1. **MKV and WebM.** Media3 has a WebM muxer, but it needs custom integration. AVFoundation does not write either format. Parity means adding libraries on mobile or removing these formats from Mac.
2. **Project format.** One shared format needs media carried with the project, or relinking on each device.
3. **Zoom range.** Consider 25 to 800% everywhere so existing projects retain their settings.

## Build order

1. Agree the shared project model: positioned clips, multiple tracks, frame timing, catalog IDs. Add fixtures.
2. Move iOS to that model with migration for existing drafts and `.cutkindios` files. Android already uses positioned clips.
3. Bring Android to the current iOS feature set. Add waveform to Mac.
4. SRT interchange on iOS and Android. Check title and caption rendering on physical phones and tablets.
5. Still images, image adjustments, framing keyframes, and export resolutions.
6. Visual effects, transitions, blend modes, and the remaining sound effects, in groups checked against Mac output.
7. On-device transcription.
