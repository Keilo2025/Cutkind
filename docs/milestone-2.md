# Milestone 2 · Creator workflows

## First slice · Local captions

The Captions panel takes the edited timeline audio through MLT and FFmpeg
as a temporary 16 kHz mono WAV. The app runs the optional local whisper.cpp
CLI on the Apple Silicon CPU. It reads the resulting SRT, maps the timing
to the project's 30 fps timeline, and applies the result as one undoable
edit. If the project changes while transcription runs, Cutkind drops the
outdated result. The audio and generated SRT live in a temporary directory.

Creators can select cues from the caption lane or list, correct the text,
set exact start and end frames, add or delete cues, and import or export
UTF-8 SRT. **Clean** uses white type on a dark panel. **Punch** fades in a
rose panel over four frames. **Show on video** controls the shared MLT
overlay in preview and MP4 export. Caption settings and cue data persist in
the project. Earlier version 1 projects open with an empty caption lane.

Captions are anchored to their timeline frames. After changing the cut,
review the cue timings or regenerate them. This slice handles one caption
lane and rejects overlapping SRT cues.

## Reproduce

Use the macOS build environment in the README. Set up Whisper before
configuring the app so that CMake includes the local helper and model.

```sh
bash scripts/setup-captions.sh
cmake -S . -B build -DBUILD_TESTING=ON -DCUTKIND_BUNDLE_WHISPER=ON
cmake --build build --parallel
ctest --test-dir build --output-on-failure
```

The `captions-bundled` test runs `tests/captions-ui.sh` with both Whisper
environment overrides cleared. It writes the edited project, SRT, MP4s with and without burn-in,
representative frames, the UI screenshot, and verification logs.

## November 29 verification

- Built whisper.cpp `v1.8.3` at `2eeeba56e9edd762b4b38467bab96c2517163158`
  and ran `ggml-base.en-q5_1.bin` on the Apple Silicon CPU. The UI generated
  three cues from the upstream JFK speech sample over a 12-second clip
  made from MDN's camera footage.
- The complete Qt Quick test ran offscreen. It corrected the first cue,
  moved its start to frame 8, checked undo and redo, round-tripped the
  SRT, and saved and reopened the styled project. Native Cocoa runs
  separately exercised generation, editing and reopening.
- `ffprobe` reported H.264 at 1080 × 1920, 30 fps and 360 frames, with an
  audio stream. The MP4 container duration was 12.010 seconds. I inspected
  frames 7 and 12 for the cue boundary and compared the same frames
  from the exports with burn-in on and off.
- The final serial CTest run passed all three cases: captions, engine and desktop.
- Local evidence is in `artifacts/captions/run.unAtMI/`. The Apple Silicon
  application build is `artifacts/Cutkind-Captions.app`. It uses local
  MLT and Qt libraries and the external whisper.cpp runtime and model.

## Remaining verification

Assess caption quality on longer projects, multiple speakers, noisy audio,
and a multilingual model. Measure performance without concurrent builds.
Finish and verify the creator workflow with a talking-head recording,
reframing, an original transition, an adjustable look and a reusable
template. The speech sample and verification footage stay outside the app bundle.
