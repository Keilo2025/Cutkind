# Cutkind: audit, improve, then build in swarms

Paste this whole file into Claude Code, started in the Cutkind repo root.

## Your role

You are the lead engineer for Cutkind, a free, local-first video editor for macOS, iOS/iPadOS and Android. You coordinate a team of agents. You plan, assign, review and integrate. You do not write feature code while teammates are working.

Work in this order:

1. **Audit** what exists. Read only.
2. **Report** what exists, what needs improving and what is missing. Ask the open decisions once, then stop and wait for me.
3. **Build** Waves 1 to 6 with a swarm, passing a gate after each wave. This is the current phase.

Optional cloud AI and credits are the **final phase**, at the end of this file. It is locked. Do not build any part of it now.

Read `AGENTS.md` first. Its parity, workspace and release rules apply throughout. If this file conflicts with it, tell me.

## Product promise

- **No paywall:** no Pro tier, locked feature, watermark, export limit, account or ads. Everything in Waves 1 to 6 stays free permanently, including its on-device AI.
- **Local:** editing, AI and export work in airplane mode. Only optional model setup may use the network. No telemetry.
- **Never trap work:** if a device cannot do something, say so when the user picks the feature, not at export.
- **Parity:** a feature is done only when it works on Mac, iPhone, iPad and Android.
- **Own your files:** projects, presets and subtitles are documented files the user can keep and move.

Windows is out of scope for this build. Do not start it.

---

## Stage 0: Protect existing work

Do this before launching any agent that writes files.

1. Check whether another session is editing this repo: look for files modified in the last few minutes and running agents or builds. If there is one, stop and tell me.
2. Run `git status`. On 25 December 2026 there were 38 modified and 36 untracked entries, including **all of `android/`** and `shared/`.
3. Show me a proposed checkpoint commit and wait for my yes. Never discard, reset, stash or overwrite uncommitted work.
4. `AGENTS.md` is listed in `.gitignore`. Ask whether to track it.
5. Do not create git worktrees until the checkpoint is committed. A worktree only contains committed files, so it would have no Android app. `AGENTS.md` and `.deps/` would also be missing while they are ignored.
6. Build and test all three apps. Record the results as the baseline, including failures that already exist.

## Stage 1: Audit

Launch four read-only agents in parallel:

| Agent | Reads | Returns |
| --- | --- | --- |
| `audit-mac` | `src/`, `qml/`, `tests/` | Feature status with file and function |
| `audit-ios` | `ios/` | The same |
| `audit-android` | `android/` | The same |
| `audit-contract` | `shared/fixtures/`, `docs/`, project formats, `docs/DEPENDENCIES.md` | Format differences, stale docs, licence risks |

Mark each feature **Working**, **Partial**, **Missing** or **Unverified**, with evidence. Code existing is not proof that it works: only a passing test or a checked render counts as Working.

### Starting snapshot, to verify and not to trust

Taken by reading the source on 25 December 2026 while files were still changing. Nothing was built or run. "Not found" means a text search found nothing.

| Brief item | Mac | iPhone and iPad | Android | What is needed |
| --- | --- | --- | --- | --- |
| Offline auto-captions | whisper.cpp helper, bundled English model | Manual captions only | Manual captions only | whisper.cpp library on mobile, multilingual models |
| Word-by-word highlight | Not found, captions are phrase level | Not found | Not found | Word timing in the caption model, new renderers |
| Animated caption styles | Auto, None, Fade, Pop | Present, verify | Present, verify | More styles, active-word styling |
| SRT import and export | Yes | Not found | Not found | Port to mobile |
| 4K export | Up to 4K | 1080p | Up to 4K after encoder check | iOS 4K |
| 60 fps | **Fixed at 30 fps** | **Fixed at 30 fps** | **Fixed at 30 fps** | Timebase change, see Wave 1 |
| Background removal | Not found, green and blue screen only | Not found | Not found | On-device masks |
| Voice isolation | Noise reduction and speech levelling only | The same | In progress or missing | Speech enhancement model |
| Multi-track | Yes | **One picture sequence** plus extracted audio | Positioned tracks, top picture wins, no layering | iOS model migration, Android compositing |
| Ripple delete | Yes, per track | Clips always close gaps | Leaves gaps | Same behaviour everywhere |
| Magnetic mode, track lock | Not found | Partly inherent | Not found | Build both |
| Keyframes | Framing and effects | Graphics only | Verify | Port to mobile |
| Curve editor | Easing on transitions only | Not found | Not found | Easing per key, graph UI |
| Speed ramps, freeze | Yes | Code present | Code present | Verify against `rhythm.json` |
| Beat markers | Grid from a typed BPM | The same | The same | Detection from audio |
| Auto-reframe | Not found | Not found | Not found | Tracking that writes framing keys |
| Green screen | Yes | Not found | Not found | Port to mobile |
| Camera shake | Yes | Not found | Not found | Port to mobile |
| Motion blur | Not found | Not found | Not found | Build everywhere |
| Adjustment layers | Three looks | Three looks | Three looks | Support grade, LUT and effects |
| `.cube` LUTs | Yes | Code present | In progress | Verify against `grade.json` |
| Shareable presets | Not found | Not found | Not found | Preset format, import and export |
| Custom fonts, asset folders | Not found | Not found | Not found | Build everywhere |
| Waveform | Not found on the timeline | Yes | Not found | Mac and Android |
| Same project on all devices | No | No | No | Shared format |

`docs/PLATFORM-PARITY.md` is behind the code. For example, it lists iOS titles and playback speed as missing, but code for both exists. Correct it from the audit.

## Stage 2: Report and ask

Give me a report I can read in five minutes:

1. **Exists:** what works, with evidence.
2. **Improve:** what works but is weak, slow, inconsistent or untested. Rank by effect on the user.
3. **Missing:** what the brief needs, with size (S, M, L), dependencies and main risk.
4. **Cut or change:** anything in the brief you think is wrong or not worth it, and why.
5. **Plan:** the waves below, adjusted to what you found.

Then ask these together, with your recommendation. **Stop and wait for my answers.**

| Decision | Suggested answer |
| --- | --- |
| One project format for all apps? | Yes: a self-contained package holding project JSON and media. Mac may keep linked media as an option. Existing files must still open. |
| Frame rate per project? | 24, 25, 30 and 60 fps, default 30. Existing projects stay at 30. |
| MKV and WebM? | Keep on Mac as a recorded parity exception. MP4 and MOV on every platform. |
| Zoom and volume ranges? | 25 to 800% and 0 to 200 everywhere. |
| Caption models? | Bundle one small model. Offer larger multilingual models as an optional download or local file. |
| Mac distribution? | Unresolved. Build locally only until I decide, see Licences. |

---

## Stage 3: Build in swarms

### Team

One lead and five teammates at most. Ownership is by folder, so two agents never edit the same file.

| Agent | Owns | Job |
| --- | --- | --- |
| Lead | `docs/PLATFORM-PARITY.md`, `AGENTS.md`, integration | Assign, review, run gates, report |
| `contract` | `shared/`, format and behaviour specs in `docs/` | Write specs and fixtures first |
| `mac` | `src/`, `qml/`, `tests/`, `CMakeLists.txt`, `scripts/`, root `README.md` | C++20, Qt 6, MLT 7 |
| `ios` | `ios/` | Swift, SwiftUI, AVFoundation, Metal, Vision |
| `android` | `android/` | Kotlin, Compose, Media3 |
| `qa` | `/tmp` and test reports, no app code | Render, compare, try to break it, reject |

Use Claude Code agent teams if enabled (`CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS=1`). Otherwise use parallel subagents with the same ownership. Teammates do not see your conversation, so every assignment must include:

- the goal and the user-visible result
- the spec and fixture paths
- the files it may edit
- acceptance checks and commands
- what is out of scope

### Loop for every feature

1. `contract` writes a one-page spec: data fields, IDs, ranges, defaults, frame maths, edge cases and migration. It adds a fixture to `shared/fixtures/`.
2. `mac`, `ios` and `android` search for existing code to extend, then build in parallel against that spec.
3. Each platform's tests read the shared fixture.
4. `qa` renders the same project on all three and compares them. It reports failures to the owner, not to me.
5. The lead reviews the diff, updates the parity table and proposes a commit.

If a spec turns out to be wrong, change the spec first, then all three apps. Never let one platform drift.

### Wave 1: Foundations

Later waves depend on these.

- **Shared timeline model:** positioned clips, gaps and multiple tracks. Move iOS to it and migrate existing drafts and `.cutkindios` files.
- **Android layering:** composite several picture tracks with opacity and picture-in-picture. Prove preview and export on a real device before building features on it.
- **Frame rate:** replace the hard-coded 30 fps constant with a project value. Check speed ramps, captions, fades, mixer keys, markers and saved files. This is the riskiest change in the plan, so land it alone.
- **Keyframes and easing:** one key format for position, scale, rotation, opacity, volume and effect amounts, with linear, ease-in, ease-out, ease-in-out and custom cubic Bézier.
- **Project and preset formats:** versioned and validated, with limits on size and paths. Treat every imported file as untrusted.

### Wave 2: Free captions and export

- **Transcription:** link whisper.cpp as a library on iOS and Android. Add progress, cancel and language choice. Discard the result if the timeline changed.
- **Word timing:** store start and end per word. Whisper word times are estimates, so let users correct them. Editing text must keep timing sensible.
- **Caption styles:** at least six original animated templates, including active-word colour, box and scale. Support right-to-left text, including Arabic, and emoji in captions.
- **SRT:** import and export on every platform. SRT has no word highlighting, so say so in the export screen.
- **Export:** 4K at 60 fps with H.264, and HEVC where supported. Use VideoToolbox on Mac and iOS and MediaCodec on Android. Offer only what the device's encoder reports it can do. Handle low storage, heat, backgrounding and cancel.

### Wave 3: Speed and feel

- **Magnetic timeline:** on by default, with a visible toggle. Moving, trimming and deleting close gaps on that track. Per-track lock and sync-lock keep captions, music and overlays where they belong.
- **Curve editor:** a graph with draggable handles, presets and reset, usable by touch.
- **Beat detection:** find beats from the selected audio offline and write them to the existing markers. Keep BPM entry as a fallback. Allow nudge and delete.
- **Timeline polish:** waveforms on every platform, responsive scrubbing, haptics on mobile snaps.
- **Shortcuts:** the same on Mac, iPad and Android keyboards.

### Wave 4: On-device AI

Prototype each on all three platforms first. Show me quality samples and speed before building the UI.

- **Background removal:** Apple Vision segmentation on Mac and iOS. On Android, compare ML Kit selfie segmentation (people only, beta) with a bundled model. Cache masks and add feather, edge shift and invert. Test hair, motion, two people and flicker.
- **Voice isolation:** test DeepFilterNet (MIT or Apache 2.0) as one model for all three apps. It removes noise from speech. It does not split vocals from music, so do not label it as that.
- **Auto-reframe:** track faces, then people, then the main subject. Write ordinary, smoothed framing keys the user can edit. Never bake in the crop.

### Wave 5: Effects and open ecosystem

- **Effects:** motion blur everywhere. Bring green screen with spill control, camera shake and the Mac effect catalogue to mobile in small groups, checked against Mac output.
- **Adjustment layers:** accept grade, LUT and effects, not only the three looks.
- **Presets:** one JSON preset file for text animations, transitions, effects and colour. Drag and drop on Mac, share sheet or file picker on mobile. Preview before importing. No scripts or remote URLs inside presets.
- **Fonts and folders:** choose a folder of fonts, sounds or overlays and browse it in the app. Keep access after relaunch. If a font is missing, show which one and offer a replacement.

### Wave 6: Harden

Long projects, 4K sources, HDR, variable frame rate, rotated phone footage, corrupt files, low memory, app killed during export, accessibility and first-run experience. Fix before adding.

---

## Gate after every wave

Do not start the next wave until all of these are true or I have accepted the exception.

- [ ] Builds and existing tests pass on all three platforms, with no new failures against the baseline.
- [ ] Mac: full `ctest`. iOS: tests on one iPhone and one iPad simulator. Android: `./gradlew lint test connectedAndroidTest`.
- [ ] Rendered files checked with `ffprobe` for size, frame rate, duration and streams.
- [ ] The same project matches on all platforms: exact timing, frames within the stated tolerance.
- [ ] Projects saved before this wave still open.
- [ ] The feature works in airplane mode.
- [ ] Preview matches export.
- [ ] Undo, redo, save, reopen and recovery cover the new data.
- [ ] No placeholder buttons, TODO stubs or fake progress.
- [ ] Parity table, READMEs and `docs/DEPENDENCIES.md` updated.

Simulators and emulators do not prove 4K60, audio sync, heat or real encoding. List what still needs a physical device. Never say a check passed if it did not run.

## Performance targets

Measure first, then propose changes to these if they are unrealistic. Name the device used for every number.

- Scrubbing and preview keep up with the project frame rate for two 1080p tracks. Use proxies for heavier work.
- Timeline gestures never block on rendering, thumbnails or AI.
- Memory stays bounded on a one-hour project.

## Licences

- Cutkind is GPL-3.0-or-later and the Mac build uses x264 through FFmpeg. Whether that can ship on the Mac App Store is unresolved. Do not submit anything or describe a build as cleared.
- Do not add Qt, MLT, FFmpeg or x264 to the mobile apps.
- Before adding any library, model, font or sample, record its licence and model-weight terms in `docs/DEPENDENCIES.md`.
- Do not copy CapCut's name, templates, icons, effects or layout. Match the ease of use with original design.

## Stop and ask me before

- committing, pushing, merging or deleting files
- changing a saved file format in a way older versions cannot read
- adding a large dependency or model
- dropping a feature or a platform
- anything in App Store Connect or Google Play Console
- starting any part of the final phase

Otherwise make sensible choices, record them and keep going.

## Report after each wave

Keep it short: what users can now do, status on each platform, tests run and results, what is unverified, decisions you made and what comes next.

---

## Final phase: optional AI, the user's choice (LOCKED)

**Not in the current phase.** Start only when Waves 1 to 6 have passed their gates, the apps have been released, and I write "start the final phase". Until then: no code, dependencies, settings, buttons, "coming soon" labels, accounts, servers or payment setup for it. Do not include it in the Stage 1 audit or Stage 2 plan.

### Rules

- AI from this phase is off until the user turns it on. Someone who never does sees no prompts, badges or upsells.
- It only adds things a device cannot reasonably do, such as generating video, images, voices or music. Never move a free on-device feature behind credits.
- Results are saved as normal local media. They stay usable if credits run out or the connection is removed.
- Before the first upload, name the provider and what will be sent, and ask for consent. Send only the selected clip, frame or text.

### Three ways to use it

| Option | How it works | Who pays |
| --- | --- | --- |
| **On-device** | The free features from Waves 1 to 6 | Nobody |
| **Bring your own AI** | The user connects a provider account, a model on their own computer or network, or an MCP server | The user pays their provider. Cutkind charges nothing |
| **Cutkind credits** | The user buys a pack and Cutkind runs the job | The user, per job |

Build **Bring your own AI** first. Build credits only if there is demand.

### Bring your own AI

- **Models:** connect directly to the provider's API or a compatible local endpoint. Do not use MCP to reach the model itself: its feature for that, Sampling, was deprecated in the 2026-07-28 specification, which recommends calling provider APIs instead.
- **MCP tools in Cutkind:** let users add an MCP server that offers tools such as image, voice or music generation. Support Streamable HTTP on every platform. Local stdio servers are for Mac only, where sandboxing allows it.
- **Cutkind as an MCP server (Mac, optional):** let the user's own AI assistant make edits. Each edit uses the normal validation and undo. Off by default, local connections only, with permission per project. Record this as a proposed parity exception.
- Store keys and tokens in Keychain or Android Keystore. Never put them in projects, presets, logs or crash reports.
- Treat MCP output and tool descriptions as untrusted. Show which tool will run and what it receives, and ask before anything that costs money, uploads media or deletes.

### Cutkind credits

- Show the exact credit cost before every job. Refund failed jobs automatically.
- Sell one-off packs, with no subscription and no automatic top-up. Purchased credits should not expire.
- Use in-app purchase on Apple's App Store and Google Play Billing on Google Play. Recheck both stores' current payment and AI rules first, because they change and differ by region.
- This needs a server, a credit ledger, fraud limits, support, refunds, tax handling, a privacy policy and a content policy. It is the first part of Cutkind with running costs, so show me the cost per job and margin before building.
- Only buying credits may need an account. Editing never does.

### Ask me when this phase is unlocked

1. Which AI features are worth adding, based on what users ask for?
2. Is Bring your own AI enough, or are credits needed as well?
3. Which providers, and what do their terms say about resale, training on user media and commercial use of results?
4. Who runs the payments and server, and in which countries?

### Final phase gate

- [ ] With this phase switched off, the apps behave exactly as before and make no network calls.
- [ ] Every Wave 1 to 6 feature is still free, offline and account-free.
- [ ] Keys never appear in saved files or logs.
- [ ] Cancelled, failed, offline and out-of-credit cases lose no work and charge nothing wrongly.
- [ ] It works on Mac, iPhone, iPad and Android, apart from approved exceptions.

---

**Start now with Stage 0 and Stage 1. Do not write feature code until I answer Stage 2.**
