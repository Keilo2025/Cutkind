# Cutkind

Cutkind is a local-first editor for vertical and landscape video. The native [Android](android/README.md) and [iPhone and iPad](ios/README.md) apps build independently. Each platform has its own project format. The
Apple Silicon build opens media directly from disk and exports MP4, MOV, MKV and WebM
without an account, internet connection or watermark.

## Cutkind Help

Choose **Help → Cutkind Help** to search the offline guide, follow a walkthrough
or enlarge a screenshot. **Help → Keyboard Shortcuts** still opens the key list.
On mobile, open Help from the start screen or the Cutkind menu in the editor.
Follow the [Help release checklist](docs/HELP.md) when adding a feature.

## Build on Apple Silicon

Run the commands below from the root of your clone or extracted source tree.
Install the Xcode command-line tools, CMake, pkg-config, Qt 6 Quick and FFmpeg.
The Homebrew Qt formulae used for the development build are `qtdeclarative`
and its dependencies. Use MLT 7 with its Qt 6, FFmpeg, Normalize and SDL 2
modules enabled. A development build tested against an existing FFmpeg 8
installation can be created with the helper below.

```sh
brew install cmake pkgconf qtdeclarative ffmpeg@8 sdl2 python
export PATH="$(brew --prefix ffmpeg@8)/bin:$PATH"
bash scripts/build-mlt.sh
export PKG_CONFIG_PATH="$PWD/.deps/mlt/lib/pkgconfig:${PKG_CONFIG_PATH:-}"
cmake -S . -B build -DCMAKE_BUILD_TYPE=Release -DCMAKE_PREFIX_PATH="$(brew --prefix)"
cmake --build build --parallel
ctest --test-dir build --output-on-failure
open build/Cutkind.app
```

For the system MLT build, omit the local MLT helper and use the pkg-config
search path for that installation. The resulting development app depends on the
locally installed libraries. Use `-DBUILD_TESTING=OFF` for a build without
the UI test driver.

To run the Mac editor from Xcode, use the same MLT environment and a separate
build directory. Select the **Cutkind** scheme and **My Mac**, then press **Run**.

```sh
cmake -S . -B build-xcode -G Xcode -DCMAKE_XCODE_GENERATE_SCHEME=ON -DCMAKE_PREFIX_PATH="$(brew --prefix)"
open build-xcode/Cutkind.xcodeproj
```

The Mac Xcode project defaults to the host's major and minor macOS version
when first configured, so a newer SDK does not prevent local launches.
Use `-DCMAKE_OSX_DEPLOYMENT_TARGET=27.2` to set an explicit minimum.

## Motion graphics

Open **Graphics** at the playhead to add a title or two-line lower third. Scrub the graphic’s frame control to key position, scale, rotation, opacity and mask size. **Safe margins** shows 5% and 10% guides in the preview only. See [Motion graphics](docs/MOTION-GRAPHICS.md) for a wipe and fade example.

## Rhythm and templates

- Select a video and choose **Speed ramp & freeze** in the Clip inspector. Set a 100% key at the start and a 200% key at the end for a gradual acceleration. Add intermediate keys to change direction. To hold a picture, select a source frame and choose **Freeze**. The default hold is one second. **Reset timing** removes the keys and hold.
- Timing edits shift later clips in the same lane. On Mac, the matching sound and its lane follow while the picture and sound share the same source, trim, start and duration. Moved or separately trimmed sound stays independent. Other lanes, markers, adjustment layers and captions stay at their project times.
- Click the marker icon at a beat or use **Beats** to place a grid from the playhead. For a track at 120 BPM, align the playhead with the first downbeat, add beats, then split the picture at the nearest marker. Markers also work with timeline snapping. They never appear in the exported movie.
- Use **Add title**, select the title, and choose **Headline**, **Lower third** or **Editorial** in the inspector. **Caption format** takes a copy of your current caption formatting. Subsequent caption edits leave the title alone. **Original** keeps the classic Mac style.
- In **Captions**, choose **Auto**, **None**, **Fade** or **Pop** for the whole caption track. Auto follows the existing Clean or Punch preset.
- Open **Layers** to apply Black & white, Sepia or Negative across cuts. In Mac dropdowns the current choice stays bold as you move the rose highlight with the pointer or arrow keys. Click or press Return to select it. Choose the start, exclusive end and amount, then add the layer. Click its timeline bar to edit or remove it. **Reuse here** copies those settings at the playhead. Layers affect the picture beneath titles and captions.

On iPhone and iPad open the metronome menu. Android has **Speed**, **Markers**, **Titles** and **Layers** in the clip tools. Caption animation lives in **Captions** on all three apps. See [timing and preset details](docs/RHYTHM.md).

## Local captions

If the Captions panel already shows a model, you can generate captions
right away. To include whisper.cpp and the English model in a local Mac
build, run setup from the source root, then reconfigure and rebuild with
the same MLT environment as above.

```sh
bash scripts/setup-captions.sh
cmake -S . -B build
cmake --build build --parallel
open build/Cutkind.app
```

Open **Captions**, then choose **Generate captions** to transcribe the edited
timeline audio. Click a word in the caption list and type the correction.
Press **Return** or click **Apply** to save, **Shift–Return** for a line break,
or **Escape** to discard the correction. Clicking a different line saves the
previous correction. Click the timestamp to select the whole caption. You
can also select a caption on the timeline and edit its text and frame numbers
below the list. **Clean** uses white text on a dark
panel. **Punch** animates in on a rose panel. **Show on video** controls both
preview and caption burn-in for all video formats.

Choose **Captions → Format…** to style every caption in the project. Pick
**System**, **Serif** or **Mono**, set the size from 50% to 200%, and choose
a text color. Switch **Background** off for text alone, or choose its color.
Select **Top**, **Middle** or **Bottom** and **Left**, **Center** or **Right**.
Click a color swatch or enter a hex color such as `#ffdc40`. Clear a color
field to follow the preset. **Apply** saves one undoable change. **Reset
formatting** restores the current preset’s defaults. SRT files carry text
and timing only. The project and rendered videos keep the formatting.

Setup downloads the model once. You can launch the rebuilt app from Finder
and transcribe offline. For other languages, choose a local multilingual
whisper.cpp GGML `.bin` model using **Model…**. Cutkind remembers your choice.
To use external tools, set `CUTKIND_WHISPER_CLI` and `CUTKIND_WHISPER_MODEL`
when launching from a shell. A build without the bundled helper still looks
for `whisper-cli` on `PATH`.

## Edit a project

1. Drag a video from Finder or Media onto a video track. If it has sound,
   Cutkind previews and places separate picture and sound clips at the same
   frame. It uses the first free audio track or creates one if needed. Drag
   the video onto an audio track to use just the sound. The file stays as
   one **Video + Audio** source in Media. A silent video adds only picture.
   Move, trim, or delete either clip independently. Undo removes both clips
   together immediately after placement. The source file stays intact.

   To import without placing clips, drop files into Media or choose **Import**.
   Dropping multiple files at once imports them into Media. Drag any asset
   from Media onto a compatible track, or click **+** to append it to V1
   or A1. Appending a video with sound also separates the clips.

   In the timeline toolbar, choose **Add track → Add video track** to layer
   video or images above V2, or **Add track → Add audio track** to mix another
   audio source below A1. Drag clips onto the new rows and scroll vertically
   to reach more tracks. Undo and redo work for track creation, and empty
   tracks are saved with the project.

   Click the **eye** beside a video, title, or caption track to hide or show
   it in the preview and export. Click the **speaker** to mute or unmute an
   audio track. Muted tracks also stay out of caption generation. The clips
   stay editable, and the project keeps their timing and your settings.
2. Drag a clip body to move it. Drag an edge to trim. For exact cuts, set
   timeline start, source in, and duration in the Inspector and choose
   **Apply**. The timeline uses 30 frames per second.
   With a video or image selected, choose **Fill** above the preview to crop
   the edges and remove black bars, or **Fit** to show the whole picture.
   Both preserve the source proportions and any zoom or position keyframes.
   With the playhead on your selected clip, point at a detail in the preview.
   Spread two fingers on the trackpad to zoom in or pinch them together to
   zoom out. This works in expanded preview too. Lift your fingers to keep
   the framing for export, press **Esc** during the pinch to cancel, or
   use **Undo** to reverse the entire gesture.
   Use **Clip zoom** beside **Fit** to magnify the picture. Click the magnifying
   glasses for 10% steps or release the slider to apply a value from 25% to
   400%. Click the percentage to reset to 100%. The zoom applies to the whole
   clip in preview and export. On clips with multiple framing keys, **Keyframe
   zoom** adds or updates a key at the playhead and preserves the other keys.
   With the playhead on the selected clip, drag the picture in the preview
   to choose which part stays in the frame. This works after zooming in or
   when **Fill** crops the picture. Release to keep the new position for
   export, press **Esc** during a drag to cancel, or use **Undo** to reverse
   it. On animated clips, dragging adds or updates a key at the playhead.
   For exact positioning, use the X and Y offsets in **Effects → Crop & reframe**.
   To fit the preview to the editor window, double-click the picture or click
   the expand icon beside **16:9**. Press **Esc** or click **Back to editor**
   to restore the panels. Expanding the preview leaves the project unchanged.
3. Scrub the ruler, select a clip, and choose **Split** to cut at the playhead.
   Right-click a timeline clip and choose **Split track here** to cut just that
   clip at the pointer. Move the pointer or use the arrow keys to highlight
   a command. The active row shows dark text and an icon on a rose background.
   **Extract audio to audio track** moves embedded sound
   to a free audio track at the same time. When the sound is already there,
   **Show extracted audio** selects it. Choose **Add transition** at a touching
   cut, or **Transition to next clip** when only the following cut is available.
   **Add title** adds a title at the playhead. Edit its text in the Inspector.
4. Open **Edit** in the timeline to duplicate a clip, ripple delete it, or trim
   either edge to the playhead. Duplication, ripple deletion and speed changes
   adjust later clips on that track. Captions and other tracks keep their timing.
5. Select a clip and open **Effects** in the Inspector. Set playback speed from
   25% to 400%, enter fade lengths in frames, or set the canvas to fit or fill.
   Choose **Add effect** to browse effects, or **Transitions** to blend two
   touching clips. See [Effects and transitions](#effects-and-transitions).
   For clips on two video tracks, overlap them and apply a dissolve to the upper
   clip. Apply audio fades to the separate sound clip. For older clips with
   embedded sound, enable **Fade audio too** to fade both together.
   Set zoom and offsets at two or more playhead positions with **Add key** to
   animate framing. **Set static framing** applies one setting across the clip.
   Use **Image adjustments** to apply brightness, contrast, and saturation to
   a video or still image. **Reset** restores the clip's neutral settings.
6. Choose **File → Save** (⌘S) to save a `.cutkind` project. **Save As…** writes
   a separate copy and makes it the current project. After a save or export,
   the status bar shows the file's modification time. Click **Show in Finder**
   on macOS to select that file. Use **Link** in the media bin after moving
   an imported file.
7. Choose **Export video** in the toolbar, **File → Export → Video…** or **⌘E**.
   Set the **File name** and [export settings](#export-video), then click **Choose folder…**.
   Selecting a folder starts the export. The **Import** and **Export** submenus also support SRT captions.

Select a clip, title, caption, or Media item and press **⌘C**, then move the
playhead and press **⌘V**. Paste uses the first gap that fits at or after the
playhead. Copying files in Finder and pressing **⌘V** imports them into Media.
**Delete** or **Backspace** removes the selection without shifting other clips.
Remove clips that use a Media item before deleting it from the bin. The original
files stay on disk. While typing, these keys edit text. Press **?** outside a
text field to see all shortcuts.

Double-click a `.cutkind` file in Finder, drop a single project into the editor,
or choose **File → Open Project…** to open it.
Use **File → Open Recent** to reopen a project and **Close Project** to return
to an empty editor. Cutkind prompts you to save unsaved edits before switching
or closing projects.

### Desktop menus

On macOS with Qt 6.8 or later, Cutkind uses the [system menu bar](https://doc.qt.io/qt-6/qml-qtquick-controls-menubar.html#native-menu-bars).
Choose **Cutkind → About Cutkind** on macOS or **Help → About Cutkind** in the
in-window menu bar to see the version, contact support or explore other Tharatech apps.
Choose **Help → Keyboard Shortcuts** to see shortcuts for your keyboard.
In Cutkind’s in-window menus, moving the pointer or using the arrow keys highlights
the current row in rose. Its label, shortcut, checkmark and submenu arrow turn dark together.

| Menu | Workflow |
| --- | --- |
| Edit | Cut, copy, paste, delete, duplicate and ripple delete. Cut leaves a gap. Undo and redo apply to the active text field while typing. |
| Clip | Append selected media or relink a missing file. Select a timeline clip to split with **⌘B**, trim with **Q** or **W**, fit or fill the canvas, add effects or choose a video transition at a cut. |
| Timeline | Add a title at the playhead with **⌘T**, add video or audio tracks, toggle snapping with **S**, or change the canvas orientation. |
| Playback | Play or pause with **Space**, use **J**, **K** and **L** for reverse, pause and forward, and step one frame with the arrow keys. **⌘←** and **⌘→** jump between clip boundaries across all tracks, including gaps. |
| Captions | Add or generate captions, choose a local model, cancel transcription, change style and control visibility in preview and export. Import and export SRT files from **File**. |
| View | Zoom the timeline with **⌘+** and **⌘−** or fit it with **⌘0**. Expand the preview to hide panels, or switch the entire window to full screen. |
| Window | Minimize or zoom the window and switch between the Clip Inspector, Effects Inspector and Captions panel. |

Project documents reference absolute local file paths. Keep the media alongside
its project when transferring it and relink paths on the destination. Cutkind
writes an atomic recovery file to its local application data folder after
edits. On restart it offers to recover unsaved changes. While **Unsaved project
changes** is visible, the project in Finder still reflects your last explicit
save. Exporting a video or subtitles leaves those edits unsaved.

[Milestone 1 verification](docs/milestone-1.md) · [Milestone 2 verification](docs/milestone-2.md)

## Export video

Cutkind starts with **MP4**, **1080p** and **High quality**. The settings apply
to the exported copy and stay selected until you change them or quit the app.
Your project keeps its original framing, timeline and undo history.

| Format | Video | Audio | FFmpeg encoders required by MLT |
| --- | --- | --- | --- |
| MP4, MOV, MKV | H.264 | AAC | `libx264`, `aac` |
| WebM | VP9 | Opus | `libvpx-vp9`, `libopus` |

Choose 360p, 540p, 720p, 1080p, 1440p or 4K UHD under **Resolution**.
Each preset shows the exact output dimensions for your project. For example,
720p produces 720 × 1280 in portrait and 1280 × 720 in landscape.
All formats use 30 fps and 48 kHz stereo audio.

For a **Custom** export, type the **Width** and **Height** in pixels.
Use even numbers from 16 to 4096 for each dimension. Cutkind uses the
dimensions in the order you enter them, regardless of project orientation.
For example, enter 1080 × 1080 for a square or 1080 × 1350 for a 4:5 post.
Each clip keeps its **Fit** or **Fill** setting in the new frame. Fit may
add black bars and Fill may crop the edges.

**Estimated file size** updates before you choose a destination. It accounts
for duration, frame dimensions, fitted video area, codec, quality and audio.
Actual size varies with motion and detail. Select **Smaller file** to
increase compression while keeping the same resolution.

The file name defaults to the project name. Cutkind adds the selected format's
extension and saves the video inside the folder you choose. If the file exists,
Cutkind asks before replacing it. Use **Cancel export** in the status bar to
stop a render. The existing file stays intact until the export succeeds.

After a successful video export, the sharing bar offers **TikTok**, **YouTube**,
**Instagram**, **Facebook** and **X**. Choose a site and sign in there if asked.
Start a post or upload, then drag the filename from the bar into the browser
or select the saved file. **Show in Finder** reveals it. **Done** dismisses the
bar and leaves the file in place. If a site rejects the format, try MP4.
Opening a site sends no video or local path. You review and publish on the site.

## Effects and transitions

Select a clip and open **Inspector → Effects**. Both libraries support search
and category filters. Hover a visual thumbnail to preview it. When two distinct
clip thumbnails are unavailable, **Transitions** uses two built-in photos so
you can preview styles even with one clip. These photos stay in the browser.
The monitor shows the actual timeline, including trims and other layers.

### Color correction & grading

Select a video or still and open **Inspector → Effects → Color correction & grading**.
The preview isolates the selected clip at the playhead, before captions and transitions.
Turn **Exposure (EV)** to change exposure by up to three stops in either direction.
On **White balance**, move right for warmer whites, left for cooler whites, up for magenta
or down for green. The sliders let you set the same values precisely.

Use the **RGB histogram** to check how much of each channel falls near black
or white. The **Luma waveform** plots brightness by horizontal position, with
black at the bottom. Both scopes update with the sampled frame as you edit.

**Import LUT** accepts standard 3D `.cube` files with 2–65 points per axis,
a 0–1 input domain and a maximum size of 16 MiB. Cutkind stores the table
as 8-bit RGB in the project, clamps values outside SDR and interpolates
between samples. **LUT mix** controls the look after exposure and white balance.

Choose **Shadows**, **Midtones** or **Highlights** to weight the grade by the
original brightness. Choose **Ellipse** or **Rectangle** to restrict it further.
Center and dimensions are percentages of the framed canvas measured from the
top left. **Feather** softens the inside edge. **Invert mask** selects the outside.
One static grade applies throughout a clip. **Apply** saves it as one undoable
edit. **Reset** followed by **Apply** removes it. Graded clips require Mac
project version 12 or later.

### Clip volume, sound fades and effects

Drag the horizontal line under an audio clip’s name up to raise its volume
or down to lower it. The percentage appears as you drag. Release to apply
the change to that clip. **Undo** reverses the whole drag. The range is 0%
(silent) to 400%, with 100% at the original level. For a precise boost,
enter a value such as 250 in **Inspector → Clip → Volume %** and click
**Apply**. Lower it if louder passages distort. Drag the name to move the
clip or its edges to trim it.

Select the sound clip on A1 or another audio track. Under **Inspector → Clip**,
enter **Fade in (s)** or **Fade out (s)** beside Volume and click **Apply**.
For example, enter 1.50 to fade to silence over the last 45 frames. Use zero
to clear a fade. The timeline shows the fade at each edge. For frame-by-frame
adjustments use **Effects → Audio fades**.

For older videos with embedded sound, the seconds fields set sound fades
independently. **Effects → Fade audio too** links them to the picture fades.
Changing a sound fade under **Clip** unlinks it without changing the picture.

Under **Effects → Add sound effect**, try **Slapback** for a single short echo,
**Room** for several early reflections, or **Telephone** to narrow the voice
band. **Flanger**, **Phaser** and **Frequency shift** add modulation or shift the
spectrum. Sound fades run after the effects, so reflections fade out too.

### Audio mixer

Select a clip with sound and open **Audio mixer** in the Clip inspector. Choose the track and submix at the top. Projects with mixer settings use version 13 or later.

Track volume, keyframe volume and bus levels each range from 0% to 100% and multiply the clip level. Set a key at the playhead or choose a frame, adjust **Keyframe volume** and press **Set key**. The level changes linearly between keys and holds the nearest value outside them. Keys stay at their timeline frames when you move, trim or split clips. Track fades span the first and last 0–300 frames of the track, including gaps. Clip fades still work independently.

Tracks start on **Direct**. Route voice tracks to **Dialogue**, background tracks to **Music**, and sound effects to **Effects**. Each bus fader changes all tracks routed to that bus. Set **Duck music by** to 75% to leave music at a quarter of its level while dialogue is active. Ducking starts three frames before activity and releases over nine frames. It responds to signal level, so loud background sounds on Dialogue can also trigger it.

**Noise reduction** uses a soft gate to lower background sound in quiet passages. **Speech cleanup** adds at least 60% gating and compresses loud voice peaks. Both are off by default. Analysis runs locally and can take time on long clips. **Apply** saves the mixer changes as one undoable edit.

### Effects

- Choose **Add effect**, then click an effect to add it to the selected clip.
  Use the slider to adjust the amount. Uncheck an effect to bypass it, use the
  arrows to reorder, or use the trash button to remove it. Effects run from
  top to bottom. Each clip supports up to 32 entries.
- To animate an adjustable visual effect, set its value and click the diamond at
  the playhead. Move to another frame and adjust the value to set the next key.
  Cutkind interpolates between keys. Use the arrows beside the key count to jump
  between keys. Click a selected diamond to remove that key.
- For layered video, use **Layer blend mode** on the upper clip. Try **Screen**
  to combine light areas, or add **Green screen**, **Blue screen**, **Opacity**
  or a mask to reveal the lower track. The masks are centered.
- Audio clips and older video clips with embedded sound support EQ, high-pass
  and low-pass filters, a noise gate, compression, de-essing, echo, tremolo,
  vibrato and bit crushing. Audio effects depend on the corresponding FFmpeg
  filters in your MLT installation.
  They apply to the sound used for playback, export and local transcription.

### Transitions

For a cut between clips, select the second of two touching clips on the same
video track. Choose **Transitions**, adjust the overlap and picture easing, then
click a style. The default overlap is 15 frames (half a second), or less for
short clips. Each clip needs at least three free frames. A video transition
also crossfades sound still embedded in older clips. For separate audio,
select the second audio clip. In **Effects → Audio crossfade**, choose a style
and length, then click **Add**. **Linear** blends at a constant rate. **Equal
power** keeps unrelated sounds fuller around the midpoint. **Smooth** eases
the change at both ends. **Dip to silence** fades the first sound all the way
out before bringing up the next.

An X marks the overlap. The incoming clip and later clips on its track move
earlier by the overlap. Other tracks and captions keep their timing. Use
**Set** to change the length or easing, or the trash button beside the duration
to restore the cut.

For one clip or title, use **Clip fades**. Pick a style, enter the fade-in and
fade-out lengths in frames and choose **Apply fades**. The exit plays the
animation in reverse. Set either length to zero to skip that edge.

The effects library, clip animations and layer blend modes require format
version 6 or later. Separate streams require version 7. Independent embedded
sound fades and non-linear audio transitions require version 9. Projects with
hidden video or title tracks or muted audio tracks require version 10 or later.
Custom caption formatting requires version 11. Speed keys, freezes, markers, styled titles, explicit caption animations and adjustment layers require version 15. Clip volume above 200% requires version 16. Earlier projects still open and keep their original defaults. When opening or recovering an older project, Cutkind
checks available videos for sound so new placements can use separate tracks.
Existing timeline clips keep their original sound.
Use **Save As…** to keep a separate copy for older builds.

## License

Cutkind's original source code, build scripts, documentation and artwork are
licensed under the GNU General Public License, version 3 or any later version
(`GPL-3.0-or-later`). [Full license text](LICENSE)

See the [dependency and media notices](docs/DEPENDENCIES.md) for separately
licensed components and instructions for regenerating the app icon.
