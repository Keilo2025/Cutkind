# Cutkind for iPhone and iPad

Open [Cutkind.xcodeproj](Cutkind.xcodeproj) in Xcode, choose the **Cutkind** scheme and an iPhone or iPad simulator, then press **Run**. The app targets iOS and iPadOS 18 or later and uses SwiftUI, AVFoundation and PhotosUI. It builds independently of the Mac editor. No Qt, MLT, FFmpeg, account or network connection is needed for local editing.

To run on a connected iPhone or iPad, select your development team under **Cutkind → Signing & Capabilities**, choose the device as the destination and run the app. Use a unique development bundle identifier if the team has already registered the default one elsewhere.

## Make an edit

1. Choose **Try a sample edit** for a six-second silent movie generated on the device. Alternatively, use **Add from Photos** or **Browse Files**. Download any cloud-only media first. Cutkind copies each selected video into private storage.
2. Tap or drag either **Video** or **Audio** to scrub. The thumbnails and green waveform share a playhead. The waveform shows the edited mix, including fades and transitions. **No audio** means the clip has no audio track. **Muted** means you can restore the sound with **Unmute**. Tap the preview to play or pause. The buttons beside Play step by one frame. Times show minutes, seconds and a frame number from 00 to 29.
3. **Split** cuts at the playhead. **Trim** changes the source range with sliders or one-frame adjustments. The end time is exclusive. The clip arrows jump between cuts. Use the two-way arrow to change the clip order.
4. Choose **9:16** or **16:9**, then **Fill** to crop the selected video or **Fit** to keep its full picture. Drag the preview with one finger to reposition the video. Spread two fingers to zoom in or pinch them together to zoom out (0.25× to 8×). Each gesture pauses playback and changes only the current clip. **Undo** reverses one gesture. Choosing **Fit** or **Fill** again clears the custom framing and centers the picture.
5. For a video with sound, tap **Audio**. Set the volume and fade times in seconds. The stepper moves one frame at a time. Pick **Echo**, **Slapback**, **Room** or **Tremolo** and adjust the amount. **Apply** saves these changes as one undoable edit. **Mute** silences clips that have an audio track and keeps their settings. The silent sample has no audio controls available.
6. To blend two sounds, select the second clip and open **Audio → From previous clip**. Choose **Linear**, **Equal power**, **Smooth** or **Dip to silence**. The picture cuts to the next clip while the previous sound finishes. The sequence shortens by the overlap. Choose **None** to restore the cut. Trims shorten transitions as needed, and moving or deleting a clip clears transitions at the affected cuts.
7. Choose **Export**, then **Save to Photos** or **Share or save to Files**. Save or share before dismissing the sheet. Cutkind removes its temporary export when the sheet closes.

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

The UI tests use a private temporary draft. They check visible video pixels, playback progress, editing, canceling both project save actions, reopening and export. The media test generates and reorders two scenes, trims both, saves a project, removes the private videos, reopens the project and attaches a 135-frame MP4 to the test result. The simulator preview uses Core Image to apply the export instructions because the simulator's default live compositor returned error -19230. Physical devices use the standard AVFoundation compositor.

## Prototype limits

This version has a single video sequence with embedded audio and two output orientations. The interface stays in portrait on iPhone and supports portrait and landscape on iPad. It omits multitrack editing, separate audio imports, captions, visual effects and desktop project exchange. Test on actual hardware with camera footage, audible sound, HDR, variable frame rates and longer projects before distribution. The initial iPhone-only prototype (0.1.0, build 1) was development-signed, installed and launch-checked on an iPhone 18 Pro Max. The simulator checks above cover that prototype. Later iPad and audio changes need separate device verification.
