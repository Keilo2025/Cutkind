# Cutkind for Android

Open this folder in Android Studio or set `ANDROID_HOME` to an Android SDK with platform 36 and Build Tools 36.0.0. Use JDK 21. The Gradle wrapper fetches build dependencies on first use. The installed editor runs offline on Android 10 (API 29) and newer.

```sh
./gradlew assembleDebug
./gradlew installDebug
./gradlew lint test
adb devices
./gradlew connectedAndroidTest
```

The debug APK is in `app/build/outputs/apk/debug/`. Debug builds are for development. No release signing key is included.

## Cutkind Help

Tap **Cutkind Help** on the start screen or **Cutkind → Cutkind Help** in the editor.
Search for a tool or action. Open a topic, tap **Enlarge screenshot** and drag to
inspect the controls. Back returns to the steps. The guide works offline.
[Updating Help](../docs/HELP.md)

## Color correction & grading

Select a picture clip and tap **Color**. Drag the **Exposure (EV)** wheel for exposure (−3 to +3 stops) or move **White balance** horizontally for temperature and vertically for tint. Switch between **RGB histogram** and **Luma waveform** to inspect the selected frame. The scopes reflect the clip before transitions and text.

**Import LUT** embeds a standard 3D `.cube` table (2–65 points, 0–1 domain, up to 16 MiB) in the project. **LUT mix** blends the look with the corrected image. Select a tonal range and optionally an ellipse or rectangle. Adjust its center, size and feather in percent or invert it to grade the outside. **Apply** commits one undoable edit to the whole clip. **Reset color** followed by **Apply** clears it. Grading requires timeline version 3 or later. See the [grading controls](../README.md#color-correction--grading).

## Motion graphics

Open **Graphics** at the playhead to add a title or two-line lower third. Scrub the graphic’s frame control to key position, scale, rotation, opacity and mask size. **Safe margins** shows 5% and 10% guides in the preview only. See [Motion graphics](../docs/MOTION-GRAPHICS.md) for a wipe and fade example.

## Make a movie

1. Use **Add from Photos** for videos and pictures or **Browse Files** for video, audio and images. **Try a sample edit** makes two three-second illustrations locally. Download cloud-only files first. The app copies sources into private storage and needs no library-wide permission.
2. Tap a clip to select it and move the playhead. Drag over a row or use the seek bar to scrub. The controls beside Play step by one frame. Times are minutes, seconds and frames at 30 fps. A 30 fps editing grid does not resample a lower-frame-rate camera source.
3. **Split** cuts inside a selected clip. **Trim** adjusts the inclusive in point and exclusive out point. Trimming and deleting leave gaps. **Move** changes track and start frame, places a clip at the playhead or swaps adjacent clips. Use a transition to overlap adjacent clips on a track. Undo and redo are available during the current session.
4. Use the track menu to import into a lane, select narrow clips, hide picture or mute sound. Add lanes with the track button. The highest visible video track wins at each frame. Its picture replaces the entire canvas until its end. Gaps show black. Audio mixes independently, including audio underneath a cutaway. Hide and mute are separate.
5. Switch between **9:16** and **16:9**. **Frame** sets Fit or Fill, zoom and canvas offsets. **Audio** sets volume, mute, fades and one of four effects. **Apply** saves the change.
6. Move the playhead and tap **Captions** to add text or edit the caption at that frame. Set the start and end in frames. The end frame is excluded. Under **Other captions**, tap a text line to correct it without moving the playhead or changing its timing. **Cancel** discards the changes. **All captions** controls the whole project. Pick **Clean** or **Punch**, choose **System**, **Serif** or **Mono**, and adjust size (50% to 200%), text color, background on or off, background color and position. Combine the vertical and horizontal choices for nine placements. **Show on video** controls visibility in preview and export. Tap **Apply** to save one undoable edit.
7. **Export** offers device-supported H.264 resolutions, with AAC when the edit has sound. Save to **Movies/Cutkind** in the media library or choose a file. A foreground service continues when switching apps. Cancel in the app or from the notification when available. Keep space free for the temporary render and the final copy. If the system ends the process, restart the export from the saved draft.
8. Once the movie is saved, choose **TikTok**, **YouTube**, **Instagram**, **Facebook** or **X** to send the MP4 to that app. Sign in if asked and review the post there. If the app cannot receive video directly, open the site and select the saved file, or choose **Share with another app**. **Done** keeps the saved file. Cutkind never publishes automatically.

## Rhythm and templates

Swipe the tool row under the timeline for more actions. Changes are saved with the draft, undo history and project archive. The [shared timing rules](../docs/RHYTHM.md) use a 30 fps grid with exclusive end frames.

- Select a video and tap **Speed**. Pick a source frame in the original trim, adjust the speed from 25% to 400%, then tap **Add key**. One key sets a constant speed. Add another to make a ramp. Tap an existing key to update or remove it. Select a source frame and **Add freeze** to insert a silent hold of 1 to 300 frames, initially 30. **Apply** saves the whole edit and shifts later clips on that track. **Reset timing** restores normal speed. Splits and trims use the resulting output time. Extracted audio retains its own timing.
- **Markers** adds or removes a playhead marker, or adds beats from the playhead at 30 to 300 BPM. Choose the nearest marker to jump, or split the selected picture at the nearest valid marker. Ties use the earlier frame. Beat markers come from the entered tempo.
- **Titles** adds text independently of captions. Choose **Headline**, **Lower third**, **Editorial** or **Caption format**. A title stores a copy of its formatting. Titles may overlap captions and cannot overlap each other. To reuse a style, move to a gap, select the earlier title, and tap **Reuse style at playhead**.
- In **Captions**, **Animation** sets **Auto**, **None**, **Fade** or **Pop** for all cues. Auto preserves the existing Clean and Punch behavior.
- **Layers** applies **Black & white**, **Sepia** or **Negative** to the picture across cuts. Set the start, end and amount. Layers apply in creation order before titles and captions. Select a layer to edit, reuse or delete it. The limit is 64 layers.

These features use Android project version 7 or a higher version required by other edits. Older projects keep their original timing and caption appearance. Freeze frames are derived locally from the source video and regenerated when needed.

## Timeline clip menu

Drag the line under an audio clip’s name up or down to adjust its volume. The line and **Audio → Volume** cover 0% (silent) to 400%, with 100% at the original level. Lower the volume if louder passages distort. Release to apply the displayed percentage in one undoable edit. Drag sideways to scrub. Levels above 200% require timeline version 11.

Press and hold a clip to **Split track here** at your finger or **Extract audio to audio track**. Extraction keeps the same timing, trims and sound settings. It uses an available audio track or creates one. The video no longer plays the sound. Use Undo to reverse the whole edit.

Hold an incoming clip at a touching cut to **Add transition**, or use **Transition to next clip** for the first clip. Video supports **Dip to black** and **Dip to white**. Audio supports **Linear**, **Equal power**, **Smooth** and **Dip to silence**. The default overlap is 15 frames, shortened for short clips. The incoming clip and the rest of that track move earlier by the overlap. Use **Change transition** to switch styles or remove it. Timelines with transitions or separated streams use version 2.

## Audio mixer

Choose **Mixer** in the scrollable editing toolbar and select the track. A project with mixer settings uses timeline version 10 or later.

Track volume, keyframe volume and bus levels each range from 0% to 100% and multiply the clip level. Set a key at the playhead or choose a frame, adjust **Keyframe volume** and press **Set key**. The level changes linearly between keys and holds the nearest value outside them. Keys stay at their timeline frames when you move, trim or split clips. Track fades span the first and last 0–300 frames of the track, including gaps. Clip fades still work independently.

Tracks start on **Direct**. Route voice tracks to **Dialogue**, background tracks to **Music**, and sound effects to **Effects**. Each bus fader changes all tracks routed to that bus. Set **Duck music by** to 75% to leave music at a quarter of its level while dialogue is active. Ducking starts three frames before activity and releases over nine frames. It responds to signal level, so loud background sounds on Dialogue can also trigger it.

**Noise reduction** uses a soft gate to lower background sound in quiet passages. **Speech cleanup** adds at least 60% gating and compresses loud voice peaks. Both are off by default. Analysis runs locally and can take time on long clips. **Apply** saves the mixer changes as one undoable edit.

## Projects and recovery

Cutkind keeps one private autosaved draft. The Cutkind menu saves a self-contained `.cutkindandroid` working project through the system file picker. Full source files, including muted or trimmed-out material, travel with it. Opening a project copies its media under new local names. Save again to keep further changes. Back up the draft before starting a new edit or uninstalling.

The Android archive is versioned independently of Mac `.cutkind` and Apple mobile `.cutkindios` projects. Cross-platform project exchange remains open. The binary container starts with DataOutputStream.writeUTF("CutkindAndroid1"), a big-endian 32-bit UTF-8 JSON byte count and the timeline JSON. Each distinct source in first-use order follows as a big-endian 64-bit byte count and its original bytes.

## Implementation and checks

The Kotlin files live under `app/src/main/java/org/cutkind/editor/`. Timeline owns frame arithmetic, track placement, validation and visible cuts. Editor serializes edits, history and draft commits. ProjectStore handles private copies and streaming archives. Movie creates the same composition for preview and export. Workspace owns the player lifecycle. ExportService handles progress, cancellation and publishing to the chosen destination.

[Media3 1.11.2](https://developer.android.com/jetpack/androidx/releases/media3) is pinned. [CompositionPlayer](https://developer.android.com/media/media3/transformer/compositionplayer) is experimental. Resolving visible cuts before playback avoids depending on multiple simultaneous video sequences. Layer blending and picture-in-picture remain open. Multiple audio decoders and H.264 encoding depend on the device. Check long movies, seeking, variable frame rates, HDR, audio sync and background export on real hardware before distribution.

Local tests cover timeline edits, gaps, overlap rejection, source limits, fades and serialization. Android instrumentation tests exercise draft and project round trips, truncated archives and MP4 rendering with a video cutaway, audio and a black tail. See the [platform table](../docs/PLATFORM-PARITY.md) for outstanding work.
