# Maintaining Cutkind Help

Open **Help → Cutkind Help** on Mac. On iPhone and iPad tap the question mark on the start screen, or choose **Cutkind → Cutkind Help** during an edit. Android shows **Cutkind Help** on the start screen and in the Cutkind menu.

## Before releasing a feature

1. Record the new or changed behavior in [Platform parity](PLATFORM-PARITY.md). Give each feature a distinct first-column name. Keep test results and verification dates in the Status column.
2. Update the corresponding steps in [guide.json](../shared/help/content/guide.json) in the same change. Each feature name belongs in one topic’s `covers` list. Use exact control labels, state the starting selection and explain how to check the result. Give a new workflow its own topic with a stable ID.
3. Capture the actual affected screens using the built-in sample or test artwork. Replace the corresponding PNGs in [shared/help](../shared/help/) and check their captions. Exclude personal media, account names, alerts and loading screens. Open the full-size image and check every label.
4. Run `python3 scripts/check-help.py --base <previous-release-commit>`. For a standalone source tree run `python3 scripts/check-help.py`. Run the native tests below with network access off for the app.
5. Treat a failed check or outdated screenshot as a release blocker. Read through each changed workflow on Mac, iPhone, iPad and Android. Verify the guide ships inside the build and closes without changing the timeline. Repeat on physical devices before marking the parity row Done.

## Required GitHub checks

Open a pull request against `main`. The **Cutkind Help** check must pass against the current base before merging. It also runs in the merge queue. After merging, wait for **Cutkind Help release** on the exact commit on `main` before creating a tag. GitHub requires that check for every tag, including tags created from the Releases page. Both rules accept only GitHub Actions results and have no configured bypass actors.

For every new or changed platform description in the feature table, update the visible instructions and recapture the screenshot linked by the **same topic** on that platform. A new row marked `No` for a platform needs no new screenshot there. Editing the Status column alone does not trigger a refresh. Changing a topic ID, renaming an old PNG, adding an unused PNG or editing only the caption does not qualify.

Git cannot identify new features by intent. As a safeguard, any change under `src/`, `qml/` or `assets/` (Mac), `ios/Cutkind/` (iPhone and iPad), or `android/app/src/main/` (Android) requires at least one updated walkthrough and its new screenshot for the affected platform. This includes fixes and refactors in those directories. Register the feature in the table even if the source check already catches it. Review the screenshots for visual accuracy before merging.

Run `python3 scripts/check-help.py --base origin/main` from an up-to-date branch and `python3 -I tests/test_help_check.py -v` to reproduce the checks. GitHub also runs the validator from the base revision so that edits to the check must satisfy the existing policy. A GitHub rule cannot control a manual upload made directly to a store.

## Content format

Each topic has a title, an ordered list of steps, a screenshot name without its extension and a caption. Use `all` for shared content, `mobile` for both mobile apps and `mac`, `ios` or `android` for a specific app. Specific entries take precedence. A step without applicable text is omitted. Each app displays only its own instructions and bundles only its own screenshots. Rebuild the apps after changing content.

## Capture and verify

- **Mac** — With the usual [build environment](../README.md#build-on-apple-silicon) and tests enabled, run `bash tests/help-screens.sh build/Cutkind.app/Contents/MacOS/Cutkind /tmp/cutkind-help`. Review the PNGs in the printed directory. Run `ctest --test-dir build -R 'help-coverage|menu-bar' --output-on-failure` to test coverage, navigation, step search and enlargement.
- **iPhone and iPad** — Run `CutkindTests/HelpGuideTests` and `CutkindUITests/HelpTests` in the Cutkind scheme. The capture test uses the isolated sample draft. Use the last screenshot from `EditorTests.testShareExport` for `export.png`. Export attachments with `xcrun xcresulttool export attachments --path <result.xcresult> --output-path <folder>`. Match the `guide-` names in the manifest to the PNG files. Use phone screenshots for the shared Apple mobile guide and verify the sheet on iPad too. Regenerate with XcodeGen if project membership changes.
- **Android** — Run `HelpTest.offlineGuide` on a phone and a tablet. For new captures install the debug and test APKs on an isolated emulator. Run `adb shell am instrument -w --no-window-animation -e guideShots true -e class org.cutkind.editor.HelpTest#guideScreenshots org.cutkind.editor.test/androidx.test.runner.AndroidJUnitRunner`. Copy each approved capture with `adb exec-out run-as org.cutkind.editor cat cache/guide-editor.png > shared/help/android/editor.png`, substituting the screen name. Check the emulator is unlocked and free of notifications before capture.

All three native tests use [help.json](../shared/fixtures/help.json). If you deliberately change the first or last topic or the search example, update the fixture with it.
