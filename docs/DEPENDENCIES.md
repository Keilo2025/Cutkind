# Dependency and media notices

Cutkind source and the original Cutkind artwork use GPL-3.0-or-later. The
development build uses shared libraries from the local toolchain.

| Component | Verified development configuration |
| --- | --- |
| Qt 6 | Homebrew Qt 6.12.0. The app links Widgets, Quick and Quick Controls 2. MLT’s Qt 6 module also uses Qt SVG. Qt and its third-party code have their own license terms. [Qt licensing](https://doc.qt.io/qt-6/licensing.html) · [Qt SBOM](https://doc.qt.io/qt-6/sbom.html) |
| MLT | Tag `v7.38.0`, commit `d60122384b3498f8f722962d9bec4af88f22a0c1`. Shared MLT and MLT++ libraries. The build enabled the FFmpeg, Qt 6, Normalize, SDL 2, Kdenlive, Plus and XML modules, with MLT’s GPL and GPL3 options enabled. [MLT source and license files](https://github.com/mltframework/mlt/tree/v7.38.0) |
| FFmpeg | Homebrew 8.0.1, revision 1. Build flags include `--enable-shared`, `--enable-gpl`, `--enable-version3`, and `--enable-libx264`. The inspected build flags omit `--enable-nonfree`. MP4 export uses libx264 and FFmpeg’s native AAC encoder. [FFmpeg license](https://ffmpeg.org/legal.html) |
| SDL | Homebrew SDL 2.32.10. MLT uses its audio consumer for preview playback. [SDL license](https://github.com/libsdl-org/SDL/blob/release-2.32.10/LICENSE.txt) |
| whisper.cpp | Optional local transcription. After `scripts/setup-captions.sh`, Mac builds include `whisper-cli` in `Contents/Helpers` and the English `ggml-base.en-q5_1.bin` model and whisper.cpp license in `Contents/Resources/whisper`. Use a clean build directory with `-DCUTKIND_BUNDLE_WHISPER=OFF` for an external-only build. [whisper.cpp source and license](https://github.com/ggml-org/whisper.cpp) |

## Android

The [Android build](../android/app/build.gradle.kts) uses Kotlin, Kotlin serialization, Jetpack Compose, Material icons, AndroidX Activity and Lifecycle, and Media3 1.11.2 (ExoPlayer, Effect and Transformer). It uses Android's platform codecs. The launcher artwork is the original Cutkind icon. Review [AndroidX](https://android.googlesource.com/platform/frameworks/support/), [Media3](https://github.com/androidx/media) and [Kotlin serialization](https://github.com/Kotlin/kotlinx.serialization) notices, resolved transitive artifacts and any native libraries in the final bundle before release.

## Test footage

The demo footage is used for private local verification. It is excluded
from the source tree and app bundle. The two clips come from MDN’s
`flower.mp4` and Chromium’s `bear-1280x720.mp4`. FFmpeg generated the A/V
sync cues. The UI uses fonts already available on macOS, including Avenir
Next, Baskerville and Menlo. [MDN example repository](https://github.com/mdn/interactive-examples/tree/main/live-examples/media/cc0-videos) · [Chromium source media directory](https://chromium.googlesource.com/chromium/src/+/refs/heads/main/media/test/data/)

To regenerate the app icon on macOS, run this command from the source root.

```sh
swift assets/draw-icon.swift assets/Cutkind.icns
```

A public installer still needs a manifest of the exact bundled Qt, MLT,
FFmpeg and transitive binaries, build flags, plugin licenses and
corresponding-source obligations. Verify the distribution terms for each
font, media asset and model weight included in that installer. Check codec
patent obligations for the territories and channels where it will be
distributed. The local development build is linked to the installed
libraries and has no redistribution clearance.
