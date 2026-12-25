# Platform parity

Goal: every feature on Mac, iPhone, iPad, and Android. Update this table in the same change as the code. First compiled on 25 December 2026 from the source and READMEs, without running the apps.

`android/` does not exist yet, so **every row is Open for Android**. A row is **Done** only when all platforms match and are tested.

| Feature | Mac | iPhone and iPad | Android | Status |
| --- | --- | --- | --- | --- |
| Split, trim, delete | Yes | Yes | No | Open |
| Undo and redo | Yes | Yes | No | Open |
| Autosaved recovery | Yes | Yes, one draft | No | Open |
| 9:16 and 16:9, Fit and Fill | Yes | Yes | No | Open |
| Zoom and reposition | 25 to 400% | 0.25 to 8x, ranges differ | No | Open |
| Animated framing (keyframes) | Yes | No | No | Open |
| Multiple video and audio tracks | Yes | No, one sequence | No | Open |
| Separate audio files | Yes | No | No | Open |
| Hide and mute tracks | Yes | Mute per clip only | No | Open |
| Clip volume | 0 to 200 | 0 to 100, ranges differ | No | Open |
| Sound fades | Yes | Yes | No | Open |
| Audio joins (linear, equal power, smooth, dip) | Yes | Yes | No | Open |
| Sound effects | 18, stackable | 4, one per clip | No | Open |
| Waveform | No | Yes | No | Open |
| Still images | Yes | No | No | Open |
| Playback speed | 25 to 400% | No | No | Open |
| Image adjustments | Yes | No | No | Open |
| Visual effects with keyframes | 50 | No | No | Open |
| Video transitions | 36 | No | No | Open |
| Blend modes | 13 | No | No | Open |
| Clip picture fades | Yes | No | No | Open |
| Titles | Yes | No | No | Open |
| Captions: edit, style, burn-in | Yes | No | No | Open |
| SRT import and export | Yes | No | No | Open |
| On-device transcription | Yes | No | No | Open |
| MP4 export | Yes | Yes | No | Open |
| MOV export | Yes | No | No | Open |
| MKV and WebM export | Yes | No | No | Open |
| Export resolution | 360p to 4K, custom | 1080p | No | Open |
| Save to photo library | No | Yes | No | Open |
| Open the same project on every platform | No | No | No | Open |
| Self-contained project file | No, references media | Yes | No | Open |

## Exempt

Operating system conventions only: the Mac menu bar, Finder integration, and window controls, and the mobile share sheet.

## Decisions needed

1. **MKV and WebM.** Media3 has a WebM muxer, but it needs custom integration. AVFoundation does not write either format. Parity means adding libraries on mobile or removing these formats from Mac.
2. **Project format.** One shared format needs media carried with the project, or relinking on each device.
3. **Zoom and volume ranges.** Suggested: 25 to 800% and 0 to 200 everywhere, so no existing project loses its settings.

## Build order

1. Agree the shared project model: positioned clips, multiple tracks, frame timing, catalog IDs. Add fixtures.
2. Move iOS to that model with migration for existing drafts and `.cutkindios` files. Start Android on it.
3. Bring Android to the current iOS feature set. Add waveform to Mac.
4. Titles, captions, SRT, and burn-in on iOS and Android.
5. Still images, speed, image adjustments, keyframes, and export resolutions.
6. Visual effects, transitions, blend modes, and the remaining sound effects, in groups checked against Mac output.
7. On-device transcription.
