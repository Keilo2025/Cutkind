# Local captions implementation plan

**Goal** Generate, correct, save and export captions for one Cutkind timeline entirely on the Mac.

**Architecture** Store caption cues as frame ranges in the versioned project document. Composite cues over the same MLT graph in preview and MP4 output. Use a local whisper.cpp CLI and a temporary audio mix from that graph. Use SRT for interchange with whisper.cpp and other editors.

1. Verify version 1 loading, caption project round-trip, cue boundaries, SRT import and export, and caption compositing in the engine proof.
2. Add the desktop Captions panel for generation, cancellation, text and timing edits, style, and SRT import and export. Apply generation as one undoable edit and ignore results from a changed project.
3. Run real speech through the Qt Quick workflow. Verify preview at cue boundaries, persisted edits, and burn-in from an exported MP4.
4. Update Milestone 2 verification and dependency notices with the actual speech sample, model, commands and remaining tasks.

Caption timing uses the existing 30 fps timeline. Version 1 projects open with no cues. Version 2 stores cues, style and visibility. Captions are pinned to timeline time and stop rendering at the end of the media timeline. A caption generation run never modifies source audio or uploads it.
