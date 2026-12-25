# Rhythm and templates

All three editors use the same 30 fps timing. An end frame is exclusive.

## Speed and freeze frames

Set speed keys at source offsets within the original trimmed video. The first boundary is 0, and the last is the trim length. Speeds range from 25 to 400 percent, initially 100. A single speed key sets a constant speed. Speed stays constant outside the keys. A freeze inserts a silent hold on one source frame before motion resumes. Set the hold length from 1 to 300 frames (default 30), or 0 to remove it. Keep one hold per clip and up to 64 distinct keys. Reset restores normal timing. Ripple later clips in the same lane. Extracted sound is independent on mobile. Mac automatically separates audio on import, so an exactly aligned companion with the same source and trim follows the video.

Convert to spans as follows, keeping source trims intact and using output offsets for subsequent splits and trims.

1. Split the source at keys and at the hold offset. Insert the hold before its source frame.
2. For a changing speed over N source frames, divide into clamp(floor(N/6), 1, 60) parts. Boundaries are floor(i*N/parts). Use one part for a constant speed.
3. Interpolate the speed linearly at each part's midpoint. Add 100 times the part length divided by that speed to a running output length, including any holds. End each part at the nearest whole frame (half up), at least one past the preceding end. Use the resulting start and end for both preview and export.

## Markers

Toggle a marker at the playhead, clear markers or add beats from the playhead to the end of the edit at 30 to 300 BPM (default 120). Beat i is at origin + round(i*1800/BPM), starting at i = 0. Merge duplicates. Store at most 10,000 sorted unique frames. Jump to the nearest marker or split at the nearest valid marker inside the selected picture clip. Ties go to the earlier marker.

## Templates

- Titles use the Clean caption renderer, independently of captions. The default length is 90 frames, limited to available space on mobile. **Headline** uses System 160%, white, no panel, Middle Center. **Lower third** uses System 110%, white, default dark panel, Bottom Left. **Editorial** uses Serif 140%, #ffe59a, no panel, Top Center. Allow users to reuse custom styling from their caption format as well. Store a copy on each title.
- Caption animation applies to all cues. **Auto** keeps the original Clean and Punch behavior. **None** is static. **Fade** ramps alpha from 0 to 1 over six frames and back to 0 at the last frame. Limit each ramp to floor((length-1)/2) frames. **Pop** uses the existing Punch entrance (0.3 to 1 over four frames for cues at least six frames long) with either style. Leave cues static when the ramp length is zero.
- Adjustment layers span arbitrary time ranges across cuts. Apply to the composited picture before titles and captions, in creation order. Use **Black & white** (mono, default 100), **Sepia** (sepia, default 85) and **Negative** (invert, default 100). Mix 0 to 100% with original RGB. Luma Y = .2126R + .7152G + .0722B. Sepia RGB = (1.15Y + 18, Y + 6, .78Y) on a 0 to 255 scale. Default interval is 90 frames from the playhead or until the end. Allow editing, reusing and removing layers. Limit to 64.

## Verifying the same edit

The [shared fixture](../shared/fixtures/rhythm.json) specifies the timing, title, caption and layer. Run `bash tests/rhythm-source.sh /tmp/cutkind-rhythm-source.mp4` from the repository root to make the matching two-second input. Keep generated media out of Git.

- Mac runs `rhythm-proof` and `rhythm-ui` with CTest. Both generate the input automatically.
- For iPhone and iPad, include the input as `ios/Tests/rhythm-source.mp4` and regenerate the Xcode project as described in the [iOS test guide](../ios/README.md). Run `RhythmTests` and `RhythmUITests`. The export is an XCTest attachment.
- For Android, include the input as `cutkind-rhythm-source.mp4` at the root of the instrumentation test assets. Run `RhythmTest`, `RhythmPanelTest` and `MovieTest.renderRhythm`. The render test writes `rhythm.mp4` and a separate 25% speed check to the instrumentation output directory, falling back to the debug app's cache.

The mobile tests can generate their own sample if the input is absent. Only use the shared input for the [color and audio comparison](PLATFORM-PARITY.md#rhythm-and-template-checks).
