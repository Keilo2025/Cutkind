# Motion graphics

Move the playhead to a frame in the movie and open **Graphics**. Choose **Lower third** for a name and role on a dark panel, or **Title** for centered type. Enter the first line and an optional second line. Select System, Serif or Mono and an accent color. The accent colors the bar and second line of a lower third, or the first line of a title.

**Start** is the timeline frame. **Length** counts frames from the start, at 30 frames per second. A new graphic lasts 90 frames or until the next graphic or end of the movie, whichever comes first. Graphics have a separate layer above the picture and ordinary titles, below captions. Two motion graphics cannot overlap. The layer stays at its timeline positions when you rearrange footage and never extends the export.

## Animate a lower third

1. Choose **Rectangle** under **Mask**. Set **Width** to 0 at frame 0.
2. Move **Frame** to 12 and set **Width** to 100. The lower third wipes on from the left in 0.4 seconds.
3. Move to frame 75 and choose **Add key** to keep the graphic still until then. Move to frame 89 and change **Opacity** to 0 for a fade out. A shorter graphic needs earlier keyframes.
4. Scrub the local frame control to check the motion. Choose **Apply** to save one undoable edit and see it over the footage. Open **Graphics** while the playhead is inside the graphic to edit or delete it.

Changing a transform or mask size sets a key at the current local frame. Each key stores all transform and mask values. **Previous** and **Next** jump between keys. **Remove key** removes a key when at least one other key remains. Remove later keys before shortening a graphic past them. Values interpolate linearly and hold outside the keyed range.

| Property | Range | Initial |
| --- | --- | --- |
| X, Y | −100 to 100% of canvas width and height, positive right and down | 0 |
| Scale | 25 to 400% | 100% |
| Rotation | −360° to 360°, positive clockwise | 0° |
| Opacity | 0 to 100% | 100% |
| Mask | None, Rectangle, Ellipse | None |
| Mask width and height | 0 to 100% of the graphic box | 100% |

The rectangle grows from the left edge and the ellipse grows from the center. Both crop the artwork before rotation and scaling. The underlying video stays intact. **Safe margins** draws a white action guide 5% in from each edge and a rose title guide 10% in. Guides are local to the editor session. You can toggle them and close the panel without adding a graphic. Neither guide is part of the saved project or export.

## Verification

The three test suites read [graphics.json](../shared/fixtures/graphics.json). Compare frame numbers and interpolated values exactly. The fixture starts at frame 5 and ends before frame 25. Compare the position of the green bar at 360 × 640 within two pixels, with a tolerance of 30 per RGB channel away from edges. Native fonts, antialiasing and encoders can differ. For a common source, run the following from the repository root in a temporary test workspace.

```sh
ffmpeg -v error -f lavfi -i color=c=0x39405e:s=360x640:r=30:d=1 -c:v libx264 -pix_fmt yuv420p /tmp/graphics-source.mp4
```

The Mac graphics proof accepts source and output paths. For mobile integration tests, optionally supply the same file as a test resource in ios/Tests and android/app/src/androidTest/assets, then regenerate the Xcode project. Otherwise the tests use the local sample scenes. Keep generated media out of Git.
