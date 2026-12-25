# Cutkind for iPhone and iPad

Open [Cutkind.xcodeproj](Cutkind.xcodeproj) in Xcode, choose the **Cutkind** scheme and an iPhone or iPad simulator, then press **Run**. The app targets iOS and iPadOS 18 or later and uses SwiftUI, AVFoundation and PhotosUI. It builds independently of the Mac editor. No Qt, MLT, FFmpeg, account or network connection is needed for local editing.

To run on a connected iPhone or iPad, select your development team under **Cutkind → Signing & Capabilities**, choose the device as the destination and run the app. Use a unique development bundle identifier if the team has already registered the default one elsewhere.

## Cutkind Help

Tap the question mark on the start screen or **Cutkind → Cutkind Help** while editing.
Search the steps, open a topic and tap **Enlarge screenshot**. Pinch to zoom.
The guide works offline on iPhone and iPad. [Updating Help](../docs/HELP.md)

## Timeline clip menu

Drag the line on a clip’s waveform or extracted audio lane up or down to change its volume. Drag sideways to scrub. Release to apply the displayed percentage in one undoable edit. The line and **Audio → Volume** cover 0% (silent) to 400%, with 100% at the original level. Lower the volume if louder passages distort. Settings above 100% use timeline version 4 or later. Levels above 200% require version 11. Existing drafts keep their saved levels.

Press and hold a clip to **Split track here** at your finger. **Extract audio to audio track** moves the sound to A1 or the next free lane. Hold the extracted sound to split, edit or delete it separately. Tap the A1 label to switch lanes when more than one is in use. Remove an existing audio join before extracting its sound.

At a cut, hold the incoming video and choose **Add transition** for **Dip to black** or **Dip to white**. Hold a sound clip for audio transitions. With only a following cut, use **Transition to next clip**. The default overlap is 15 frames or the longest shorter overlap that leaves a free frame on each side. Picture transitions and extracted audio use timeline version 3. Older drafts still open.

## Motion graphics

Open **Graphics** at the playhead to add a title or two-line lower third. Scrub the graphic’s frame control to key position, scale, rotation, opacity and mask size. **Safe margins** shows 5% and 10% guides in the preview only. See [Motion graphics](../docs/MOTION-GRAPHICS.md) for a wipe and fade example.

## Color correction & grading

Select a picture clip and tap **Color**. Drag the **Exposure (EV)** wheel for exposure (−3 to +3 stops) or move **White balance** horizontally for temperature and vertically for tint. Switch between **RGB histogram** and **Luma waveform** to inspect the selected frame. The scopes reflect the clip before transitions and text.

**Import LUT** embeds a standard 3D `.cube` table (2–65 points, 0–1 domain, up to 16 MiB) in the project. **LUT mix** blends the look with the corrected image. Select a tonal range and optionally an ellipse or rectangle. Adjust its center, size and feather in percent or invert it to grade the outside. **Apply** commits one undoable edit to the whole clip. **Reset color** followed by **Apply** clears it. Grading requires timeline version 5 or later. See the [grading controls](../README.md#color-correction--grading).

## Make an edit

1. Choose **Try a sample edit** for a six-second silent movie generated on the device. Alternatively, use **Add from Photos** or **Browse Files**. Download any cloud-only media first. Cutkind copies each selected video into private storage.
2. Tap or drag either **Video** or **Audio** to scrub. The thumbnails and green waveform share a playhead. The waveform shows the edited mix, including fades and transitions. **No audio** means the clip has no audio track. **Muted** means you can restore the sound with **Unmute**. Tap the preview to play or pause. The buttons beside Play step by one frame. Times show minutes, seconds and a frame number from 00 to 29.
3. **Split** cuts at the playhead. **Trim** changes the source range with sliders or one-frame adjustments. The end time is exclusive. The clip arrows jump between cuts. Use the two-way arrow to change the clip order.
4. Choose **9:16** or **16:9**, then **Fill** to crop the selected video or **Fit** to keep its full picture. Drag the preview with one finger to reposition the video. Spread two fingers to zoom in or pinch them together to zoom out (0.25× to 8×). Each gesture pauses playback and changes only the current clip. **Undo** reverses one gesture. Choosing **Fit** or **Fill** again clears the custom framing and centers the picture.
5. For a video with sound, tap **Audio**. Set the volume and fade times in seconds. The stepper moves one frame at a time. Pick **Echo**, **Slapback**, **Room** or **Tremolo** and adjust the amount. **Apply** saves these changes as one undoable edit. **Mute** silences clips that have an audio track and keeps their settings. The silent sample has no audio controls available.
6. To blend two sounds, select the second clip and open **Audio → From previous clip**. Choose **Linear**, **Equal power**, **Smooth** or **Dip to silence**. The picture cuts to the next clip while the previous sound finishes. The sequence shortens by the overlap. Choose **None** to restore the cut. Trims shorten transitions as needed, and moving or deleting a clip clears transitions at the affected cuts.
7. Move the playhead and tap **Captions** to add text or edit the caption at that frame. Set the start and end in frames. The end frame is excluded. Under **Other captions**, tap a text line to correct it without moving the playhead or changing its timing. **Cancel** discards the changes. **All captions** controls the whole project. Pick **Clean** or **Punch**, choose **System**, **Serif** or **Mono**, and adjust size (50% to 200%), text color, background on or off, background color and position. Combine the vertical and horizontal choices for nine placements. **Show on video** controls visibility in preview and export. Tap **Apply** to save one undoable edit.
8. Choose **Export**, then **Save to Photos** or **Share or save to Files**. The share sheet offers the MP4 to installed apps that accept video. Save or share before dismissing the export sheet. Cutkind removes its temporary export when the sheet closes.
9. To share through **TikTok**, **YouTube**, **Instagram**, **Facebook** or **X**, you can also tap its name. Cutkind asks for permission to add the video to Photos if needed, saves it once and opens the app or site. Sign in there if asked, select the video from Photos and confirm your post. If you decline Photos access, you can still use the share sheet.

## Rhythm and templates

Open the metronome menu beside the clip selector. The ruler shows markers in yellow, titles in lilac and adjustment layers in mint. **Apply** saves each change as one undoable edit.

- **Speed & freeze** starts at the playhead. Choose a source frame and speed (25% to 400%), then tap **Set speed key**. One key changes the whole clip. Add keys up to the end boundary for a ramp. Tap a listed key to change it. For a silent hold, choose a frame before the end, set 1 to 300 hold frames and tap **Freeze at frame**. **Reset timing** restores normal speed. Later clips move with the edit. Extracted audio stays independent. Splits and trims use the resulting output time.
- **Add marker** marks the playhead. **Add beats** places markers from there at 30 to 300 BPM. Jump to the nearest marker, split at the nearest valid marker inside the selected clip or clear all markers. Ties use the earlier marker.
- **Title styles** adds a title at the playhead or edits the one already there. Choose **Headline**, **Lower third**, **Editorial** or **Caption format**. Each title keeps its own copy. Use **Existing titles** to edit a different title or reuse its style. Titles are independent of captions.
- **Adjustment layers** applies **Black & white**, **Sepia** or **Negative** at 0 to 100% across cuts. Set the start and exclusive end. Tap a listed layer to edit it or reuse it at the playhead. Each new layer processes the picture after earlier layers and before text.
- Under **Captions → Animation**, choose **Auto** for the original Clean or Punch behavior, **None** for static text, **Fade** for a six-frame entrance and exit or **Pop** for a four-frame entrance. Short captions use shorter fades.

These features use timeline version 8 or later. Existing projects without them keep their original format when possible.

Audio follows the speed curve, including pitch changes. A freeze silences the affected clip. The editor streams its dry sound into a temporary 48 kHz stereo track and reuses that track for preview and export. A minute of retimed audio needs about 11.5 MB of temporary space. The saved project keeps the original source.

## Audio mixer

Open **Cutkind → Audio mixer**. **V1** controls sound on the main video sequence. **A1**, **A2** and subsequent tracks control extracted audio. A draft with mixer settings uses timeline version 10 or later.

Track volume, keyframe volume and bus levels each range from 0% to 100% and multiply the clip level. Set a key at the playhead or choose a frame, adjust **Keyframe volume** and press **Set key**. The level changes linearly between keys and holds the nearest value outside them. Keys stay at their timeline frames when you move, trim or split clips. Track fades span the first and last 0–300 frames of the track, including gaps. Clip fades still work independently.

Tracks start on **Direct**. Route voice tracks to **Dialogue**, background tracks to **Music**, and sound effects to **Effects**. Each bus fader changes all tracks routed to that bus. Set **Duck music by** to 75% to leave music at a quarter of its level while dialogue is active. Ducking starts three frames before activity and releases over nine frames. It responds to signal level, so loud background sounds on Dialogue can also trigger it.

**Noise reduction** uses a soft gate to lower background sound in quiet passages. **Speech cleanup** adds at least 60% gating and compresses loud voice peaks. Both are off by default. Analysis runs locally and can take time on long clips. **Apply** saves the mixer changes as one undoable edit.

## Save and reopen projects

- Tap **Cutkind → Save Project to Files**. Choose a name and folder, then tap **Save**. The editable `.cutkindios` file includes one full copy of every source video used by the timeline, including trimmed-out footage and muted audio. Large projects need space for those videos.
- To switch edits, choose **Cutkind → New edit → Save to Files and start new edit**. Canceling the save keeps the current draft open.
- Choose **Open Project** on the start screen or in the Cutkind menu, or tap the saved project in Files. Cutkind opens a working copy. Save to Files again to keep later changes in a project file.

Cutkind autosaves one local draft after each edit. Undo and redo are available during the session. Unused private copies are removed on the next successful launch. Deleting the app removes the local draft. Files saved separately can be reopened on iPhone and iPad. The Mac editor uses a different `.cutkind` format.

## Development and checks

Xcode generates the iPhone and iPad icons from the same opaque [1024 × 1024 PNG](Cutkind/Assets.xcassets/AppIcon.appiconset/Cutkind-1024.png).

The Xcode project and shared scheme are included. After adding source files or editing project settings, regenerate from `ios/` with `xcodegen generate` (tested with XcodeGen 2.44.1). To run the tests from this directory, use **Product → Test** or the following command with an installed iPhone or iPad simulator name.

```sh
xcodebuild -project Cutkind.xcodeproj -scheme Cutkind \
  -destination 'platform=iOS Simulator,name=Cutkind iPhone' \
  -parallel-testing-enabled NO test
```

The UI tests use a private temporary draft. They check visible video pixels, playback progress, editing, canceling both project save actions, reopening and export. The media test generates and reorders two scenes, trims both, saves a project, removes the private videos, reopens the project and attaches a 135-frame MP4 to the test result. The simulator preview uses Core Image to apply the export instructions because the simulator's default live compositor returned error -19230. Captioned movies use the same Core Image compositor for preview and export on devices and simulators. Drafts with captions require timeline version 2 or later.

The rhythm tests read [the common edit](../shared/fixtures/rhythm.json) and attach a rendered MP4. For the shared color and sound checks, run `bash ../tests/rhythm-source.sh Tests/rhythm-source.mp4` from `ios/`, regenerate with XcodeGen, and run **RhythmTests**. Keep the generated video out of Git and regenerate once more after moving it out of Tests. With no supplied file the suite uses the built-in silent sample.

## Prototype limits

This version has a single video sequence with embedded or extracted audio and two output orientations. The interface stays in portrait on iPhone and supports portrait and landscape on iPad. It omits multiple video layers, separate audio imports, automatic transcription, visual effects and desktop project exchange. Test on actual hardware with camera footage, audible sound, HDR, variable frame rates and longer projects before distribution. The initial iPhone-only prototype (0.1.0, build 1) was development-signed, installed and launch-checked on an iPhone 18 Pro Max. The simulator checks above cover that prototype. Later iPad and audio changes need separate device verification.
