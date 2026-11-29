# Milestone 1 · Editing and export

Cutkind is a local-first editor for Apple Silicon. Projects are JSON documents
with an explicit schema version and a 30 fps integer timeline. Preview and
export build the same MLT graph from those documents. FFmpeg handles media
decoding and MP4 output through MLT. Imported files stay in place.

1. Build the engine and verify seeking, trim boundaries, audio and 1080p export.
2. Wire the Qt Quick media bin, monitor, timeline, inspector and project files.
3. Exercise save, reopen, relinking, export cancellation and forced-quit recovery.
4. Record the host, commands, media provenance and gaps in this document.

The first editable timeline has two video tracks, one audio track and one title
track. Clips use half-open source ranges. Overlap on an individual track is
rejected and layers compose across tracks. Stills and titles start at three
seconds. The default canvas is vertical, with a landscape option.

## Verified on November 28, 2026

Apple Silicon `arm64`, macOS 27.2.1, Xcode 27.2, CMake 4.3.4. See
[Dependency and media notices](DEPENDENCIES.md) for library versions
and build options.

### Engine proof

Ran the engine proof before building the interface. It saved and reopened
a two-second version 1 project, sought to frames 29 and 30 on either
side of the cut, and exported 1080 × 1920 H.264 with 48 kHz AAC. The first
run used deterministic colors. A second used the MDN and Chromium camera
clips. The final suite also rendered a 1920 × 1080 project with a title
over overlapping video layers. The frame checks verified when the title
appeared and that it preserved the picture underneath.

### Desktop workflow

The Cocoa run used Qt Test to click controls, type frame-accurate trims,
drag clips between the video tracks, and drag a trim handle. It checked
snapping, split, undo and redo, an edited title, a still image, playback,
and save followed by reopen. The export was started from the app’s
**Export MP4** button. The test supplied paths at file-dialog acceptance.

### Export, frames and sync

| Check | Result |
| --- | --- |
| `ffprobe` video | 1080 × 1920, H.264, 30 fps, 60 frames |
| `ffprobe` audio | AAC, stereo, 48,000 Hz |
| Duration | 2.000 s of video, 2.005 s for the MP4 container |
| Full decode | FFmpeg decoded the video and audio without errors |
| Cut at 1.00 s | Frames 29 and 30 were visually checked for the flower and bear shots, respectively |
| A/V sync | Flashes and audio pulses aligned at frames 15 and 45 to the measurement’s 1 ms resolution |
| Volume | A 0.55-amplitude source at 70% volume decoded to a 0.386 peak after AAC and mono downmix |
| Cancel | The existing destination contents were preserved |

Cutkind fits landscape media inside a portrait canvas. Creator-controlled
crop and reframing belong to Milestone 2.

### Forced-quit recovery and media relink

After saving, reopening and exporting, the test switched the canvas to
16:9 without saving. It sent `SIGKILL`, relaunched the Cocoa app, and
clicked **Recover**. The recovered editor held the unsaved aspect ratio
and the 60-frame timeline. Saving cleared the recovery file. The relink
test moved the second clip on disk, saw it flagged as missing, and restored
it using the media bin’s **Link** button.

### Reproduce

```sh
cmake --build build --parallel
ctest --test-dir build --output-on-failure
bash tests/ui-proof.sh "$PWD/build/Cutkind.app/Contents/MacOS/Cutkind" "$PWD/artifacts/cocoa"
```

The engine and desktop CTest cases use generated clips. Pass two additional
local video paths of at least 2.3 seconds to the native runner to exercise real
media.
The runner creates per-run evidence including the project, exported MP4,
`ffprobe` JSON, UI screenshot, cut frames and recovery logs in the output
directory. It prints the run folder at startup.

### Local Mac build

Built `build-release/Cutkind.app` with `-DBUILD_TESTING=OFF`, checked the
`arm64` Mach-O executable and bundle metadata, and launched it with the
verified portrait project. The engine and desktop CTest cases both passed
again after running the contributor MLT build helper.

### Outstanding verification

- Exercise the native file picker manually, and repeat testing with longer
  timelines, iPhone variable-frame-rate media and other Apple Silicon Macs.
- Test a self-contained, signed and notarized installer on a clean Mac
  after completing the redistribution review. This build uses local
  Qt, MLT, FFmpeg and SDL libraries.
- Captions, whisper.cpp, reusable templates, creator effects and cross-platform
  packaging belong to later milestones.
