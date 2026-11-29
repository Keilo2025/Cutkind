# Cutkind

Cutkind is a local-first desktop editor for vertical and landscape video. The
Apple Silicon build opens media directly from disk and exports H.264/AAC MP4
without an account, internet connection or watermark.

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

## Local captions

Set up the local whisper.cpp CLI and English model from the source root,
then launch Cutkind with their locations.

```sh
bash scripts/setup-captions.sh
CUTKIND_WHISPER_CLI="$PWD/.deps/whisper-build/bin/whisper-cli" \
  CUTKIND_WHISPER_MODEL="$PWD/.deps/whisper-models/ggml-base.en-q5_1.bin" \
  ./build/Cutkind.app/Contents/MacOS/Cutkind
```

Open **Captions**, then choose **Generate captions** to transcribe the edited
timeline audio. Select a caption in the list or timeline, edit its text and
start and end frames, and choose **Apply**. **Clean** uses white text on a dark
panel. **Punch** animates in on a rose panel. **Show on video** controls both
preview and MP4 burn-in. SRT import and export are also available.

The setup command downloads a model once. Transcription runs locally and
works offline after setup. For other languages, choose a local multilingual
whisper.cpp GGML `.bin` model using **Model…**. If you already have
`whisper-cli` on your shell's `PATH`, launch Cutkind from that shell and
choose your model in the Captions panel.

## Edit a project

1. Drop video, audio, or image files anywhere in the editor or choose **Import**
   to add them to Media. Drag an asset from Media onto a timeline track to place
   it at a specific time, or click **+** to append it.
2. Drag a clip body to move it. Drag an edge to trim. For exact cuts, set
   timeline start, source in, and duration in the Inspector and choose
   **Apply**. The timeline uses 30 frames per second.
3. Scrub the ruler, select a clip, and choose **Split** to cut at the playhead.
   **Add title** adds a title at the playhead. Edit its text in the Inspector.
4. Open **Edit** in the timeline to duplicate a clip, ripple delete it, or trim
   either edge to the playhead. Duplication, ripple deletion and speed changes
   adjust later clips on that track. Captions and other tracks keep their timing.
5. Select a clip and open **Effects** in the Inspector. Set playback speed from
   25% to 400%, enter fade lengths in frames, or set the canvas to fit or fill.
   To cross-dissolve, overlap clips on V1 and V2 and apply a dissolve to the upper
   clip. Enable **Fade audio too** if the upper clip’s sound should fade with it.
   Set zoom and offsets at two or more playhead positions with **Add key** to
   animate framing. **Set static framing** applies one setting across the clip.
   Use **Image adjustments** to apply brightness, contrast, and saturation to
   a video or still image. **Reset** restores the clip's neutral settings.
6. Choose **File → Save** to save a `.cutkind` project. **Save As…** writes a
   separate copy and makes it the current project. Use **Link** in the media
   bin after moving an imported file.
7. Choose **File → Export → Video (MP4)…** or use **Export MP4** in the toolbar.
   The **Import** and **Export** submenus also support SRT captions.

Use **File → Open Recent** to reopen a project and **Close Project** to return
to an empty editor. Cutkind prompts you to save unsaved edits before switching
or closing projects. On macOS with Qt 6.8 or later, File appears in the system
menu bar. [Qt menu bar documentation](https://doc.qt.io/qt-6/qml-qtquick-controls-menubar.html#native-menu-bars)

Project documents reference absolute local file paths. Keep the media alongside
its project when transferring it and relink paths on the destination. Cutkind
writes an atomic recovery file to its local application data folder after
edits. On restart it offers to recover unsaved changes.

[Milestone 1 verification](docs/milestone-1.md) · [Milestone 2 verification](docs/milestone-2.md)

## License

Cutkind's original source code, build scripts, documentation and artwork are
licensed under the GNU General Public License, version 3 or any later version
(`GPL-3.0-or-later`). [Full license text](LICENSE)

See the [dependency and media notices](docs/DEPENDENCIES.md) for separately
licensed components and instructions for regenerating the app icon.
