// SPDX-License-Identifier: GPL-3.0-or-later
#include "editor.h"
#include <QCoreApplication>
#include <QDir>
#include <QElapsedTimer>
#include <QFile>
#include <QQmlApplicationEngine>
#include <QQuickItem>
#include <QQuickWindow>
#include <QTest>
#include <QTextStream>
#include <stdexcept>

namespace {
void check(bool condition, const char *message)
{
    if (!condition)
        throw std::runtime_error(message);
}

QQuickItem *findItem(QQuickItem *parent, const QString &name)
{
    if (parent->objectName() == name)
        return parent;
    for (auto child : parent->childItems()) {
        if (auto found = findItem(child, name))
            return found;
    }
    return nullptr;
}

QQuickItem *item(QQuickWindow *window, const QString &name)
{
    auto result = findItem(window->contentItem(), name);
    if (!result)
        throw std::runtime_error("Missing UI control: " + name.toStdString());
    return result;
}

void click(QQuickWindow *window, const QString &name)
{
    auto control = item(window, name);
    if (!control->isVisible() || !control->isEnabled())
        throw std::runtime_error("Unavailable UI control: " + name.toStdString());
    const auto point = control->mapToScene({control->width() / 2, control->height() / 2});
    QTest::mouseClick(window, Qt::LeftButton, {}, point.toPoint());
    QTest::qWait(70);
}

bool waitFor(const std::function<bool()> &condition, int timeout)
{
    QElapsedTimer timer;
    timer.start();
    while (!condition() && timer.elapsed() < timeout)
        QTest::qWait(20);
    return condition();
}

QObject *named(QQuickWindow *window, const char *name)
{
    auto control = window->findChild<QObject *>(name);
    if (!control)
        throw std::runtime_error("Missing File menu control: " + std::string(name));
    return control;
}

void trigger(QQuickWindow *window, const char *name)
{
    auto action = named(window, name);
    check(action->property("enabled").toBool(), "File command is disabled.");
    check(QMetaObject::invokeMethod(action, "trigger", Q_ARG(QObject *, nullptr)), "File command could not be triggered.");
    QCoreApplication::processEvents();
}
}

int runUiTest(QQmlApplicationEngine &qml, cutkind::Editor &editor, const QStringList &args)
{
    const QDir dir(args.at(2));
    const auto mode = args.at(3);
    auto window = qobject_cast<QQuickWindow *>(qml.rootObjects().first());
    const auto url = [&](const QString &name) { return QUrl::fromLocalFile(dir.filePath(name)); };
    try {
        check(window && QTest::qWaitForWindowExposed(window), "The editor window did not open.");
        if (mode == "file-menu" || mode == "recent-project") {
            auto fileMenu = named(window, "fileMenu");
            check(fileMenu->property("title").toString() == "&File", "Missing the File menu.");
            if (mode == "recent-project") {
                trigger(window, "recentProject0");
                check(editor.projectUrl() == url("menu-original.cutkind") && editor.duration() > 0,
                      "Open Recent did not reopen the last project after relaunch.");
                return 0;
            }

            QFile srt(dir.filePath("menu-import.srt"));
            check(srt.open(QIODevice::WriteOnly), "Could not create the caption fixture.");
            srt.write("1\n00:00:00,000 --> 00:00:01,000\nFrom the File menu.\n");
            srt.close();
            QVariantMap dialogs{{"importDialog", QVariantList{url("clip-a.mp4")}},
                                {"saveDialog", url("menu-original.cutkind")},
                                {"openDialog", url("menu-original.cutkind")},
                                {"exportDialog", url("menu.mp4")},
                                {"srtOpen", url("menu-import.srt")},
                                {"srtSave", url("menu-export.srt")}};
            window->setProperty("dialogSelections", dialogs);
            check(!named(window, "fileExportVideo")->property("enabled").toBool(), "An empty project can be exported.");
            check(!named(window, "fileExportCaptions")->property("enabled").toBool(), "Empty captions can be exported.");
            QTest::keyClick(window, Qt::Key_I, Qt::ControlModifier);
            check(editor.media().size() == 1, "The Import Media shortcut did not import a clip.");
            click(window, "assetAction0");
            trigger(window, "fileImportCaptions");
            trigger(window, "fileExportCaptions");
            check(QFile::exists(dir.filePath("menu-export.srt")), "Export Captions did not write an SRT file.");

            dialogs.insert("saveDialog", url("missing-folder/project.cutkind"));
            window->setProperty("dialogSelections", dialogs);
            trigger(window, "fileClose");
            click(window, "saveBeforeProjectChange");
            check(editor.dirty() && editor.projectUrl().isEmpty() && editor.duration() > 0
                      && editor.status().startsWith("Save failed"),
                  "A failed save closed the unsaved project.");
            dialogs.insert("saveDialog", url("menu-original.cutkind"));
            window->setProperty("dialogSelections", dialogs);
            trigger(window, "fileSave");
            check(!editor.dirty() && editor.projectUrl() == url("menu-original.cutkind"), "Save did not name the project.");

            click(window, "landscape");
            dialogs.insert("saveDialog", url("menu-copy.cutkind"));
            window->setProperty("dialogSelections", dialogs);
            QTest::keyClick(window, Qt::Key_S, Qt::ControlModifier | Qt::ShiftModifier);
            check(!editor.dirty() && editor.projectUrl() == url("menu-copy.cutkind"), "Save As did not switch to the copy.");
            trigger(window, "fileClose");
            check(editor.projectUrl().isEmpty() && editor.duration() == 0, "Close Project did not reset the workspace.");
            trigger(window, "fileOpen");
            check(editor.vertical() && editor.projectUrl() == url("menu-original.cutkind"), "Save As changed the original project.");

            click(window, "landscape");
            trigger(window, "fileNew");
            click(window, "cancelProjectChange");
            check(editor.dirty() && !editor.vertical() && editor.duration() > 0, "Cancel discarded an unsaved edit.");
            trigger(window, "fileNew");
            QTest::keyClick(window, Qt::Key_Escape);
            check(editor.dirty() && !editor.vertical() && editor.duration() > 0, "Escape discarded an unsaved edit.");
            trigger(window, "fileNew");
            click(window, "saveBeforeProjectChange");
            check(!editor.dirty() && editor.duration() == 0, "Save did not complete the pending New Project command.");
            trigger(window, "recentProject0");
            check(!editor.vertical(), "Open Recent lost the edit saved from the prompt.");
            trigger(window, "fileExportVideo");
            check(waitFor([&] { return !editor.exporting(); }, 30000) && QFile::exists(dir.filePath("menu.mp4")),
                  "File > Export did not render an MP4.");
            QTextStream(stdout) << "File commands, shortcuts, Save As, unsaved edits, and MP4/SRT export passed." << Qt::endl;
            return 0;
        }
        if (mode == "captions") {
            QVariantMap dialogs{
                {"importDialog", QVariantList{url("video.mp4"), url("speech.wav")}},
                {"saveDialog", url("captions.cutkind")}, {"openDialog", url("captions.cutkind")},
                {"exportDialog", url("captions-burned.mp4")}, {"srtSave", url("captions.srt")},
                {"srtOpen", url("captions.srt")}};
            window->setProperty("dialogSelections", dialogs);
            if (editor.recoveryAvailable()) {
                click(window, "recoverButton");
                click(window, "captionsPanel");
            } else {
                click(window, "importMedia");
                check(editor.media().size() == 2, "Speech and the video did not import.");
                click(window, "assetAction0");
                click(window, "assetAction1");
                click(window, "captionsPanel");
                click(window, "generateCaptions");
                check(waitFor([&] { return !editor.captionBusy(); }, 90000), "Local transcription timed out.");
            }
            QString transcript;
            for (const auto &caption : editor.captions())
                transcript += caption.toMap().value("text").toString() + ' ';
            check(editor.captions().size() >= 2 && transcript.contains("your country", Qt::CaseInsensitive),
                  "The generated captions did not contain the expected speech.");
            const auto first = editor.captions().first().toMap();
            const auto start = first.value("start").toInt() + 8;
            const auto corrected = QStringLiteral("Ask what you can do.");
            QTest::qWait(100); // Let the caption list lay out after the transcription progress row closes.
            click(window, "captionCue0");
            check(item(window, "captionPanelContent")->property("selectedId").toString() == first.value("id").toString(),
                  "Clicking a caption did not select it in the editor.");
            auto input = item(window, "captionText");
            input->forceActiveFocus();
            input->setProperty("text", QStringLiteral("Ask what you"));
            input->setProperty("cursorPosition", 12);
            QTest::keyClick(window, Qt::Key_Space);
            check(input->property("text").toString() == "Ask what you " && !editor.playing(),
                  "Typing a space in a caption triggered timeline playback.");
            input->setProperty("text", corrected);
            item(window, "captionStart")->setProperty("text", QString::number(start));
            click(window, "applyCaption");
            check(editor.captions().first().toMap().value("text").toString() == corrected
                      && editor.captions().first().toMap().value("start").toInt() == start,
                  "Caption corrections did not persist in the timeline.");
            click(window, "undo");
            check(editor.captions().first().toMap() == first, "Caption undo failed.");
            click(window, "redo");
            check(editor.captions().first().toMap().value("text").toString() == corrected, "Caption redo failed.");

            auto style = item(window, "captionStyle");
            style->forceActiveFocus();
            QTest::keyClick(window, Qt::Key_Down);
            check(editor.captionStyle() == int(cutkind::CaptionStyle::Punch), "Could not choose Punch captions.");
            click(window, "exportSrt");
            check(QFile::exists(dir.filePath("captions.srt")), "SRT export was missing.");
            click(window, "saveProject");
            click(window, "newProject");
            check(editor.captions().isEmpty(), "New project retained captions from the previous project.");
            click(window, "importSrt");
            check(!editor.captions().isEmpty() && editor.captions().first().toMap().value("text").toString() == corrected,
                  "SRT import failed.");
            dialogs.insert("saveDialog", url("srt-import.cutkind"));
            window->setProperty("dialogSelections", dialogs);
            click(window, "saveProject");
            click(window, "openProject");
            check(editor.captions().first().toMap().value("text").toString() == corrected
                      && editor.captions().first().toMap().value("start").toInt() == start
                      && editor.captionStyle() == int(cutkind::CaptionStyle::Punch),
                  "The reopened project lost caption data or styling.");
            click(window, "captionCue0");
            QTest::qWait(120);
            check(window->grabWindow().save(dir.filePath("captions-editor.png")), "Missing caption UI screenshot.");
            click(window, "exportVideo");
            check(waitFor([&] { return !editor.exporting(); }, 80000)
                      && QFile::exists(dir.filePath("captions-burned.mp4")), "Caption burn-in export failed.");

            click(window, "burnCaptions");
            check(!editor.captionsVisible(), "Could not turn off caption burn-in.");
            dialogs.insert("exportDialog", url("captions-clean.mp4"));
            window->setProperty("dialogSelections", dialogs);
            click(window, "exportVideo");
            check(waitFor([&] { return !editor.exporting(); }, 80000)
                      && QFile::exists(dir.filePath("captions-clean.mp4")), "Clean export failed.");
            QTextStream(stdout) << "Local speech recognition, caption correction, undo/redo, SRT interchange, "
                                   "save/reopen, and burn-in on/off passed." << Qt::endl;
            return 0;
        }
        const bool cancel = mode == "cancel";
        const bool relink = mode == "relink";
        window->setProperty("dialogSelections", QVariantMap{
            {"importDialog", QVariantList{url("clip-a.mp4"), url("clip-b.mp4"), url("bed.wav"), url("still.png")}},
            {"saveDialog", url("studio.cutkind")}, {"openDialog", url("studio.cutkind")},
            {"exportDialog", url(cancel ? "cancel.mp4" : "studio.mp4")},
            {"relinkDialog", url("relocated-b.mp4")}});
        if (mode == "tools") {
            click(window, "importMedia");
            click(window, "assetAction0");
            click(window, "assetAction1");
            const auto second = editor.selection().value("id");
            editor.select(editor.clips().first().toMap().value("id").toString());
            const auto first = editor.selection().value("id");
            const auto originalLength = editor.selection().value("frames").toInt();
            click(window, "timelineEditTools");
            check(window->grabWindow().save(dir.filePath("tools-menu.png")), "Missing timeline tools menu screenshot.");
            click(window, "duplicateClipTool");
            check(editor.clips().size() == 3 && editor.selection().value("id") != first
                      && editor.clips()[1].toMap().value("start").toInt() == 2 * originalLength,
                  "Duplicate did not insert and shift the later clip.");
            click(window, "timelineEditTools");
            click(window, "rippleDeleteTool");
            check(editor.clips().size() == 2 && editor.clips()[1].toMap().value("id") == second
                      && editor.clips()[1].toMap().value("start").toInt() == originalLength,
                  "Ripple delete did not close the gap.");
            editor.select(first.toString());
            editor.seek(12);
            QTest::keyClick(window, Qt::Key_Q);
            check(editor.selection().value("start").toInt() == 12 && editor.selection().value("in").toInt() == 12,
                  "Trim start to playhead did not use the frame boundary.");
            editor.seek(48);
            QTest::keyClick(window, Qt::Key_W);
            check(editor.selection().value("frames").toInt() == 36, "Trim end to playhead did not set the length.");
            click(window, "effectsTab");
            item(window, "clipSpeed")->setProperty("value", 200);
            click(window, "applySpeed");
            check(editor.selection().value("speed").toInt() == 200 && editor.selection().value("frames").toInt() == 18
                      && editor.clips()[1].toMap().value("start").toInt() == originalLength - 18,
                  "Speed control did not retime the selection and move the later clip.");
            item(window, "fadeIn")->setProperty("value", 6);
            click(window, "applyFades");
            check(editor.selection().value("fadeIn").toInt() == 6, "Fade control did not update the clip.");
            const auto adjustmentButton = item(window, "applyImageAdjustments");
            item(window, "imageBrightness")->setProperty("value", 30);
            item(window, "imageContrast")->setProperty("value", 25);
            item(window, "imageSaturation")->setProperty("value", -100);
            const auto viewport = item(window, "effectsScroll")->property("contentItem").value<QQuickItem *>();
            check(viewport, "Effects scroll view is missing its viewport.");
            const auto buttonY = adjustmentButton->mapToItem(viewport, {0, 0}).y();
            viewport->setProperty("contentY", buttonY - 150);
            QTest::qWait(80);
            click(window, "applyImageAdjustments");
            check(editor.selection().value("brightness").toInt() == 30
                      && editor.selection().value("contrast").toInt() == 25
                      && editor.selection().value("saturation").toInt() == -100,
                  "Image adjustment controls did not update the video clip.");
            check(window->grabWindow().save(dir.filePath("image-adjustments.png")), "Missing image adjustments screenshot.");
            click(window, "resetImageAdjustments");
            check(editor.selection().value("brightness").toInt() == 0
                      && editor.selection().value("contrast").toInt() == 0
                      && editor.selection().value("saturation").toInt() == 0,
                  "Reset did not restore neutral image settings.");
            click(window, "undo");
            check(editor.selection().value("brightness").toInt() == 30, "Undo did not restore the adjustments.");
            click(window, "redo");
            check(editor.selection().value("brightness").toInt() == 0, "Redo did not restore the reset.");
            editor.seek(12);
            viewport->setProperty("contentY", viewport->property("contentHeight").toReal()
                                               - viewport->property("height").toReal());
            QTest::qWait(80);
            item(window, "framingZoom")->setProperty("value", 140);
            click(window, "setFramingKey");
            check(editor.framingAtPlayhead().value("zoom").toInt() == 140, "Could not set a framing key.");
            editor.seek(28);
            item(window, "framingZoom")->setProperty("value", 180);
            click(window, "setFramingKey");
            editor.seek(20);
            check(editor.framingAtPlayhead().value("zoom").toInt() == 160, "Framing keyframes did not interpolate.");
            check(window->grabWindow().save(dir.filePath("tools-editor.png")), "Missing editing tools screenshot.");
            editor.discardRecovery();
            QTextStream(stdout) << "Timeline tools and effects controls passed." << Qt::endl;
            return 0;
        }
        if (mode == "recover") {
            check(editor.recoveryAvailable(), "Autosave was missing after the forced quit.");
            click(window, "recoverButton");
            check(editor.dirty() && !editor.vertical() && editor.duration() == 60,
                  "Recovery did not contain the unsaved landscape edit and the timeline.");
            click(window, "saveProject");
            check(!editor.dirty(), "Recovered project could not be saved.");
            QTextStream(stdout) << "Recovered the 60-frame project and its unsaved aspect ratio." << Qt::endl;
            return 0;
        }
        if (cancel || relink) {
            click(window, "openProject");
            check(editor.duration() == 60, "Saved project did not reopen.");
            if (cancel) {
                click(window, "exportVideo");
                check(editor.exporting(), "Export finished before cancellation could be exercised.");
                click(window, "cancelExport");
                check(waitFor([&] { return !editor.exporting(); }, 30000), "Cancel did not finish.");
                check(editor.status().contains("canceled"), "Cancel result missing.");
            } else {
                check(editor.media().at(1).toMap().value("missing").toBool(), "Missing asset was not flagged.");
                click(window, "assetAction1");
                check(!editor.media().at(1).toMap().value("missing").toBool(), "Asset did not relink.");
                click(window, "saveProject");
            }
            return 0;
        }

        click(window, "importMedia");
        check(editor.media().size() == 4, "The import action failed to add four assets.");
        click(window, "assetAction0");
        check(editor.clips().size() == 1, "The first clip was not added.");
        const auto setField = [&](const QString &name, int value) {
            auto spinbox = item(window, name);
            auto input = qvariant_cast<QQuickItem *>(spinbox->property("contentItem"));
            check(input, "Spin box editor was missing.");
            input->forceActiveFocus();
            QTest::keyClick(window, Qt::Key_A, Qt::ControlModifier);
            for (const auto digit : QString::number(value))
                QTest::keyClick(window, Qt::Key(int(Qt::Key_0) + digit.digitValue()));
            QTest::keyClick(window, Qt::Key_Return);
        };
        setField("sourceField", 12);
        setField("lengthField", 30);
        setField("volumeField", 0);
        click(window, "applyClip");
        check(editor.selection().value("in").toInt() == 12 && editor.duration() == 30,
              "The first trim did not take effect.");
        click(window, "assetAction1");
        setField("sourceField", 15);
        setField("lengthField", 30);
        setField("volumeField", 0);
        click(window, "applyClip");
        check(editor.duration() == 60 && editor.selection().value("start").toInt() == 30,
              "The second clip did not join at frame 30.");
        click(window, "assetAction2");
        setField("volumeField", 70);
        click(window, "applyClip");
        check(editor.duration() == 60 && editor.clips().size() == 3, "The audio was not on the timeline.");

        auto scroller = item(window, "timelineScroller");
        const auto at = [&](int frame, int y) { return scroller->mapToScene({frame * 3.4, qreal(y)}).toPoint(); };
        const auto drag = [&](QPoint from, QPoint to) {
            QTest::mousePress(window, Qt::LeftButton, {}, from);
            QTest::mouseMove(window, to, 30);
            QTest::mouseRelease(window, Qt::LeftButton, {}, to);
            QTest::qWait(80);
        };
        drag(at(46, 133), at(57, 133));
        check(editor.selection().value("start").toInt() == 41, "Timeline drag did not move the second clip.");
        drag(at(57, 133), at(47, 133));
        check(editor.selection().value("start").toInt() == 30, "The moved clip did not snap back to the cut.");
        drag(at(46, 133), at(46, 90));
        check(editor.selection().value("track").toInt() == int(cutkind::Track::UpperVideo),
              "A clip could not move to the upper video track.");
        drag(at(46, 90), at(46, 133));
        check(editor.selection().value("track").toInt() == int(cutkind::Track::Video),
              "A clip could not move back to the main video track.");
        drag(at(59, 133), at(55, 133));
        check(editor.selection().value("frames").toInt() == 26, "Dragging the right trim handle failed.");
        drag(at(55, 133), at(59, 133));
        check(editor.selection().value("frames").toInt() == 30, "Extending the right trim handle failed.");
        QTest::mouseClick(window, Qt::LeftButton, {}, at(45, 10));
        check(editor.position() == 45, "Timeline ruler did not scrub.");
        click(window, "splitClip");
        check(editor.clips().size() == 4, "Split did not add the second half.");
        click(window, "undo");
        check(editor.clips().size() == 3, "Undo did not restore the joined edit.");
        click(window, "redo");
        check(editor.clips().size() == 4, "Redo did not restore the split.");
        click(window, "undo");

        QTest::mouseClick(window, Qt::LeftButton, {}, at(5, 10));
        click(window, "addTitle");
        check(editor.selection().value("kind").toString() == "Title", "Title track insertion failed.");
        auto title = item(window, "titleField");
        title->forceActiveFocus();
        QTest::keyClick(window, Qt::Key_A, Qt::ControlModifier);
        for (auto key : {Qt::Key_C, Qt::Key_U, Qt::Key_T})
            QTest::keyClick(window, key);
        click(window, "applyClip");
        check(editor.selection().value("text").toString() == "cut", "Title text did not update.");
        click(window, "deleteClip");
        click(window, "assetAction3");
        check(editor.selection().value("kind").toString() == "Image", "Still image placement failed.");
        click(window, "effectsTab");
        check(item(window, "imageBrightness")->isVisible(), "Image adjustments are missing for the still clip.");
        click(window, "deleteClip");
        check(editor.duration() == 60 && editor.clips().size() == 3, "Extra media was not removed.");

        click(window, "saveProject");
        check(!editor.dirty() && QFile::exists(dir.filePath("studio.cutkind")), "Save did not persist the project.");
        click(window, "newProject");
        check(editor.duration() == 0, "New project did not clear the timeline.");
        click(window, "openProject");
        check(editor.duration() == 60 && editor.vertical() && editor.clips().size() == 3,
              "Reopening did not restore the vertical edit.");
        click(window, "play");
        check(waitFor([&] { return editor.position() >= 7; }, 2500), "Playback did not advance.");
        if (editor.playing())
            click(window, "play");
        QTest::mouseClick(window, Qt::LeftButton, {}, at(28, 10));
        QTest::qWait(180);
        check(window->grabWindow().save(dir.filePath("editor.png")), "Could not capture the editor window.");
        click(window, "exportVideo");
        check(waitFor([&] { return !editor.exporting(); }, 30000), "MP4 export timed out.");
        check(QFile::exists(dir.filePath("studio.mp4")) && editor.progress() == 100
                  && editor.status().startsWith("Exported"),
              "The editor did not finish the MP4.");
        click(window, "landscape");
        check(editor.dirty() && !editor.vertical(), "Unsaved aspect ratio change failed.");
        QTextStream(stdout) << "UI import, two trims, snapping, split, undo/redo, title, still, playback, save/reopen and export passed. Ready for SIGKILL." << Qt::endl;
        if (mode == "edit") {
            QFile ready(dir.filePath("kill-ready"));
            check(ready.open(QIODevice::WriteOnly), "Could not signal readiness for SIGKILL.");
            ready.close();
            return QCoreApplication::exec();
        }
        return 0;
    } catch (const std::exception &exception) {
        QTextStream(stderr) << exception.what() << "  " << editor.status() << Qt::endl;
        if (window)
            window->grabWindow().save(dir.filePath("failure.png"));
        return 1;
    }
}
