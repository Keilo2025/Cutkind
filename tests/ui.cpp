// SPDX-License-Identifier: GPL-3.0-or-later
#include "editor.h"
#include <QClipboard>
#include <QColor>
#include <QCoreApplication>
#include <QDateTime>
#include <QDesktopServices>
#include <QDir>
#include <QDragEnterEvent>
#include <QElapsedTimer>
#include <QFile>
#include <QFileInfo>
#include <QFileOpenEvent>
#include <QGuiApplication>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QKeySequence>
#include <QLocale>
#include <QMimeData>
#include <QNativeGestureEvent>
#include <QPointingDevice>
#include <QQmlApplicationEngine>
#include <QQmlExpression>
#include <QQmlContext>
#include <QQuickItem>
#include <QQuickWindow>
#include <QTest>
#include <QTextStream>
#include <stdexcept>
#ifdef Q_OS_MACOS
#include <sys/xattr.h>
#endif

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

void checkAdjustmentPicker(QQuickWindow *window, const QDir &dir)
{
    auto *box = item(window, "adjustmentEffect");
    // Sample the rendered glyphs, excluding the border and separating the arrow from the label.
    const auto checkInk = [&](QQuickItem *control, bool activeRow) {
        const auto shot = window->grabWindow();
        const auto scale = shot.devicePixelRatio();
        const auto rect = control->mapRectToScene(control->boundingRect().adjusted(4, 4, -4, -4));
        const auto pixels = QRectF(rect.topLeft() * scale, rect.size() * scale).toRect();
        const auto bg = shot.pixelColor(pixels.left(), pixels.center().y());
        check(activeRow ? bg.red() > 190 && bg.green() < bg.red() - 30 : qGray(bg.rgb()) < 100,
              "Expected a rose highlight and a dark dropdown field.");
        int label = 0, arrow = 0;
        for (int y = pixels.top(); y <= pixels.bottom(); ++y) {
            for (int x = pixels.left(); x <= pixels.right(); ++x) {
                int &contrast = x < pixels.right() - 24 * scale ? label : arrow;
                contrast = qMax(contrast, qAbs(qGray(shot.pixel(x, y)) - qGray(bg.rgb())));
            }
        }
        check(label > 100 && (activeRow || arrow > 100), "Dropdown label or arrow blends into its background.");
    };
    checkInk(box, false);
    click(window, "adjustmentEffect");
    auto *popup = box->property("popup").value<QObject *>();
    auto *list = popup ? popup->property("contentItem").value<QQuickItem *>() : nullptr;
    check(list && list->isVisible(), "Adjustment effect list did not open.");
    window->grabWindow().save(dir.filePath("adjustment-picker.png"));
    checkInk(box, false);
    const auto highlighted = [&](int index) {
        check(waitFor([&] { return box->property("highlightedIndex").toInt() == index; }, 1000),
              "Wrong highlighted adjustment effect.");
        auto *row = list->property("currentItem").value<QQuickItem *>();
        check(row, "Missing adjustment row.");
        checkInk(row, true);
        return row;
    };
    highlighted(0);
    QTest::keyClick(window, Qt::Key_Down);
    auto *sepia = highlighted(1);
    QTest::keyClick(window, Qt::Key_Up);
    highlighted(0);
    const auto point = sepia->mapToScene(sepia->boundingRect().center()).toPoint();
    QTest::mouseMove(window, point);
    highlighted(1);
    QTest::mousePress(window, Qt::LeftButton, {}, point);
    highlighted(1);
    QTest::mouseRelease(window, Qt::LeftButton, {}, point);
    check(waitFor([&] { return !popup->property("visible").toBool(); }, 1000)
              && box->property("currentText") == "Sepia" && item(window, "adjustmentAmount")->property("value") == 85,
          "Clicking Sepia did not apply its default amount.");
    click(window, "adjustmentEffect");
    highlighted(1);
    QTest::keyClick(window, Qt::Key_Up);
    QTest::keyClick(window, Qt::Key_Return);
    check(box->property("currentText") == "Black & white" && item(window, "adjustmentAmount")->property("value") == 100,
          "Keyboard selection did not restore Black & white.");
}

QObject *named(QQuickWindow *window, const char *name)
{
    auto control = window->findChild<QObject *>(name);
    if (!control)
        throw std::runtime_error("Missing menu control: " + std::string(name));
    return control;
}

void trigger(QQuickWindow *window, const char *name)
{
    auto action = named(window, name);
    if (!action->property("enabled").toBool())
        throw std::runtime_error("Disabled menu command: " + std::string(name));
    check(QMetaObject::invokeMethod(action, "trigger", Q_ARG(QObject *, nullptr)), "Menu command could not be triggered.");
    QCoreApplication::processEvents();
}

void checkHighlightedMenuRow(QQuickWindow *window, QQuickItem *row)
{
    const auto image = window->grabWindow();
    const auto scale = image.devicePixelRatio();
    const auto bg = image.pixelColor((row->mapToScene({4, 4}) * scale).toPoint());
    check(bg.red() > 190 && bg.green() < bg.red() - 30, "Missing highlighted menu background.");
    // A readable label can hide a pale shortcut, arrow, icon or checkmark. Sample them separately.
    auto *content = row->property("contentItem").value<QQuickItem *>();
    check(content && !content->childItems().isEmpty(), "Missing menu label.");
    auto parts = content->childItems();
    parts << row->property("arrow").value<QQuickItem *>() << row->property("indicator").value<QQuickItem *>();
    for (auto *part : parts) {
        if (!part || !part->isVisible() || part->width() <= 0 || part->height() <= 0)
            continue;
        const auto bounds = part->mapRectToScene(part->boundingRect());
        const auto pixels = QRectF(bounds.topLeft() * scale, bounds.size() * scale).toRect().intersected(image.rect());
        int contrast = 0;
        for (int y = pixels.top(); y <= pixels.bottom(); ++y)
            for (int x = pixels.left(); x <= pixels.right(); ++x)
                contrast = qMax(contrast, qGray(bg.rgb()) - qGray(image.pixel(x, y)));
        if (contrast <= 100)
            throw std::runtime_error("Low menu contrast in " + row->property("text").toString().toStdString()
                                     + " " + part->objectName().toStdString());
    }
}

void checkMenuContrast(QQuickWindow *window, const QDir &dir)
{
    // Cocoa owns the native menu bar. Exercise the Qt delegates on the offscreen platform.
    const auto center = [](QQuickItem *item) { return item->mapToScene(item->boundingRect().center()).toPoint(); };
    auto *bar = window->property("menuBar").value<QQuickItem *>();
    auto *headings = bar ? bar->property("contentItem").value<QQuickItem *>() : nullptr;
    check(headings, "Missing in-window menu bar.");
    int menus = 0, submenus = 0;
    for (auto *heading : headings->childItems()) {
        auto *menu = heading->property("menu").value<QObject *>();
        if (!menu)
            continue;
        QTest::mouseClick(window, Qt::LeftButton, {}, center(heading));
        check(waitFor([&] { return menu->property("visible").toBool(); }, 1000), "Menu did not open.");
        checkHighlightedMenuRow(window, heading);
        ++menus;
        auto *list = menu->property("contentItem").value<QQuickItem *>();
        auto *rows = list->property("contentItem").value<QQuickItem *>();
        bool sampled = false;
        for (auto *row : rows->childItems()) {
            auto *sub = row->property("subMenu").value<QObject *>();
            if (!row->isEnabled() || !row->isVisible() || !row->property("highlighted").isValid() || (sampled && !sub))
                continue;
            QTest::mouseMove(window, center(row));
            check(waitFor([&] { return row->property("highlighted").toBool(); }, 1000), "Menu hover failed.");
            checkHighlightedMenuRow(window, row);
            sampled = true;
            if (!sub)
                continue;
            if (!sub->property("visible").toBool())
                QTest::keyClick(window, Qt::Key_Right);
            auto *subList = sub->property("contentItem").value<QQuickItem *>();
            check(waitFor([&] { return subList->isVisible(); }, 1000), "Submenu did not open.");
            if (sub->property("currentIndex").toInt() < 0)
                QTest::keyClick(window, Qt::Key_Down);
            check(waitFor([&] { return subList->property("currentItem").value<QQuickItem *>() != nullptr; }, 1000),
                  "No active submenu command.");
            checkHighlightedMenuRow(window, subList->property("currentItem").value<QQuickItem *>());
            window->grabWindow().save(dir.filePath(sub->property("title").toString().remove('&') + ".png"));
            ++submenus;
            QTest::keyClick(window, Qt::Key_Escape);
        }
        check(sampled, "Menu had no enabled commands.");
        QTest::keyClick(window, Qt::Key_Escape);
    }
    check(menus >= 9 && submenus >= 4, "Missing menu or submenu coverage.");
}

// Exercise the normal link handling without launching a browser or mail client.
class AboutLinks : public QObject {
    Q_OBJECT
public:
    AboutLinks()
    {
        QDesktopServices::setUrlHandler("https", this, "capture");
        QDesktopServices::setUrlHandler("mailto", this, "capture");
    }
    ~AboutLinks() override
    {
        QDesktopServices::unsetUrlHandler("https");
        QDesktopServices::unsetUrlHandler("mailto");
    }
    QStringList opened;
    Q_INVOKABLE void capture(const QUrl &url) { opened.append(url.toString()); }
};

void checkSavedFile(QQuickWindow *window, const cutkind::Editor &editor, const QString &path)
{
    const auto modified = QFileInfo(path).lastModified();
    check(modified.isValid() && editor.statusFile() == path
              && editor.status().contains(QLocale().toString(modified, "HH:mm:ss")),
          "Save did not confirm the actual file and its modification time.");
#ifdef Q_OS_MACOS
    if (QGuiApplication::platformName() == "cocoa") {
        timespec used{};
        check(getxattr(QFile::encodeName(path), "com.apple.lastuseddate#PS", &used,
                       sizeof(used), 0, 0) == sizeof(used)
                  && used.tv_sec == modified.toSecsSinceEpoch()
                  && item(window, "showInFinder")->isVisible(),
              "A saved file was missing Finder metadata or its reveal action.");
    }
#endif
}
}

int runUiTest(QQmlApplicationEngine &qml, cutkind::Editor &editor, const QStringList &args)
{
    const QDir dir(args.at(2));
    const auto mode = args.at(3);
    auto window = qobject_cast<QQuickWindow *>(qml.rootObjects().first());
    const auto url = [&](const QString &name) { return QUrl::fromLocalFile(dir.filePath(name)); };
    const auto folder = QUrl::fromLocalFile(dir.absolutePath());
    const auto chooseExportFolder = [&](const QString &name) {
        item(window, "exportName")->setProperty("text", name);
        click(window, "chooseExportFolder");
    };
    try {
        check(window && QTest::qWaitForWindowExposed(window), "The editor window did not open.");
        if (mode == "guide-screens") {
            // The two clips are made from Cutkind's transition artwork by tests/help-screens.sh.
            window->resize(1360, 920);
            editor.setVertical(false);
            editor.importMedia({url("Lake.mp4"), url("Balloon.mp4")});
            editor.appendAsset(0);
            editor.appendAsset(1);
            check(editor.clips().size() == 4, "Missing sample clips for Help.");
            const auto picture = editor.selection()["id"].toString();
            const auto capture = [&](const QString &name, bool dismiss = false) {
                QTest::qWait(300);
                check(window->grabWindow().save(dir.filePath(name + ".png")), "Could not capture Help screenshot.");
                if (dismiss) {
                    QTest::keyClick(window, Qt::Key_Escape);
                    QTest::qWait(100);
                }
            };
            editor.seek(115);
            capture("editor");
            editor.split();
            capture("trim");
            editor.undo();
            editor.select(picture);
            editor.seek(115);
            editor.setClipZoom(130);
            capture("frame");
            editor.undo();
            editor.select(picture);
            click(window, "openTiming");
            click(window, "timingStart");
            click(window, "setSpeedKey");
            click(window, "timingEnd");
            item(window, "speedPercent")->setProperty("value", 200);
            click(window, "setSpeedKey");
            capture("rhythm");
            click(window, "closeTiming");
            editor.resetTiming();
            editor.seek(100);
            click(window, "effectsTab");
            click(window, "browseTransitions");
            capture("transition");
            click(window, "closeLibrary");
            auto *viewport = item(window, "effectsScroll")->property("contentItem").value<QQuickItem *>();
            check(viewport, "Missing effects viewport.");
            viewport->setProperty("contentY", item(window, "colorGrade")->mapToItem(viewport, {0, 0}).y() - 120);
            QTest::qWait(100);
            click(window, "colorGrade");
            capture("color", true);
            trigger(window, "windowInspector");
            editor.seek(0);
            click(window, "graphicsButton");
            item(window, "graphicText")->setProperty("text", "Maya Chen");
            capture("graphics", true);
            editor.editCaption(editor.addCaption(), 0, 75, "A morning by the lake.");
            click(window, "captionsPanel");
            capture("captions");
            trigger(window, "windowInspector");
            editor.select(editor.clips().last().toMap()["id"].toString());
            QTest::qWait(100);
            capture("tracks");
            click(window, "openMixer");
            capture("mixer", true);
            click(window, "exportVideo");
            capture("export");
            return 0;
        }
        if (mode == "graphics") {
            editor.addTitle();
            click(window, "graphicsButton");
            item(window, "graphicText")->setProperty("text", "Maya Chen");
            click(window, "graphicGuides");
            const auto spin = [&](const QString &name, int value) {
                auto *control = item(window, name);
                control->setProperty("value", value);
                QMetaObject::invokeMethod(control, "valueModified");
            };
            spin("graphicFrame", 15);
            spin("graphicValue_x", 25);
            const auto sample = item(window, "graphicPreview");
            check(waitFor([&] { return sample->property("status").toInt() == 1; }, 5000),
                  "Graphic sample did not load.");
            QTest::qWait(150);
            const auto shot = window->grabWindow();
            shot.save(dir.filePath("graphics.png"));
            const auto point = sample->mapToScene({sample->width() * .75, sample->height() * .8});
            check(shot.pixelColor((point * shot.devicePixelRatio()).toPoint()).red() < 45,
                  "Expected the lower third panel over the sample.");
            click(window, "applyGraphic");
            const auto graphic = editor.graphicAtPlayhead();
            check(graphic["text"] == "Maya Chen" && editor.position() == 15
                  && graphic["keys"].toList().size() == 2
                  && editor.graphicPose(graphic, 15)["x"].toInt() == 25, "Could not key a graphic.");
            editor.undo();
            check(editor.graphicAtPlayhead()["text"].toString().isEmpty(), "Undo did not remove graphic.");
            editor.redo();
            check(editor.graphicAtPlayhead() == graphic, "Redo did not restore graphic.");
            click(window, "graphicsButton");
            check(item(window, "graphicText")->property("text").toString() == "Maya Chen",
                  "Graphic text did not reopen.");
            return 0;
        }
        if (mode == "finder-save") {
            const auto document = url("Save test #1.cutkind");
            const auto path = document.toLocalFile();
            const auto recovery = dir.filePath("application-state/recovery.cutkind");
            window->setProperty("dialogSelections", QVariantMap{{"saveDialog", document}});
            const auto checkSave = [&] {
                check(!editor.dirty() && !QFile::exists(recovery) && !item(window, "unsavedChanges")->isVisible(),
                      "An explicit save left unsaved project changes.");
                checkSavedFile(window, editor, path);
            };
            click(window, "saveProject");
            checkSave();
            QFile previous(path);
            const auto earlier = QDateTime::currentDateTime().addSecs(-3600);
            check(previous.open(QIODevice::ReadWrite) && previous.setFileTime(earlier, QFile::FileModificationTime),
                  "Could not prepare an older project timestamp.");
            previous.close();
            editor.setVertical(false);
            check(editor.dirty() && QFile::exists(recovery)
                      && QFileInfo(path).lastModified().toSecsSinceEpoch() == earlier.toSecsSinceEpoch()
                      && editor.statusFile().isEmpty()
                      && item(window, "unsavedChanges")->isVisible(),
                  "Recovery autosave changed the project date or looked like a manual save.");
#ifdef Q_OS_MACOS
            check(getxattr(QFile::encodeName(recovery), "com.apple.lastuseddate#PS", nullptr, 0, 0, 0) < 0,
                  "Recovery files should not appear in Finder Recents.");
#endif
            QTest::keySequence(window, QKeySequence(QKeySequence::Save));
            checkSave();
            check(QFileInfo(path).lastModified() > earlier && editor.openProject(document) && !editor.vertical(),
                  "The Save shortcut did not update the project on disk.");
            editor.setVertical(true);
            trigger(window, "fileSave");
            checkSave();
            if (args.contains("--reveal"))
                click(window, "showInFinder");
            editor.undo();
            check(editor.dirty() && editor.statusFile().isEmpty(),
                  "Undo left a stale save confirmation.");
            check(!editor.saveProject(url("missing-folder/failed.cutkind")) && editor.dirty()
                      && editor.statusFile().isEmpty() && QFile::exists(recovery),
                  "A failed save looked successful or removed recovery data.");
            editor.discardRecovery();
            return 0;
        }
        if (mode == "project-open" || mode == "project-recovery") {
            const auto first = url("First project.cutkind");
            const auto second = url("Second #2.CUTKIND");
            const auto openFile = [](const QUrl &file) {
                QFileOpenEvent event(file);
                QCoreApplication::sendEvent(QCoreApplication::instance(), &event);
                QCoreApplication::processEvents();
            };
            if (mode == "project-recovery") {
                check(editor.recoveryAvailable(), "Missing unsaved project fixture.");
                openFile(first);
                check(editor.recoveryAvailable() && editor.projectUrl().isEmpty(),
                      "Opening a project bypassed recovery.");
                click(window, "recoverButton");
                check(editor.dirty() && editor.projectUrl() == second && editor.vertical(),
                      "Opening a project lost the recovered edits.");
                click(window, "saveBeforeProjectChange");
                check(!editor.dirty() && editor.projectUrl() == first && editor.openProject(second)
                          && editor.vertical(), "Save did not preserve recovered edits before opening.");
                return 0;
            }
            check(editor.saveProject(first), "Could not save first project.");
            editor.setVertical(false);
            check(editor.saveProject(second), "Could not save second project.");
            editor.newProject();
            openFile(second);
            check(editor.projectUrl() == second && !editor.vertical(), "Finder did not open the project.");
            editor.setVertical(true);
            openFile(second);
            openFile(QUrl("https://example.invalid/remote.cutkind"));
            openFile(url("movie.mp4"));
            check(editor.dirty() && window->property("pendingAction").toString().isEmpty(),
                  "A duplicate, remote, or non-project open interrupted editing.");
            openFile(first);
            check(editor.dirty() && editor.projectUrl() == second, "Finder discarded unsaved changes.");
            click(window, "cancelProjectChange");
            check(editor.dirty() && editor.projectUrl() == second && editor.vertical(),
                  "Cancel lost edits when opening a project from Finder.");
            // Leave the autosave for the next launch.
            return 0;
        }
        if (mode == "rhythm") {
            window->resize(1440, 1000);
            editor.importMedia({url("source.mp4")});
            editor.appendAsset(0);
            check(editor.duration() == 60 && editor.clips().size() == 2, "Missing original picture and sound.");
            const auto id = editor.selection()["id"].toString();
            QTest::qWait(120);
            click(window, "openTiming");
            click(window, "setSpeedKey");
            click(window, "timingEnd");
            item(window, "speedPercent")->setProperty("value", 200);
            click(window, "setSpeedKey");
            item(window, "speedOffset")->setProperty("value", 30);
            item(window, "freezeLength")->setProperty("value", 15);
            click(window, "setFreeze");
            check(editor.duration() == 57 && editor.sourceOffset(36) == 30
                      && editor.selection()["speedKeys"].toList().size() == 2
                      && editor.selection().contains("matchingAudio"), "Timing did not follow the matching audio.");
            window->grabWindow().save(dir.filePath("timing.png"));
            click(window, "closeTiming");
            editor.seek(3);
            click(window, "openBeats");
            click(window, "addBeats");
            check(editor.markers() == QVariantList({3, 18, 33, 48}), "Wrong 120 BPM beat grid.");
            editor.seek(17);
            click(window, "openBeats");
            click(window, "splitAtMarker");
            check(editor.position() == 18 && editor.selection()["frames"] == 39 && editor.sourceOffset(30) == 30,
                  "A split at a marker did not preserve the speed ramp.");
            editor.undo();
            editor.select(id);
            editor.seek(12);
            click(window, "openAdjustments");
            checkAdjustmentPicker(window, dir);
            item(window, "adjustmentEnd")->setProperty("value", 45);
            click(window, "applyAdjustment");
            check(editor.adjustments().size() == 1 && editor.adjustments().first().toMap()["end"] == 45,
                  "Missing time-bounded layer.");
            editor.seek(8);
            editor.addTitle();
            editor.editSelection(8, 0, 14, 3, 100, "Cutkind");
            const auto title = editor.selection()["id"].toString();
            check(QMetaObject::invokeMethod(item(window, "titleStyle"), "activated", Q_ARG(int, 1))
                      && editor.selection()["titleStyle"] == "Headline", "Title preset did not apply.");
            click(window, "captionsPanel");
            check(QMetaObject::invokeMethod(item(window, "captionAnimation"), "activated", Q_ARG(int, 2))
                      && editor.captionAnimation() == "Fade", "Missing animated captions.");
            editor.undo();
            check(editor.captionAnimation() == "Auto", "Undo did not restore automatic animation.");
            editor.redo();
            const auto file = url("timed.cutkind");
            check(editor.saveProject(file) && editor.openProject(file), "Could not reopen timed project.");
            editor.select(title);
            check(editor.selection()["titleStyle"] == "Headline" && editor.captionAnimation() == "Fade"
                      && editor.adjustments().size() == 1 && editor.markers().size() == 4, "Lost templates or markers.");
            editor.select(id);
            editor.resetTiming();
            check(editor.duration() == 60 && !editor.selection()["hasTiming"].toBool(), "Reset did not restore timing.");
            editor.undo();
            check(editor.duration() == 57, "Undo lost the ramp.");
            return 0;
        }
        if (mode == "clip-framing") {
            const auto fit = item(window, "fitClip");
            const auto fill = item(window, "fillClip");
            const auto zoom = item(window, "clipZoom");
            check(!fit->isEnabled() && !fill->isEnabled() && !zoom->isEnabled(),
                  "Framing needs a selected picture.");
            editor.importMedia({url("four-five.mp4")});
            editor.appendAsset(0);
            const auto video = editor.selection()["id"].toString();
            const auto monitor = item(window, "monitorImage");
            const auto checkPreview = [&](bool filled) {
                const auto image = window->grabWindow();
                const auto pixel = [&](double x, double y) {
                    const auto point = monitor->mapToScene({monitor->width() * x, monitor->height() * y});
                    return image.pixelColor((point * image.devicePixelRatio()).toPoint());
                };
                // The 4:5 fixture has blue sides. Fill should crop them, never stretch them.
                check(fit->property("selected").toBool() == !filled && fill->property("selected").toBool() == filled
                          && pixel(.5, .5).red() > 200
                          && (filled ? pixel(.5, .05).red() > 200 && pixel(.05, .5).red() > 200
                                     : pixel(.5, .05).red() < 20 && pixel(.05, .5).blue() > 200),
                      "Fit/Fill did not match the visible framing.");
            };
            click(window, "fitClip");
            checkPreview(false);
            const auto fitEstimate = editor.exportSummary("mp4", 0, false, QSize(720, 1280))["estimate"];
            window->grabWindow().save(dir.filePath("fit.png"));
            click(window, "fillClip");
            checkPreview(true);
            check(fitEstimate.isValid() && fitEstimate != editor.exportSummary("mp4", 0, false, QSize(720, 1280))["estimate"],
                  "Estimated size ignored the black bars around a fitted video.");
            window->grabWindow().save(dir.filePath("fill.png"));
            click(window, "undo");
            checkPreview(false);
            click(window, "redo");
            checkPreview(true);
            const auto saved = url("framing.cutkind");
            check(editor.saveProject(saved) && editor.openProject(saved), "Could not reopen the framed clip.");
            editor.select(editor.clips().last().toMap()["id"].toString());
            check(!fit->isEnabled() && !fill->isEnabled() && !zoom->isEnabled(),
                  "Audio exposed picture framing.");
            editor.select(video);
            click(window, "fillClip");
            check(!editor.dirty(), "Reselecting Fill changed the project.");
            checkPreview(true);
            const auto initialHeight = monitor->height();
            click(window, "expandPreview");
            check(monitor->height() > initialHeight && !item(window, "timelineScroller")->isVisible(),
                  "The preview did not expand into the editor window.");
            checkPreview(true);
            window->grabWindow().save(dir.filePath("expanded.png"));
            QTest::keyClick(window, Qt::Key_Right);
            QTest::keyClick(window, Qt::Key_Backspace);
            QTest::keyClick(window, Qt::Key_Escape);
            check(waitFor([&] { return monitor->height() == initialHeight; }, 1000)
                      && editor.position() == 1 && editor.selection()["id"] == video
                      && !editor.dirty() && !editor.canUndo(), "Expanded preview changed the project or failed to restore.");
            const auto center = monitor->mapToScene({monitor->width() / 2, monitor->height() / 2});
            QTest::mouseDClick(window, Qt::LeftButton, {}, center.toPoint());
            check(waitFor([&] { return monitor->height() > initialHeight; }, 1000),
                  "Double-click did not expand the preview.");
            click(window, "expandPreview");
            check(monitor->height() == initialHeight, "Back to editor did not restore the preview.");
            editor.exportVideo(folder, "filled.mp4", "mp4", 540);
            check(waitFor([&] { return !editor.exporting(); }, 30000) && editor.status().contains("Exported"),
                  "Failed to export a filled clip.");
            click(window, "fitClip");
            checkPreview(false);
            const auto checkZoom = [&](int percent) {
                check(editor.framingAtPlayhead()["zoom"].toInt() == percent
                          && zoom->property("value").toInt() == percent
                          && item(window, "framingZoom")->property("value").toInt() == percent,
                      "Clip zoom and framing controls disagree.");
            };
            click(window, "zoomInClip");
            checkZoom(110);
            click(window, "zoomOutClip");
            checkZoom(100);
            const auto at = [&](double fraction) {
                return zoom->mapToScene({zoom->width() * fraction, zoom->height() / 2}).toPoint();
            };
            QTest::mousePress(window, Qt::LeftButton, {}, at(.25));
            QTest::mouseMove(window, at(.6));
            QTest::mouseRelease(window, Qt::LeftButton, {}, at(1));
            QTest::qWait(80);
            checkZoom(400);
            check(!item(window, "zoomInClip")->isEnabled(), "Clip zoom exceeded its upper limit.");
            click(window, "undo");
            checkZoom(100);
            checkPreview(false);
            click(window, "redo");
            checkZoom(400);
            click(window, "resetClipZoom");
            checkZoom(100);
            checkPreview(false);
            click(window, "zoomInClip");
            click(window, "zoomInClip");
            const auto zoomed = url("zoomed.cutkind");
            check(editor.saveProject(zoomed) && editor.openProject(zoomed), "Could not reopen a zoomed clip.");
            editor.select(video);
            editor.seek(29);
            QTest::qWait(80);
            checkZoom(120);
            const auto image = window->grabWindow();
            const auto red = [&](double x, double y) {
                const auto point = monitor->mapToScene({monitor->width() * x, monitor->height() * y});
                return image.pixelColor((point * image.devicePixelRatio()).toPoint()).red();
            };
            // 120% Fit retains narrow bars and blue edges, unlike either 100% Fit or Fill.
            check(!editor.selection()["fill"].toBool() && red(.5, .04) < 20 && red(.5, .11) > 200
                      && red(.025, .5) < 20 && red(.09, .5) > 200,
                  "Preview did not magnify the selected clip around its centre.");
            image.save(dir.filePath("zoomed.png"));
            editor.exportVideo(folder, "zoomed.mp4", "mp4", 540);
            check(waitFor([&] { return !editor.exporting(); }, 30000) && editor.status().contains("Exported"),
                  "Failed to export a zoomed clip.");

            window->resize(window->minimumWidth(), window->height());
            editor.setClipFraming(true, 12, -8, 140, false);
            QTest::qWait(80);
            click(window, "zoomInClip");
            checkZoom(150);
            check(editor.selection()["fill"].toBool() && editor.framingAtPlayhead()["x"] == 12
                      && editor.framingAtPlayhead()["y"] == -8,
                  "Zoom changed Fill or the picture position.");
            editor.seek(20);
            editor.setClipFraming(true, -4, 4, 190, true);
            editor.seek(10);
            checkZoom(170);
            click(window, "zoomInClip");
            checkZoom(180);
            check(editor.framingAtPlayhead()["keyed"].toBool() && editor.framingAtPlayhead()["x"] == 4
                      && editor.framingAtPlayhead()["y"] == -2,
                  "Zoom lost the interpolated picture position.");
            editor.seekFramingKey(false);
            checkZoom(150);
            editor.seek(20);
            checkZoom(190);
            editor.discardRecovery();
            return 0;
        }
        if (mode == "clip-pan") {
            if (QGuiApplication::platformName() == "cocoa") {
                window->requestActivate();
                check(QTest::qWaitForWindowActive(window), "The preview window did not receive keyboard focus.");
            }
            editor.setVertical(false);
            editor.importMedia({url("corners.mp4")});
            editor.appendAsset(0);
            const auto video = editor.selection()["id"].toString();
            const auto pan = item(window, "clipPan");
            check(!pan->property("enabled").toBool(), "An uncropped picture was draggable.");
            editor.seek(12);
            QTest::qWait(80);
            const auto at = [&](double x, double y) {
                return pan->mapToScene({pan->width() * x, pan->height() * y}).toPoint();
            };
            const auto blue = [&](double x, double y) {
                const auto image = window->grabWindow();
                return image.pixelColor(at(x, y) * image.devicePixelRatio()).blue() > 200;
            };
            const auto offsets = [&](int x, int y, int zoom) {
                const auto key = editor.framingAtPlayhead();
                if (key["x"] == x && key["y"] == y && key["zoom"] == zoom)
                    return true;
                qWarning() << "Expected framing" << x << y << zoom << "got" << key
                           << "preview centre" << at(.5, .5) << "active window" << window->isActive();
                return false;
            };
            const QPointingDevice trackpad("Trackpad", 1001, QInputDevice::DeviceType::TouchPad,
                                          QPointingDevice::PointerType::Finger,
                                          QInputDevice::Capability::Position, 5, 1);
            const auto gesture = [&](Qt::NativeGestureType type, const QPoint &point, double value = 0.) {
                QNativeGestureEvent event(type, &trackpad, 0, point, point, window->mapToGlobal(point), value, {});
                QCoreApplication::sendEvent(window, &event);
                QTest::qWait(30);
            };
            const auto pinch = [&](const QPoint &point, double delta) {
                gesture(Qt::BeginNativeGesture, point);
                gesture(Qt::ZoomNativeGesture, point, delta);
                gesture(Qt::EndNativeGesture, point);
            };
            pinch({20, 20}, 1.);
            check(offsets(0, 0, 100), "Pinching outside the preview edited the clip.");
            const auto focus = at(.25, .75);
            gesture(Qt::BeginNativeGesture, focus);
            gesture(Qt::ZoomNativeGesture, focus, .25);
            gesture(Qt::ZoomNativeGesture, focus, .6);
            check(offsets(0, 0, 100) && blue(.65, .35)
                      && item(window, "clipZoom")->property("value").toInt() == 200,
                  "Pinching did not show a live crop around the pointer.");
            gesture(Qt::EndNativeGesture, focus);
            check(offsets(25, -25, 200), "Pinch did not commit the previewed crop.");
            click(window, "undo");
            check(offsets(0, 0, 100) && !blue(.65, .35), "Undo did not reverse one whole pinch.");
            click(window, "redo");
            pinch(focus, -.5);
            check(offsets(0, 0, 100), "Pinching inward did not restore the original framing.");
            const auto center = at(.5, .5);
            gesture(Qt::BeginNativeGesture, center);
            gesture(Qt::ZoomNativeGesture, center, .5);
            QTest::keyClick(window, Qt::Key_Escape);
            gesture(Qt::EndNativeGesture, center);
            check(offsets(0, 0, 100), "Escape did not cancel a pinch.");
            pinch(center, -.9);
            check(offsets(0, 0, 25), "Inward pinch exceeded the minimum clip zoom.");
            click(window, "resetClipZoom");
            pinch(center, 1.);
            check(offsets(0, 0, 200), "Pinch zoom at the centre changed the position.");
            const auto pull = [&] {
                QTest::mousePress(window, Qt::LeftButton, {}, at(.1, .9));
                QTest::mouseMove(window, at(.3, .7), 25);
                QTest::mouseMove(window, at(.9, .1), 25);
                QTest::qWait(80);
            };
            const auto release = [&] {
                QTest::mouseRelease(window, Qt::LeftButton, {}, at(.9, .1));
                QTest::qWait(80);
            };
            check(pan->property("enabled").toBool() && !blue(.8, .2), "Missing zoomed preview.");
            pull();
            check(blue(.8, .2) && offsets(0, 0, 200), "Drag did not preview the new crop before committing.");
            QTest::keyClick(window, Qt::Key_Escape);
            release();
            check(!blue(.8, .2) && offsets(0, 0, 200), "Escape left the transient crop behind.");
            pull();
            release();
            check(blue(.8, .2) && offsets(50, -50, 200), "Drag went beyond the source edges.");
            click(window, "undo");
            check(!blue(.8, .2) && offsets(0, 0, 200), "One drag was not one edit.");
            click(window, "redo");
            check(blue(.8, .2) && offsets(50, -50, 200), "Redo lost the crop.");
            const auto saved = url("pan.cutkind");
            check(editor.saveProject(saved) && editor.openProject(saved), "Could not reopen the crop.");
            editor.select(video);
            QTest::qWait(80);
            check(blue(.8, .2) && offsets(50, -50, 200), "Reopening lost the crop.");
            window->grabWindow().save(dir.filePath("panned.png"));
            editor.exportVideo(folder, "panned.mp4", "mp4", 540);
            check(waitFor([&] { return !editor.exporting(); }, 30000) && editor.status().contains("Exported"),
                  "Failed to export the crop.");

            // Saving, reopening and exporting can resize the preview.
            window->grabWindow();
            pinch(at(.5, .5), 2.);
            check(offsets(100, -100, 400), "Pinching a panned clip lost its focal point or zoom limit.");
            pull();
            release();
            pull();
            release();
            check(offsets(150, -150, 400) && item(window, "framingX")->property("value") == 150
                      && item(window, "framingY")->property("value") == -150,
                  "The far corner was unreachable at maximum zoom.");
            const auto wide = url("wide-pan.cutkind");
            check(editor.saveProject(wide) && editor.openProject(wide), "Large offsets failed to reopen.");
            editor.select(video);
            check(offsets(150, -150, 400), "Large offsets failed to round-trip.");
            click(window, "resetClipZoom");
            check(offsets(0, 0, 100), "Reset left the panned picture outside the frame.");
            editor.setVertical(true);
            click(window, "fillClip");
            QTest::mouseDClick(window, Qt::LeftButton, {}, at(.5, .5));
            check(waitFor([&] { return window->property("previewExpanded").toBool(); }, 1000),
                  "Drag support broke double-click to expand.");
            QTest::qWait(80);
            pinch(at(.5, .5), .25);
            check(offsets(0, 0, 125) && editor.selection()["fill"].toBool(),
                  "Pinching the expanded portrait preview changed Fill or failed to zoom.");
            pinch(at(.5, .5), -.2);
            pull();
            release();
            check(offsets(80, 0, 100) && blue(.75, .7), "Portrait Fill did not pan only the cropped axis.");
            click(window, "expandPreview");
            editor.setVertical(false);
            editor.setClipFraming(true, 0, 0, 140, false);
            editor.seek(20);
            editor.setClipFraming(true, 10, -10, 180, true);
            editor.seek(10);
            pinch(at(.5, .5), .25);
            check(offsets(6, -6, 200) && editor.framingAtPlayhead()["keyed"].toBool(),
                  "Pinch did not zoom the current framing key.");
            click(window, "undo");
            check(offsets(5, -5, 160) && !editor.framingAtPlayhead()["keyed"].toBool(),
                  "Undo did not restore the interpolated framing.");
            pull();
            release();
            check(offsets(30, -30, 160) && editor.framingAtPlayhead()["keyed"].toBool()
                      && editor.selection()["fill"].toBool(), "Drag did not edit the current framing key.");
            editor.seek(0);
            check(offsets(0, 0, 140), "Drag changed the preceding key.");
            editor.seek(20);
            check(offsets(10, -10, 180), "Drag changed the following key.");
            editor.discardRecovery();
            return 0;
        }
        if (mode == "export-options") {
            AboutLinks links;
            const auto share = item(window, "exportShareBar");
            check(!share->isVisible(), "Offered to share without an export.");
            editor.importMedia({url("source.mp4")});
            editor.appendAsset(0);
            check(editor.duration() == 30 && editor.saveProject(url("sample.cutkind")),
                  "Could not prepare export fixture.");
            editor.exportVideo(folder, "source.mp4");
            check(!editor.exporting() && editor.status().contains("source media"), "Source overwrite allowed.");
            for (const auto &invalid : {url("missing"), url("source.mp4"), QUrl{}}) {
                editor.exportVideo(invalid, "sample");
                check(!editor.exporting() && editor.status().contains("folder"), "Invalid folder accepted.");
            }
            editor.exportVideo(folder, "../outside");
            check(!editor.exporting(), "Export path could leave the selected folder.");
            editor.exportVideo(folder, "bad.mp4", "mov", 720);
            check(!editor.exporting() && editor.status().contains(".mov"), "Wrong file extension accepted.");
            editor.exportVideo(folder, "bad.xyz", "xyz", 720);
            check(!editor.exporting(), "Unknown format accepted.");
            editor.exportVideo(folder, "bad.mp4", "mp4", 721);
            check(!editor.exporting(), "Invalid resolution accepted.");
            for (const auto size : {QSize(0, 720), QSize(14, 720), QSize(640, 481), QSize(4098, 720)}) {
                editor.exportVideo(folder, "bad.mp4", "mp4", 0, false, size);
                check(!editor.exporting(), "Invalid custom dimensions accepted.");
            }
            const cutkind::VideoExport square{"mp4", 0, false, QSize(1080, 1080)};
            check(square.estimatedBytes(false, 0) == 0
                      && square.estimatedBytes(false, 60) > square.estimatedBytes(false, 30)
                      && square.estimatedBytes(true, 30) == square.estimatedBytes(false, 30)
                      && square.estimatedBytes(false, cutkind::maxFrames) > 4294967296LL,
                  "Estimate did not track timeline length or overflowed on a long project.");

            QTest::keyClick(window, Qt::Key_E, Qt::ControlModifier);
            QTest::qWait(80);
            check(item(window, "exportFormat_mp4")->property("selected").toBool()
                      && item(window, "exportSize_1080")->property("selected").toBool()
                      && item(window, "exportHigh")->property("selected").toBool(),
                  "The export shortcut did not show the default MP4 profile.");
            check(item(window, "exportName")->property("text") == "sample"
                      && item(window, "chooseExportFolder")->property("text") == "Choose folder…"
                      && named(window, "exportDialog")->property("selectedFolder").isValid(),
                  "Export did not offer the project name and a folder picker.");
            QTest::keyClick(window, Qt::Key_Right);
            QTest::keyClick(window, Qt::Key_Escape);
            check(editor.position() == 0 && !editor.exporting() && !editor.dirty()
                      && named(window, "fileExportVideo")->property("enabled").toBool(),
                  "Export settings did not isolate shortcuts or close cleanly.");

            const QString nested = "Exports #1/Final cuts";
            check(dir.mkpath(nested), "Could not create export destination.");
            window->setProperty("dialogSelections", QVariantMap{{"exportDialog", url(nested)}});
            click(window, "exportVideo");
            click(window, "exportSize_360");
            for (const auto name : {"", "  ", ".", "..", "../escape", "/absolute", "nested/clip", ".hidden"}) {
                item(window, "exportName")->setProperty("text", name);
                check(!item(window, "chooseExportFolder")->isEnabled(), "Unsafe export name accepted.");
            }
            const auto target = dir.filePath(nested + "/Edit #1.v2.mp4");
            chooseExportFolder("Edit #1.v2");
            check(waitFor([&] { return !editor.exporting(); }, 30000)
                      && QFileInfo(target).size() > 0 && !QFile::exists(dir.filePath(nested + ".mp4")),
                  "Video was not saved inside the chosen folder.");
            checkSavedFile(window, editor, target);
            check(share->isVisible() && share->property("file").toUrl() == QUrl::fromLocalFile(target)
                      && share->property("fileName") == "Edit #1.v2.mp4" && links.opened.isEmpty(),
                  "Share offer did not wait for the exact published movie.");
            QFile fixture(dir.filePath("export-sharing.json"));
            check(fixture.open(QIODevice::ReadOnly), "Missing export sharing fixture.");
            const auto destinations = QJsonDocument::fromJson(fixture.readAll()).array();
            check(destinations.size() == 5, "Incorrect share destination count.");
            window->grabWindow().save(dir.filePath("export-sharing.png"));
            for (const auto &entry : destinations) {
                const auto name = entry.toObject()["name"].toString();
                const auto button = "shareTo" + name;
                check(item(window, button)->property("text") == name, "Missing share destination.");
                click(window, button);
                check(links.opened == QStringList{entry.toObject()["url"].toString()},
                      "Unexpected share URL or local information in URL.");
                links.opened.clear();
            }
            click(window, "dismissExportShare");
            check(!share->isVisible() && QFileInfo(target).size() > 0, "Done did not keep the exported movie.");
            const auto modified = QFileInfo(target).lastModified();
            click(window, "exportVideo");
            chooseExportFolder("Edit #1.v2.mp4");
            check(!editor.exporting(), "Replacing an existing export did not ask for confirmation.");
            click(window, "cancelReplaceExport");
            check(!editor.exporting() && QFileInfo(target).lastModified() == modified
                      && item(window, "exportName")->property("text") == "Edit #1.v2.mp4",
                  "Cancel changed the existing file or lost the export name.");
            click(window, "chooseExportFolder");
            click(window, "replaceExport");
            check(waitFor([&] { return !editor.exporting(); }, 30000)
                      && QFileInfo(target).lastModified() > modified && editor.progress() == 100,
                  "Confirmed replacement did not finish.");
            checkSavedFile(window, editor, target);
            check(share->isVisible(), "Confirmed replacement did not offer sharing.");

            // A new destination can appear between choosing the folder and finishing the render.
            editor.exportVideo(folder, "late");
            QFile late(dir.filePath("late.mp4"));
            check(editor.exporting() && late.open(QIODevice::WriteOnly | QIODevice::NewOnly)
                      && late.write("keep") == 4, "Could not simulate a conflicting file.");
            late.close();
            check(waitFor([&] { return !editor.exporting(); }, 30000) && editor.progress() < 100
                      && editor.statusFile().isEmpty() && late.open(QIODevice::ReadOnly) && late.readAll() == "keep",
                  "Export replaced a new file without confirmation or reported false success.");
            check(!share->isVisible(), "A failed export offered a stale movie.");

            window->setProperty("dialogSelections", QVariantMap{{"exportDialog", folder}});
            const auto render = [&](QString name, QString format, int size, bool compact = false) {
                click(window, "exportVideo");
                click(window, "exportFormat_" + format);
                const auto preset = "exportSize_" + QString::number(size);
                click(window, preset);
                click(window, compact ? "exportCompact" : "exportHigh");
                const auto dimensions = item(window, preset)->property("dimensions").toString();
                const auto width = editor.vertical() ? size : size * 16 / 9;
                const auto height = editor.vertical() ? size * 16 / 9 : size;
                check(dimensions == QString("%1 × %2").arg(width).arg(height),
                      "Resolution label did not follow project orientation.");
                check(item(window, "exportSuffix")->property("text") == "." + format,
                      "Export suffix did not follow the selected format.");
                if (format == "webm")
                    window->grabWindow().save(dir.filePath("options.png"));
                chooseExportFolder(name);
                if (!name.contains('.'))
                    name += "." + format;
                check(waitFor([&] { return !editor.exporting(); }, 30000) && editor.progress() == 100
                          && editor.status().startsWith("Exported") && QFile::exists(dir.filePath(name)),
                      "Export did not finish with the chosen format.");
            };
            render("portrait", "mov", 720);
            render("mobile.webm", "webm", 360, true);
            render("tall.mkv", "mkv", 1440);

            const auto estimate = [&] { return item(window, "exportEstimate")->property("text").toString(); };
            const auto enterPixels = [&](const QString &field, QString digits) {
                click(window, field);
                QTest::keySequence(window, QKeySequence::SelectAll);
                QTest::keyClick(window, Qt::Key_Backspace);
                for (const auto digit : digits)
                    QTest::keyClick(window, Qt::Key(Qt::Key_0 + digit.digitValue()));
                QTest::qWait(30);
            };
            const auto finishCustom = [&](QString name) {
                check(item(window, "exportCustom")->property("selected").toBool() && estimate() != "—",
                      "Valid dimensions did not activate Custom and show an estimate.");
                QTextStream(stdout) << name << " estimated at " << estimate() << Qt::endl;
                chooseExportFolder(name);
                check(waitFor([&] { return !editor.exporting(); }, 30000)
                          && editor.status().startsWith("Exported") && QFile::exists(dir.filePath(name)),
                      "Custom export failed.");
            };
            click(window, "exportVideo");
            click(window, "exportFormat_mp4");
            click(window, "exportSize_1080");
            const auto fullHd = estimate();
            check(item(window, "exportWidth")->property("text") == "1080"
                      && item(window, "exportHeight")->property("text") == "1920" && fullHd != "—",
                  "Preset did not populate dimensions and estimate.");
            for (const auto value : {"", "1", "725", "5000"}) {
                enterPixels("exportHeight", value);
                check(!item(window, "chooseExportFolder")->isEnabled() && estimate() == "—"
                          && item(window, "exportSizeHint")->isVisible(),
                      "Invalid dimensions allowed export or kept a stale estimate.");
            }
            enterPixels("exportHeight", "1080");
            const auto squareEstimate = estimate();
            check(squareEstimate != fullHd && item(window, "exportAspect")->property("text").toString().startsWith("1:1"),
                  "Editing only height did not update the aspect ratio and estimate.");
            click(window, "exportCompact");
            check(estimate() != squareEstimate, "Quality did not update the estimate.");
            click(window, "exportHigh");
            click(window, "exportFormat_webm");
            check(estimate() != squareEstimate, "Codec did not update the estimate.");
            click(window, "exportFormat_mp4");
            check(estimate() == squareEstimate, "Restoring the settings did not restore the estimate.");
            finishCustom("square.mp4");
            click(window, "exportVideo");
            check(estimate() == squareEstimate, "Reopening lost the custom dimensions.");
            click(window, "exportCustom");
            enterPixels("exportWidth", "1000");
            enterPixels("exportHeight", "1250");
            check(item(window, "exportAspect")->property("text").toString().startsWith("4:5"),
                  "Custom portrait display aspect is incorrect.");
            window->grabWindow().save(dir.filePath("custom.png"));
            finishCustom("portrait-custom.mp4");
            click(window, "exportVideo");
            click(window, "exportFormat_mov");
            enterPixels("exportWidth", "854");
            enterPixels("exportHeight", "480");
            finishCustom("landscape-custom.mov");
            check(!editor.dirty() && editor.vertical(), "Export settings changed the project.");
            editor.setVertical(false);
            render("wide.MOV", "mov", 540);
            render("high.mp4", "mp4", 1080);
            render("compact.mp4", "mp4", 1080, true);
            render("uhd.mp4", "mp4", 2160);
            editor.undo();
            check(editor.vertical() && editor.canRedo(), "Export changed the undo history.");
            editor.discardRecovery();
            return 0;
        }
        if (mode == "menu-bar") {
            for (const char *name : {"fileMenu", "editMenu", "clipMenu", "timelineMenu", "playbackMenu",
                                     "captionsMenu", "viewMenu", "windowMenu", "helpMenu"})
                check(!named(window, name)->property("title").toString().isEmpty(), "Missing menu title.");
            for (const char *name : {"editUndo", "editCut", "clipSplit", "clipEffect", "playPause",
                                     "captionAdd", "viewPreview", "timelineFit"})
                check(!named(window, name)->property("enabled").toBool(), "Empty project command was enabled.");
            QFile helpFixture(dir.filePath("help.json"));
            check(helpFixture.open(QIODevice::ReadOnly), "Missing shared Help expectations.");
            const auto help = QJsonDocument::fromJson(helpFixture.readAll()).object();
            trigger(window, "helpGuide");
            auto *guide = named(window, "helpDialog");
            auto *query = item(window, "helpSearch");
            check(guide->property("visible").toBool() && !window->property("fileCommandsAvailable").toBool()
                  && guide->property("topicId").toString() == help["first"].toString(), "Help failed to open.");
            const auto topics = qml.rootContext()->contextProperty("helpTopics").toList();
            check(!topics.isEmpty() && topics.last().toMap()["id"] == help["last"].toString(), "Missing Help topics.");
            for (const auto &entry : topics) {
                const auto topic = entry.toMap();
                query->setProperty("text", topic["title"]);
                check(guide->property("topicId") == topic["id"]
                      && item(window, "helpScreenshot")->property("status").toInt() == 1, "Missing Help screenshot.");
            }
            query->setProperty("text", "unmatched-query");
            check(guide->property("topicId").toString().isEmpty(), "Unexpected Help result.");
            query->setProperty("text", help["search"].toString().toUpper());
            QTest::qWait(100);
            check(guide->property("topicId").toString() == help["match"].toString(), "Help step search failed.");
            auto *article = item(window, "helpArticle");
            article->setProperty("contentY", article->property("contentHeight").toReal() - article->height());
            QTest::qWait(100);
            click(window, "helpEnlarge");
            check(named(window, "helpViewer")->property("visible").toBool(), "Could not enlarge Help screenshot.");
            QTest::keyClick(window, Qt::Key_Escape);
            query->setProperty("text", "");
            QTest::qWait(100);
            window->grabWindow().save(dir.filePath("guide.png"));
            click(window, "closeHelp");
            check(window->property("fileCommandsAvailable").toBool() && !editor.dirty(), "Help changed the edit.");
            AboutLinks links;
            trigger(window, "aboutCutkind");
            const auto about = named(window, "aboutDialog");
            check(about->property("visible").toBool() && !window->property("fileCommandsAvailable").toBool(),
                  "About Cutkind did not isolate editor commands.");
            check(window->grabWindow().save(dir.filePath("about.png")), "Missing About screenshot.");
            for (const char *name : {"aboutWebsite", "aboutSupport", "aboutDaira", "aboutReefDiary",
                                     "aboutMoneyDiary", "aboutKira"})
                click(window, name);
            check(links.opened == QStringList{"https://tharatech.io/", "mailto:info@tharatech.io",
                                              "https://tharatech.io/daira/", "https://reefdiary.io/",
                                              "https://moneydiary.io/", "https://kiracrm.io/"},
                  "About Cutkind opened the wrong links.");
            click(window, "closeAbout");
            check(!about->property("visible").toBool() && !editor.dirty(), "About failed to close cleanly.");
            trigger(window, "aboutCutkind");
            item(window, "aboutSupport")->forceActiveFocus(Qt::TabFocusReason);
            QTest::keyClick(window, Qt::Key_Return);
            check(links.opened.size() == 7 && links.opened.last() == "mailto:info@tharatech.io",
                  "Keyboard activation did not open the support address.");
            QTest::keyClick(window, Qt::Key_Escape);
            check(!about->property("visible").toBool() && window->property("fileCommandsAvailable").toBool(),
                  "Escape did not restore editor commands after About.");
        }
        if (mode == "transport-shortcuts" || mode == "edit-shortcuts" || mode == "menu-bar") {
            const auto still = [&](const QString &name, Qt::GlobalColor color) {
                QImage image(320, 568, QImage::Format_RGB32);
                image.fill(color);
                const auto path = dir.filePath(name);
                check(image.save(path), "Could not write a shortcut fixture.");
                return QUrl::fromLocalFile(path);
            };
            editor.importMedia({still("red.png", Qt::red), still("blue.png", Qt::blue)});
            editor.appendAsset(0);
            editor.appendAsset(1);
            check(editor.duration() == 180, "Shortcut timeline did not load.");
        }
        if (mode == "menu-bar") {
            if (args.contains("--interactive"))
                return QCoreApplication::exec();
            const auto run = [&](const char *name) { trigger(window, name); };
            const auto enabled = [&](const char *name) { return named(window, name)->property("enabled").toBool(); };
            const auto checked = [&](const char *name) { return named(window, name)->property("checked").toBool(); };
            const auto timeline = item(window, "timeline");
            const auto selected = editor.selection()["id"].toString();
            run("aboutCutkind");
            check(!enabled("playPause") && !enabled("fileClose"), "About left project commands active.");
            QTest::keySequence(window, QKeySequence(QKeySequence::Close));
            check(!named(window, "aboutDialog")->property("visible").toBool() && enabled("playPause")
                      && editor.selection()["id"].toString() == selected && editor.duration() == 180,
                  "Closing About changed the active project.");
            check(!enabled("clipSplit") && enabled("clipTransition"), "Invalid commands at a clip boundary.");
            run("timelineEnd");
            check(editor.position() == 179 && !enabled("nextFrame"), "End missed the last frame.");
            run("previousEdit");
            check(editor.position() == 90, "Previous edit skipped a cut.");
            run("timelineStart");
            run("nextEdit");
            run("nextFrame");
            check(editor.position() == 91 && enabled("clipSplit"), "Navigation did not update the split action.");
            run("previousFrame");
            editor.seek(120);
            QTest::keySequence(window, QKeySequence("Ctrl+B"));
            check(editor.clips().size() == 3 && editor.selection()["start"] == 120, "Split shortcut failed.");
            run("editUndo");
            run("editRedo");
            check(editor.clips().size() == 3, "Menu redo failed.");
            run("editUndo");
            editor.select(selected);
            run("clipTrimStart");
            check(editor.selection()["start"] == 120, "Menu trim failed.");
            run("previousEdit");
            check(editor.position() == 90, "Navigation skipped the end of a clip before a gap.");
            run("editUndo");
            editor.select(selected);
            run("editCut");
            check(editor.clips().size() == 1 && enabled("editPaste"), "Cut did not retain the clip.");
            run("editPaste");
            check(editor.clips().size() == 2 && editor.selection()["name"] == "blue.png", "Paste lost the cut clip.");
            run("editDuplicate");
            run("editRipple");
            check(editor.duration() == 180, "Duplicate or ripple delete failed.");
            editor.select(editor.clips().last().toMap()["id"].toString());
            run("clipFill");
            check(editor.selection()["fill"].toBool() && checked("clipFill"), "Fill was not reflected in the menu.");
            run("clipFit");
            run("clipTransition");
            check(named(window, "effectBrowser")->property("transitions").toBool() && !enabled("editCut"),
                  "Transition picker did not block edits.");
            click(window, "closeLibrary");
            run("clipEffect");
            check(!named(window, "effectBrowser")->property("transitions").toBool(), "Wrong effects picker.");
            click(window, "closeLibrary");
            run("timelineAudioTrack");
            run("timelineVideoTrack");
            run("timelineLandscape");
            check(editor.tracks().size() == 6 && !editor.vertical() && checked("timelineLandscape"),
                  "Timeline commands failed.");
            run("timelinePortrait");
            run("timelinePortrait");
            check(editor.vertical() && checked("timelinePortrait") && !checked("timelineLandscape"),
                  "Reselecting the current aspect ratio cleared the menu checkmark.");
            run("timelineSnap");
            check(!timeline->property("snapping").toBool() && !checked("timelineSnap"), "Snap was out of sync.");
            QTest::keyClick(window, Qt::Key_S);
            check(checked("timelineSnap"), "Snap shortcut failed.");
            run("timelineZoomIn");
            check(timeline->property("pixels").toReal() > 3.4, "Timeline zoom failed.");
            run("timelineZoomOut");
            run("timelineFit");
            check(timeline->property("pixels").toReal() * editor.duration() <= item(window, "timelineScroller")->width(),
                  "Zoom to fit left clips outside the window.");
            run("viewPreview");
            check(window->property("previewExpanded").toBool() && !enabled("editDelete") && enabled("playPause"),
                  "Expanded preview did not isolate editing from transport.");
            run("viewPreview");
            run("timelineStart");
            run("captionAdd");
            run("captionPunch");
            run("captionVisible");
            check(editor.captions().size() == 1 && editor.captionStyle() == 1 && !editor.captionsVisible(),
                  "Caption menu did not update the project.");
            run("captionClean");
            run("captionVisible");
            run("editCut");
            check(editor.captions().isEmpty() && editor.clips().size() == 2, "Cut removed the wrong selection.");
            run("editPaste");
            check(editor.captions().size() == 1, "Paste did not restore a caption.");
            run("timelineTitle");
            const auto title = item(window, "titleField");
            title->forceActiveFocus();
            run("selectAllText");
            run("editCut");
            check(title->property("text").toString().isEmpty() && editor.clips().size() == 3,
                  "Menu Cut did not stay in the title field.");
            run("editPaste");
            check(title->property("text") == "Your title", "Menu Paste did not stay in text.");
#if QT_VERSION >= QT_VERSION_CHECK(6, 9, 0)
            // These built-in actions keep their light text even when selected.
            QQmlExpression palette(qmlContext(title), title, "ContextMenu.menu.palette");
            const auto editColors = palette.evaluate().value<QObject *>();
            check(editColors && editColors->property("light").value<QColor>().lightness() < 125
                      && editColors->property("midlight").value<QColor>().lightness() < 125
                      && editColors->property("windowText").value<QColor>().lightness() > 220,
                  "Text editing menu lost contrast.");
#endif
            timeline->forceActiveFocus();
            run("windowEffects");
            check(window->property("effectsOpen").toBool(), "Effects inspector did not open.");
            run("windowInspector");
            run("windowCaptions");
            check(item(window, "captionPanelContent")->isVisible(), "Captions panel did not open.");
            run("helpShortcuts");
            check(named(window, "shortcutOverlay")->property("visible").toBool() && !enabled("timelineTitle"),
                  "Keyboard guide did not isolate editing.");
            QTest::keyClick(window, Qt::Key_Escape);
            QTest::qWait(100);
            click(window, "assetDrag0");
            check(!enabled("editCut") && !enabled("editDelete") && enabled("editCopy"), "Referenced media was removable.");
            run("appendMedia");
            check(editor.clips().size() == 4, "Media menu did not append the selected asset.");
            check(editor.saveProject(url("menus.cutkind")) && editor.openProject(url("menus.cutkind"))
                      && editor.clips().size() == 4 && editor.captions().size() == 1 && editor.tracks().size() == 6,
                  "Menu edits did not survive save and reopen.");
            if (QGuiApplication::platformName() == "offscreen") {
                editor.select(editor.clips().last().toMap()["id"].toString());
                checkMenuContrast(window, dir);
            }
            return 0;
        }
        if (mode == "edit-shortcuts") {
            const auto press = [&](Qt::Key key) { QTest::keyClick(window, key); };
            const auto copy = [&] { QTest::keySequence(window, QKeySequence::Copy); };
            const auto paste = [&] { QTest::keySequence(window, QKeySequence::Paste); };
            const auto clickTimeline = [&](int frame, int y) {
                const auto point = item(window, "timelineScroller")->mapToScene({frame * 3.4, qreal(y)});
                QTest::mouseClick(window, Qt::LeftButton, {}, point.toPoint());
                QTest::qWait(70);
            };
            editor.select(editor.clips().first().toMap().value("id").toString());
            editor.editSelection(0, 0, 30, 1, 100, {});
            editor.setClipImageAdjustments(12, 5, -7);
            const auto original = editor.selection();
            const auto originalClips = editor.clips();
            const auto hint = item(window, "deleteClip")->property("shortcutHint").toString();
            check(hint.contains("Backspace") && hint.contains("Delete"), "Missing delete shortcut hints.");
            copy();
            editor.seek(35);
            QTest::keyClick(window, Qt::Key_Question, Qt::ShiftModifier);
            press(Qt::Key_Delete);
            paste();
            check(named(window, "shortcutOverlay")->property("visible").toBool()
                      && editor.clips().size() == 2 && editor.selection() == original,
                  "The shortcut overlay did not block timeline edits.");
            press(Qt::Key_Escape);
            press(Qt::Key_Backspace);
            check(editor.clips().size() == 1 && editor.clips().first().toMap().value("start") == 90,
                  "Backspace did not delete the selected clip without moving the next clip.");
            editor.undo();
            editor.seek(35);
            paste();
            const auto pasted = editor.selection();
            check(editor.clips().size() == 3 && pasted.value("id") != original.value("id")
                      && pasted.value("name") == "red.png" && pasted.value("start") == 35
                      && pasted.value("frames") == 30 && pasted.value("brightness") == 12,
                  "Paste did not select a new copy at the playhead with its trim and effects.");
            paste();
            check(editor.clips().size() == 4 && editor.selection().value("start") == 180
                      && editor.clips().at(1).toMap().value("start") == 90,
                  "Repeated paste overwrote a clip or did not find the next free space.");
            editor.undo();
            editor.select(pasted.value("id").toString());
            press(Qt::Key_Delete);
            check(editor.clips() == originalClips,
                  "Forward Delete did not remove only the pasted clip.");

            editor.seek(0);
            editor.addTitle();
            editor.editSelection(0, 0, 30, 3, 100, "Intro");
            const auto title = item(window, "titleField");
            title->forceActiveFocus();
            title->setProperty("cursorPosition", 2);
            press(Qt::Key_Backspace);
            press(Qt::Key_Delete);
            check(title->property("text") == "Iro" && editor.clips().size() == 3,
                  "Delete keys did not stay in the title field.");
            QTest::keySequence(window, QKeySequence::SelectAll);
            copy();
            press(Qt::Key_Right);
            paste();
            check(title->property("text") == "IroIro" && editor.clips().size() == 3,
                  "Copy and paste did not stay in the title field.");
            clickTimeline(10, 45); // Title track
            copy();
            editor.seek(65);
            paste();
            check(editor.clips().size() == 4 && editor.selection().value("text") == "Intro"
                      && editor.selection().value("start") == 65 && editor.selection().value("frames") == 30,
                  "Clicking the title did not return shortcut focus to the timeline.");

            const auto clips = editor.clips();
            editor.seek(0);
            click(window, "captionsPanel");
            if (!editor.whisperAvailable())
                check(item(window, "captionModelStatus")->property("text").toString().contains("whisper.cpp"),
                      "The panel should identify the missing transcription tool before asking for a model.");
            click(window, "addCaption");
            const auto first = editor.captions().first().toMap();
            auto line = item(window, "captionLine0");
            const auto point = line->mapToScene({2, line->height() / 2}).toPoint();
            QTest::mouseClick(window, Qt::LeftButton, {}, point);
            check(line->hasActiveFocus() && line->property("cursorPosition").toInt() == 0,
                  "One click at the start of a caption did not place the caret there.");
            press(Qt::Key_J);
            press(Qt::Key_Space);
            press(Qt::Key_Delete);
            check(line->property("text") == "j ew caption" && !editor.playing()
                      && item(window, "captionText")->property("text") == line->property("text")
                      && editor.captions().first().toMap() == first,
                  "Editing inline triggered a shortcut or lost the draft.");
            const auto list = item(window, "captionList");
            for (int row = 0; row < 6; ++row) {
                QTest::keyClick(window, Qt::Key_Return, Qt::ShiftModifier);
                press(Qt::Key_A);
            }
            check(line->property("text").toString().count('\n') == 6 && waitFor([&] {
                const auto caret = line->property("cursorRectangle").toRectF();
                const auto bottom = line->mapToItem(list, caret.bottomLeft()).y();
                return bottom >= caret.height() && bottom <= list->height();
            }, 1500), "Typing line breaks moved the cursor out of the caption list.");
            press(Qt::Key_Escape);
            check(line->property("text") == first.value("text") && !line->hasActiveFocus(),
                  "Escape did not discard the inline correction.");
            window->resize(1260, 1000); // Show both lines above the frame fields.
            QTest::qWait(70);
            click(window, "captionTime0");
            copy();
            editor.seek(80);
            paste();
            const auto cues = editor.captions();
            check(cues.size() == 2 && cues.last().toMap().value("id") != first.value("id")
                      && cues.last().toMap().value("text") == first.value("text")
                      && cues.last().toMap().value("start") == 80 && cues.last().toMap().value("end") == 140,
                  "The copied caption did not retain its content and duration.");
            click(window, "captionLine0");
            check(item(window, "captionLine0")->hasActiveFocus() && editor.position() == 0,
                  "Clicking an unselected line did not focus it and seek.");
            QTest::keySequence(window, QKeySequence::SelectAll);
            press(Qt::Key_H);
            press(Qt::Key_I);
            press(Qt::Key_Return);
            auto corrected = first;
            corrected["text"] = "hi";
            check(editor.captions().first().toMap() == corrected && editor.captions().last() == cues.last(),
                  "Return did not correct just the clicked caption.");
            editor.undo();
            check(editor.captions() == cues, "One undo did not restore the caption and its timing.");
            QTest::qWait(70);
            click(window, "captionLine0");
            QTest::keySequence(window, QKeySequence::SelectAll);
            press(Qt::Key_H);
            press(Qt::Key_I);
            click(window, "captionLine1");
            check(editor.captions().first().toMap() == corrected && item(window, "captionLine1")->hasActiveFocus()
                      && item(window, "captionText")->property("text") == cues.last().toMap()["text"],
                  "Switching lines lost the correction or the next cursor.");
            press(Qt::Key_Escape);
            editor.undo();
            click(window, "captionTime1");
            check(editor.position() == 80 && window->property("selectedCaption") == cues.last().toMap()["id"],
                  "Clicking a timestamp did not select the whole caption.");
            press(Qt::Key_Backspace);
            check(editor.captions().size() == 1 && editor.captions().first().toMap() == first
                      && editor.clips() == clips, "Deleting a pasted caption affected other items.");
            clickTimeline(12, 45); // Caption row
            auto captionText = item(window, "captionText");
            captionText->forceActiveFocus();
            QTest::keySequence(window, QKeySequence::SelectAll);
            press(Qt::Key_Backspace);
            check(captionText->property("text").toString().isEmpty() && editor.captions().size() == 1,
                  "Backspace removed the cue instead of its selected text.");
            clickTimeline(12, 45);
            press(Qt::Key_Delete);
            check(editor.captions().isEmpty() && editor.clips() == clips, "Caption row did not receive Delete.");

            editor.newProject();
            auto files = new QMimeData;
            files->setUrls({url("red.png"), url("blue.png"), url("red.png"),
                            QUrl("https://example.invalid/remote.png")});
            QGuiApplication::clipboard()->setMimeData(files);
            paste();
            check(editor.media().size() == 2 && editor.clips().isEmpty() && editor.status().isEmpty(),
                  "File paste did not import just the distinct local files into Media.");
            QTest::qWait(70);
            click(window, "assetDrag0");
            press(Qt::Key_Down);
            copy();
            clickTimeline(10, 12); // Ruler
            paste();
            check(editor.clips().size() == 1 && editor.selection().value("name") == "blue.png",
                  "Copying from Media did not paste the selected asset onto the timeline.");
            QTest::qWait(70);
            click(window, "assetDrag1");
            press(Qt::Key_Backspace);
            check(editor.media().size() == 2 && editor.clips().size() == 1,
                  "Removing in-use media damaged the timeline.");
            click(window, "assetDrag0");
            press(Qt::Key_Delete);
            check(editor.media().size() == 1 && editor.media().first().toMap().value("name") == "blue.png"
                      && editor.clips().size() == 1 && editor.clips().first().toMap().value("name") == "blue.png"
                      && QFile::exists(dir.filePath("red.png")),
                  "Deleting unused media did not preserve file and timeline references.");
            editor.undo();
            check(editor.media().size() == 2 && editor.clips().size() == 1
                      && editor.clips().first().toMap().value("name") == "blue.png",
                  "Undo did not restore the Media bin and its clip references.");
            editor.redo();
            paste();
            check(editor.clips().size() == 2 && editor.selection().value("name") == "blue.png",
                  "Media clipboard used a stale bin index after deletion.");
            check(editor.saveProject(url("paste.cutkind")) && editor.openProject(url("paste.cutkind"))
                      && editor.clips().size() == 2 && editor.media().size() == 1
                      && editor.clips().last().toMap().value("name") == "blue.png",
                  "Reopening the project lost the pasted media references.");
            check(editor.addVideoTrack(), "Could not create a video track.");
            const auto videoTrack = editor.tracks().at(1).toMap().value("id").toInt();
            check(editor.placeAsset(0, 0, videoTrack), "Could not populate the video track.");
            copy();
            paste();
            check(editor.selection().value("track") == videoTrack && editor.selection().value("start") == 90,
                  "Paste on an added track did not keep the source track.");
            editor.newProject();
            paste();
            check(editor.clips().size() == 1 && editor.media().size() == 1
                      && editor.selection().value("name") == "blue.png"
                      && editor.selection().value("track") == cutkind::Track::Video,
                  "Paste did not resolve the source and compatible track in a fresh project.");
            editor.undo();
            check(editor.clips().isEmpty() && editor.media().isEmpty(), "Paste was not one undoable edit.");
            for (int i = 0; i < 6; ++i)
                paste();
            const auto scroller = item(window, "timelineScroller");
            const auto head = item(window, "timelinePlayhead")->x() - scroller->property("contentX").toReal();
            check(editor.clips().size() == 6 && head >= 0 && head < scroller->width(),
                  "Pasting beyond the visible timeline left the new clip out of view.");
            return 0;
        }
        if (mode == "transport-shortcuts") {
            const auto press = [&](Qt::Key key) { QTest::keyClick(window, key); };
            const auto playhead = item(window, "timelinePlayhead");
            const auto monitor = item(window, "monitorImage");
            const auto checkFrame = [&](int frame) {
                check(editor.position() == frame, "The editor did not reach the expected frame.");
                check(qAbs(playhead->x() - frame * 3.4) < 0.01, "The timeline playhead is out of sync.");
                const auto image = window->grabWindow();
                const auto center = monitor->mapToScene({monitor->width() / 2, monitor->height() / 2});
                const auto point = (center * image.devicePixelRatio()).toPoint();
                check(image.rect().contains(point), "The monitor could not be captured.");
                const auto pixel = image.pixelColor(point);
                check(frame < 90 ? pixel.red() > 200 && pixel.blue() < 50
                                 : pixel.blue() > 200 && pixel.red() < 50,
                      "The monitor does not show the playhead frame.");
            };
            auto overlay = named(window, "shortcutOverlay");
            const auto overlayVisible = [&] { return overlay->property("visible").toBool(); };
            editor.seek(89);
            QTest::keyClick(window, Qt::Key_Question, Qt::ShiftModifier);
            check(overlayVisible(), "Question mark did not open the shortcut overlay.");
            press(Qt::Key_Right);
            check(editor.position() == 89, "Transport ran behind the shortcut overlay.");
            press(Qt::Key_Escape);
            check(!overlayVisible(), "Escape did not close the shortcut overlay.");

            const auto saveHint = item(window, "saveProject")->property("shortcutHint").toString();
            const auto saveKeys = QKeySequence(QKeySequence::Save).toString(QKeySequence::NativeText);
            check(!saveKeys.isEmpty() && saveHint.contains(saveKeys), "Save tooltip did not show the native shortcut.");
            const auto redoHint = item(window, "redo")->property("shortcutHint").toString();
            for (const auto &binding : QKeySequence::keyBindings(QKeySequence::Redo))
                check(redoHint.contains(binding.toString(QKeySequence::NativeText)),
                      "Redo tooltip did not show every native shortcut.");
            check(item(window, "play")->property("shortcutHint").toString().contains("Space"),
                  "Playback tooltip did not show its shortcut.");

            press(Qt::Key_Right);
            checkFrame(90);
            press(Qt::Key_Left);
            checkFrame(89);

            editor.seek(0);
            press(Qt::Key_Left);
            check(editor.position() == 0, "Left moved before the first frame.");
            editor.seek(179);
            press(Qt::Key_Right);
            check(editor.position() == 179, "Right moved past the last frame.");

            editor.seek(120);
            press(Qt::Key_J);
            check(waitFor([&] { return editor.position() < 120; }, 1500),
                  "J did not play in reverse.");
            press(Qt::Key_K);
            const auto paused = editor.position();
            QTest::qWait(150);
            check(!editor.playing(), "K did not pause reverse playback.");
            checkFrame(paused);
            press(Qt::Key_K);
            check(!editor.playing() && editor.position() == paused, "K started playback from pause.");

            press(Qt::Key_L);
            check(waitFor([&] { return editor.position() > paused; }, 1500),
                  "L did not play forward.");
            press(Qt::Key_K);
            const auto forwardPaused = editor.position();
            QTest::qWait(150);
            check(!editor.playing(), "K did not pause forward playback.");
            checkFrame(forwardPaused);

            editor.seek(3);
            press(Qt::Key_J);
            check(waitFor([&] { return !editor.playing() && editor.position() == 0; }, 1500),
                  "Reverse playback did not stop on the first frame.");
            checkFrame(0);

            editor.seek(20);
            editor.addTitle();
            const auto title = item(window, "titleField");
            title->forceActiveFocus();
            check(title->hasActiveFocus(), "The title field did not acquire focus.");
            title->setProperty("text", "");
            for (const auto key : {Qt::Key_J, Qt::Key_K, Qt::Key_L}) {
                press(key);
                check(editor.position() == 20 && !editor.playing(), "Transport ran while editing text.");
            }
            check(title->property("text").toString() == "jkl", "Transport keys did not reach the title field.");
            press(Qt::Key_Left);
            check(editor.position() == 20 && title->property("cursorPosition").toInt() == 2,
                  "Left did not move the text cursor without seeking.");
            press(Qt::Key_Right);
            check(editor.position() == 20 && title->property("cursorPosition").toInt() == 3,
                  "Right did not move the text cursor without seeking.");
            QTest::keyClick(window, Qt::Key_Question, Qt::ShiftModifier);
            check(!overlayVisible() && title->property("text").toString() == "jkl?",
                  "Question mark did not reach the title field.");
            return 0;
        }
        const auto trackPoint = [&](int frame, int track) {
            const auto scroller = item(window, "timelineScroller");
            const auto timeline = item(window, "timeline");
            const auto x = frame * timeline->property("pixels").toReal() - scroller->property("contentX").toReal();
            auto header = item(window, "trackHeader" + QString::number(track));
            const auto y = header->mapToItem(scroller, {0, header->height() / 2}).y();
            check(y > timeline->property("rulerHeight").toReal() && y < scroller->height(),
                  "Target track is outside the timeline viewport.");
            return scroller->mapToScene({x, y}).toPoint();
        };
        if (mode == "clip-menu") {
            QFile fixture(dir.filePath("clip-menu.json"));
            check(fixture.open(QIODevice::ReadOnly), "Missing clip menu fixture.");
            const auto data = QJsonDocument::fromJson(fixture.readAll()).object();
            const int cut = data["cut"].toInt();
            const auto openMenu = [&](int frame, int track) {
                QTest::qWait(80);
                QTest::mouseClick(window, Qt::RightButton, {}, trackPoint(frame, track));
                QTest::qWait(100);
                check(item(window, "contextSplit")->isVisible(), "Missing the timeline context menu.");
            };
            editor.importMedia({url("with-audio.mp4"), url("bed.wav")});
            editor.appendAsset(0);
            check(editor.duration() == data["frames"].toInt(), "Wrong test video duration.");
            openMenu(cut, 1);
            click(window, "contextAudio");
            check(editor.selection()["kind"] == "Audio" && editor.clips().size() == 2,
                  "Showing existing sound duplicated it.");
            editor.remove();
            editor.appendAsset(1);
            openMenu(cut, 1);
            click(window, "contextAudio");
            check(editor.selection()["track"] == 4 && editor.selection()["frames"] == data["frames"].toInt()
                  && editor.clips().size() == 3, "Extraction did not find an empty audio track.");
            editor.undo();
            check(editor.clips().size() == 2 && editor.tracks().size() == 4, "Undo left a partial extraction.");
            editor.redo();
            openMenu(cut, 1);
            click(window, "contextSplit");
            check(editor.selection()["start"] == cut && editor.selection()["frames"] == data["tail"].toInt()
                  && editor.clips().size() == 4, "Split used the wrong clip or position.");
            openMenu(cut + 6, 1);
            check(window->grabWindow().save(dir.filePath("clip-menu.png")), "Missing clip menu screenshot.");
            click(window, "contextTransition");
            click(window, "pick_" + data["transition"].toString());
            check(editor.selection()["start"] == data["incomingStart"].toInt()
                  && editor.selection()["crossfade"] == data["overlap"].toInt(), "Wrong transition timing.");
            openMenu(cut, 0);
            check(!item(window, "contextAudio")->isVisible(), "Extraction appeared on an audio track.");
            const auto duplicate = item(window, "contextDuplicate");
            const auto split = item(window, "contextSplit");
            const auto center = [](QQuickItem *row) { return row->mapToScene(row->boundingRect().center()).toPoint(); };
            const auto hover = [&](QQuickItem *row) {
                QTest::mouseMove(window, center(row));
                check(waitFor([&] { return row->property("highlighted").toBool(); }, 1000), "Menu hover missed the target.");
                checkHighlightedMenuRow(window, row);
            };
            hover(duplicate);
            const auto menu = duplicate->parentItem()->parentItem();
            const auto bounds = menu->mapRectToScene(menu->boundingRect());
            const auto image = window->grabWindow();
            const auto scale = image.devicePixelRatio();
            check(image.copy(QRectF(bounds.topLeft() * scale, bounds.size() * scale).toRect()).save(dir.filePath("clip-highlight.png")),
                  "Missing highlighted menu screenshot.");
            QTest::keyClick(window, Qt::Key_Up);
            checkHighlightedMenuRow(window, split);
            QTest::mousePress(window, Qt::LeftButton, {}, center(split));
            checkHighlightedMenuRow(window, split);
            QTest::mouseRelease(window, Qt::LeftButton, {}, center(split));
            QTest::qWait(70);
            openMenu(cut + 6, 0);
            hover(item(window, "contextTransition"));
            click(window, "contextTransition");
            hover(item(window, "contextJoin_equalPower"));
            click(window, "contextJoin_equalPower");
            check(editor.selection()["mixStyle"] == "equalPower", "Audio menu did not apply the join.");
            // Combined projects predate automatic separation. Only sound settings
            // belong on the new track, even when the picture has been reframed.
            cutkind::Project legacy;
            legacy.assets = {{dir.filePath("with-audio.mp4"), cutkind::Kind::Video, 60}};
            cutkind::Clip original{cutkind::newId(), 0, 1, 6, 3, 48, 72};
            original.effects.fill = true;
            original.effects.soundIn = 4;
            original.effects.stack = {{"mono", 100}, {"echo", 30}};
            legacy.clips = {original};
            QString error;
            const auto path = url("combined-menu.cutkind");
            check(legacy.save(path.toLocalFile(), error) && editor.openProject(path), "Invalid combined clip.");
            openMenu(18, 1);
            click(window, "contextAudio");
            const auto audio = editor.selection();
            check(audio["kind"] == "Audio" && audio["volume"] == 72 && audio["audioIn"] == 4
                      && audio["in"] == 3 && audio["start"] == 6 && audio["frames"] == 48
                      && audio["stack"].toList().value(0).toMap()["id"] == "echo",
                  "Extraction lost trim, volume, fade or sound effects.");
            editor.select(original.id);
            check(editor.selection()["supportsAudio"] == false && editor.selection()["fill"] == true
                      && editor.selection()["stack"].toList().value(0).toMap()["id"] == "mono",
                  "Extraction changed the picture or left embedded sound playing.");
            const auto separated = url("extracted-menu.cutkind");
            check(editor.saveProject(separated) && editor.openProject(separated) && editor.clips().size() == 2,
                  "Could not reopen extracted audio.");
            editor.discardRecovery();
            QTextStream(stdout) << "Clip context menu, stream routing, undo and joins passed." << Qt::endl;
            return 0;
        }
        if (mode == "track-visibility") {
            editor.importMedia({url("with-audio.mp4")});
            editor.appendAsset(0);
            editor.seek(12);
            const auto clips = editor.clips();
            const auto monitor = item(window, "monitorImage");
            const auto center = [&] {
                const auto image = window->grabWindow();
                const auto point = monitor->mapToScene({monitor->width() / 2, monitor->height() / 2});
                return image.pixelColor((point * image.devicePixelRatio()).toPoint());
            };
            const auto toggle = [&](int id) { click(window, "trackVisibility" + QString::number(id)); };
            QTest::qWait(80);
            check(clips.size() == 2 && center().red() > 220, "Missing picture or separated audio.");
            toggle(cutkind::Track::Video);
            check(center().red() < 20 && !editor.selection()["trackVisible"].toBool()
                      && editor.position() == 12 && editor.clips() == clips,
                  "Hiding V1 failed to refresh the monitor or changed the edit.");
            editor.undo();
            QTest::qWait(80);
            check(center().red() > 220, "Undo did not show V1 again.");
            editor.redo();
            toggle(cutkind::Track::Audio);
            check(!editor.tracks().last().toMap()["visible"].toBool()
                      && item(window, "trackVisibility0")->property("toolIcon") == "speakerOff",
                  "A1 did not mute independently.");
            check(window->grabWindow().save(dir.filePath("track-visibility.png")), "Missing visibility screenshot.");
            toggle(cutkind::Track::Video);
            check(center().red() > 220 && editor.clips() == clips, "Showing V1 changed the original clips.");
            check(!editor.addCaption().isEmpty(), "Could not add a caption.");
            QTest::qWait(80);
            toggle(cutkind::Track::Titles);
            check(editor.captionsVisible(), "Hiding titles also hid captions.");
            click(window, "captionVisibility");
            check(!editor.captionsVisible() && !item(window, "burnCaptions")->property("checked").toBool(),
                  "The captions header and inspector disagreed.");
            check(editor.addVideoTrack(), "Could not add V3.");
            const auto v3 = editor.tracks().at(1).toMap()["id"].toInt();
            toggle(v3);
            const auto tracks = editor.tracks();
            check(!tracks[0].toMap()["visible"].toBool() && !tracks[1].toMap()["visible"].toBool()
                      && tracks[2].toMap()["visible"].toBool() && !tracks.last().toMap()["visible"].toBool(),
                  "Track visibility did not follow the track IDs.");
            cutkind::Editor restored(dir.filePath("application-state/recovery.cutkind"),
                                     std::make_shared<cutkind::Images>());
            restored.recover();
            check(restored.tracks() == tracks && !restored.captionsVisible(), "Recovery lost track visibility.");
            const auto saved = url("visibility.cutkind");
            check(editor.saveProject(saved) && editor.openProject(saved) && editor.tracks() == tracks
                      && !editor.captionsVisible() && editor.clips() == clips, "Reopen changed track visibility.");
            return 0;
        }
        if (mode == "media-drag" || mode == "split-audio") {
            const auto source = [&](int index) {
                auto area = item(window, "assetDrag" + QString::number(index));
                return area->mapToScene({area->width() / 2, area->height() / 2}).toPoint();
            };
            const auto scroller = item(window, "timelineScroller");
            const auto &at = trackPoint;
            const auto beginDrag = [&](int index, QPoint destination) {
                const auto origin = source(index);
                QTest::mousePress(window, Qt::LeftButton, {}, origin);
                QTest::mouseMove(window, origin + QPoint(23, 0), 25);
                QTest::mouseMove(window, destination, 25);
                QTest::qWait(60);
            };
            const auto finishDrag = [&](QPoint destination) {
                QTest::mouseRelease(window, Qt::LeftButton, {}, destination);
                QTest::qWait(70);
            };
            const auto clipMatches = [&](int track, int frame, const QString &kind) {
                const auto selected = editor.selection();
                return selected.value("track").toInt() == track && selected.value("start").toInt() == frame
                    && selected.value("kind").toString() == kind;
            };

            const auto ghost = item(window, "assetDropPreview");
            if (mode == "split-audio") {
                window->setProperty("dialogSelections", QVariantMap{
                    {"importDialog", QVariantList{url("with-audio.mp4"), url("with-audio.mp4")}}});
                click(window, "importMedia");
                check(editor.media().size() == 1 && editor.media().first().toMap()["hasEmbeddedAudio"] == true
                          && editor.clips().isEmpty(), "Import lost embedded audio or duplicated the source.");
                beginDrag(0, at(24, 2));
                check(ghost->isVisible() && item(window, "audioDropPreview")->isVisible(),
                      "Drag preview did not show both streams.");
                finishDrag(at(24, 2));
                const auto pair = editor.clips();
                check(pair.size() == 2 && clipMatches(2, 24, "Video")
                          && pair[1].toMap()["track"] == 0 && pair[1].toMap()["kind"] == "Audio"
                          && pair[1].toMap()["start"] == 24 && pair[1].toMap()["frames"] == pair[0].toMap()["frames"]
                          && !item(window, "volumeField")->isVisible(), "Drag did not separate the two streams.");
                click(window, "assetAction0");
                check(editor.clips().size() == 4 && editor.tracks().size() == 5 && clipMatches(1, 0, "Video")
                          && editor.clips().last().toMap()["track"] == 4 && editor.clips().last().toMap()["start"] == 0,
                      "Append did not use a new audio track when A1 was busy.");
                editor.undo();
                check(editor.clips() == pair && editor.tracks().size() == 4, "Undo left a partial insertion.");
                editor.redo();
                check(editor.clips().size() == 4 && editor.tracks().size() == 5, "Redo lost the new audio track.");
                editor.undo();
                editor.undo();
                QTest::qWait(70);
                beginDrag(0, at(12, 0));
                finishDrag(at(12, 0));
                check(editor.clips().size() == 1 && clipMatches(0, 12, "Audio")
                          && item(window, "volumeField")->isVisible(), "Audio-only drop failed.");
                editor.undo();
                click(window, "assetAction0");
                const auto clips = editor.clips();
                check(clips.size() == 2 && editor.duration() == 60 && clipMatches(1, 0, "Video"),
                      "Append did not create a synchronized pair.");
                check(window->grabWindow().save(dir.filePath("split-audio.png")), "Missing separated clips screenshot.");
                editor.relink(0, url("clip-a.mp4"));
                check(editor.clips() == clips && editor.status().contains("sound"), "Relink lost the audio source.");
                editor.recover();
                const auto saved = url("split.cutkind");
                check(editor.clips() == clips && editor.saveProject(saved) && editor.openProject(saved)
                          && editor.clips() == clips, "Recovery or save/reopen lost the separate streams.");
                if (QGuiApplication::platformName() == "offscreen") {
                    editor.copySelection(0, {});
                    editor.paste();
                    check(editor.clips().size() == 4 && clipMatches(1, 60, "Video"), "Media paste lost a stream.");
                    editor.undo();
                    for (const auto &entry : clips) {
                        const auto part = entry.toMap();
                        editor.select(part["id"].toString());
                        editor.copySelection(-1, {});
                        editor.paste();
                        check(editor.clips().size() == 3 && clipMatches(part["track"].toInt(), 60, part["kind"].toString()),
                              "Timeline paste did not preserve the individual stream.");
                        editor.undo();
                    }
                }
                QFile fixture(dir.filePath("volume-line.json"));
                check(fixture.open(QIODevice::ReadOnly), "Missing volume fixture.");
                const auto data = QJsonDocument::fromJson(fixture.readAll()).object();
                const auto audio = clips[1].toMap();
                const auto lineName = "volumeLine-" + audio["id"].toString();
                check(data["fps"].toInt() == cutkind::fps && editor.duration() == data["frames"].toInt()
                          && audio["volume"] == data["initial"].toInt(), "Unexpected audio fixture.");
                const auto before = editor.position();
                for (const QJsonValue v : data["drags"].toArray()) {
                    QTest::qWait(60);
                    auto line = item(window, lineName);
                    const auto point = line->mapToScene({line->width() / 2, line->height() / 2}).toPoint();
                    const auto delta = QPoint(8, v["dy"].toInt());
                    const auto old = editor.clips();
                    QTest::mouseMove(window, point);
                    QTest::mousePress(window, Qt::LeftButton, {}, point);
                    QTest::mouseMove(window, point + delta / 2, 20);
                    QTest::mouseMove(window, point + delta, 20);
                    check(editor.clips() == old, "Volume drag committed before release.");
                    QTest::mouseRelease(window, Qt::LeftButton, {}, point + delta);
                    QTest::qWait(60);
                    auto changed = audio;
                    changed["volume"] = v["volume"].toInt();
                    check(editor.clips() == QVariantList{clips.first(), changed} && editor.position() == before
                              && item(window, "volumeField")->property("value") == changed["volume"],
                          "Line did not adjust only this clip's volume or update the inspector.");
                    editor.undo();
                    check(editor.clips() == old, "One undo did not restore the volume.");
                    editor.redo();
                    check(editor.clips().last() == changed, "Redo did not restore the adjusted volume.");
                }
                editor.select(audio["id"].toString());
                check(editor.saveProject(saved), "Could not save the dragged volume.");
                auto volume = item(window, "volumeField");
                volume->setProperty("value", 200);
                check(QMetaObject::invokeMethod(volume, "increase") && volume->property("value") == 201,
                      "The Inspector plus button stopped at 200%.");
                volume->setProperty("value", 400);
                click(window, "applyClip");
                check(editor.selection()["volume"] == 400, "Could not apply 400% in the Inspector.");
                editor.relink(0, url("volume-source.mp4"));
                const auto boosted = url("volume.cutkind");
                check(editor.saveProject(boosted) && editor.openProject(boosted)
                          && editor.clips().last().toMap()["volume"] == 400, "Reopening lost clip gain.");
                editor.exportVideo(folder, "volume.mp4");
                check(waitFor([&] { return !editor.exporting(); }, 30000) && editor.status().contains("Exported"),
                      "Failed to export 400% clip volume.");
                check(editor.openProject(saved), "Could not restore the split project.");
                editor.select(audio["id"].toString());
                editor.trimClip(audio["id"].toString(), -30, false, 0);
                check(editor.clips().first() == clips.first() && editor.selection()["frames"] == 30,
                      "Trimming audio changed the picture.");
                check(editor.saveProject(saved) && editor.openProject(saved), "Could not reopen the independent trim.");
                editor.exportVideo(folder, "split.mp4");
                check(waitFor([&] { return !editor.exporting(); }, 30000) && editor.status().contains("Exported"),
                      "Failed to export separate video and audio.");
                cutkind::Project project;
                QString error;
                std::atomic_bool cancel = false;
                check(cutkind::Project::load(saved.toLocalFile(), project, error)
                          && cutkind::Engine(project, false).exportSpeechWav(dir.filePath("split.wav"), cancel, error),
                      "Failed to render the separated audio for captions.");
                cutkind::Project legacy;
                legacy.assets = {{dir.filePath("with-audio.mp4"), cutkind::Kind::Video, 60}};
                legacy.clips = {{cutkind::newId(), 0, cutkind::Track::Video, 0, 0, 60}};
                const auto old = url("legacy.cutkind");
                check(legacy.save(old.toLocalFile(), error) && editor.openProject(old)
                          && editor.clips().size() == 1 && editor.clips().first().toMap()["supportsAudio"] == true,
                      "An older combined clip lost its audio.");
                const auto combined = editor.clips().first();
                QTest::qWait(70);
                beginDrag(0, at(60, 1));
                check(item(window, "audioDropPreview")->isVisible(), "An older project's video missed the audio preview.");
                finishDrag(at(60, 1));
                check(editor.clips().size() == 3 && editor.clips().first() == combined
                          && editor.clips().last().toMap()["kind"] == "Audio",
                      "Dragging an older source required reimport or altered its original clip.");
                editor.undo();
                editor.importMedia({url("with-audio.mp4"), url("cover.m4a")});
                editor.appendAsset(0);
                check(editor.media().size() == 2 && editor.media().last().toMap()["kind"] == "Audio"
                          && editor.clips().size() == 3 && editor.clips().first() == combined,
                      "Reimport changed an old clip, missed audio, or treated album art as video.");
                editor.discardRecovery();
                QTextStream(stdout) << "Separate video and audio import, editing, recovery and export passed." << Qt::endl;
                return 0;
            }
            editor.importMedia({url("clip-a.mp4"), url("bed.wav"), url("still.png")});
            check(editor.media().size() == 3, "Timeline drag fixtures did not import.");
            QTest::qWait(70);
            beginDrag(0, at(24, 2));
            check(ghost->isVisible() && ghost->property("valid").toBool() && editor.clips().isEmpty(),
                  "Dragging video did not preview a valid insertion without editing the project.");
            check(window->grabWindow().save(dir.filePath("media-drag-preview.png")), "Missing media drag screenshot.");
            finishDrag(at(24, 2));
            check(editor.clips().size() == 1 && clipMatches(2, 24, "Video")
                      && editor.position() == 24 && editor.media().size() == 3 && !ghost->isVisible(),
                  "Video did not drop on V2 at the indicated frame.");

            beginDrag(1, at(23, 1));
            check(ghost->isVisible() && !ghost->property("valid").toBool(),
                  "The preview did not flag audio on a video track.");
            finishDrag(at(23, 1));
            check(editor.clips().size() == 1, "An incompatible drop added a clip.");

            beginDrag(2, at(30, 2));
            check(ghost->isVisible() && !ghost->property("valid").toBool(), "The preview did not flag an overlap.");
            finishDrag(at(30, 2));
            check(editor.clips().size() == 1, "A drop overlapped an existing clip on its track.");

            beginDrag(2, at(23, 1));
            check(ghost->isVisible() && ghost->property("valid").toBool(), "The still drop preview was missing.");
            finishDrag(at(23, 1));
            check(editor.clips().size() == 2 && clipMatches(1, 24, "Image")
                      && editor.selection().value("frames").toInt() == 90,
                  "The still did not snap to the video and keep its default duration.");
            beginDrag(1, at(36, 0));
            finishDrag(at(36, 0));
            check(editor.clips().size() == 3 && clipMatches(0, 36, "Audio"), "The audio did not drop on A1.");

            editor.undo();
            check(editor.clips().size() == 2 && editor.media().size() == 3, "Undo did not remove only the dropped clip.");
            editor.redo();
            check(editor.clips().size() == 3, "Redo did not restore the dropped clip.");

            beginDrag(2, at(260, 1));
            finishDrag(at(260, 1));
            check(clipMatches(1, 260, "Image"), "The still did not extend the timeline.");
            check(!editor.addCaption().isEmpty(), "Could not add a caption row to the drag fixture.");
            scroller->setProperty("contentX", 121);
            QTest::qWait(80);
            check(scroller->property("contentX").toReal() == 121, "Could not scroll the drag fixture.");
            beginDrag(0, at(168, 2));
            finishDrag(at(168, 2));
            check(clipMatches(2, 168, "Video"), "The drop ignored scroll position or the caption row.");

            const auto original = editor.clips();
            editor.select({});
            click(window, "addTrack");
            check(window->grabWindow().save(dir.filePath("track-menu.png")), "Missing track menu screenshot.");
            click(window, "addVideoTrack");
            const auto withVideo = editor.tracks();
            check(withVideo.size() == 5 && withVideo[1].toMap().value("number") == 3
                      && withVideo[1].toMap().value("kind") == "Video" && editor.clips() == original,
                  "Adding V3 changed the existing clips or placed it below V2.");
            const int v3 = withVideo[1].toMap().value("id").toInt();
            beginDrag(0, at(168, v3));
            finishDrag(at(168, v3));
            check(clipMatches(v3, 168, "Video"), "Overlapping video did not drop on V3.");
            check(!editor.assetPlacement(2, 168, v3, 0).value("valid").toBool()
                      && !editor.assetPlacement(1, 90, v3, 0).value("valid").toBool(),
                  "V3 accepted an overlap or an audio asset.");

            click(window, "addTrack");
            click(window, "addAudioTrack");
            const auto withAudio = editor.tracks();
            check(withAudio.size() == 6 && withAudio.last().toMap().value("kind") == "Audio"
                      && withAudio.last().toMap().value("number") == 2, "A2 was not added below A1.");
            const int a2 = withAudio.last().toMap().value("id").toInt();
            editor.undo();
            check(editor.tracks() == withVideo && !editor.placeAsset(1, 60, a2), "Undo left a usable A2.");
            editor.redo();
            check(editor.tracks() == withAudio, "Redo did not restore A2.");
            click(window, "addTrack");
            click(window, "addAudioTrack");
            const int a3 = editor.tracks().last().toMap().value("id").toInt();
            check(scroller->property("contentY").toReal() > 0, "New audio tracks were not scrolled into view.");
            beginDrag(1, at(60, a2));
            finishDrag(at(60, a2));
            check(clipMatches(a2, 60, "Audio") && editor.framingAtPlayhead().isEmpty(),
                  "The scrolled A2 drop or audio effects validation failed.");
            QTest::mousePress(window, Qt::LeftButton, {}, at(70, a2));
            QTest::mouseMove(window, at(70, a3), 30);
            finishDrag(at(70, a3));
            check(clipMatches(a3, 60, "Audio"), "Could not move audio between added tracks.");
            QTest::mouseClick(window, Qt::LeftButton, {}, scroller->mapToScene({80 * 3.4 - 121, 10}).toPoint());
            check(editor.position() == 80, "The pinned ruler did not scrub after vertical scrolling.");
            check(window->grabWindow().save(dir.filePath("audio-tracks.png")), "Missing audio tracks screenshot.");
            click(window, "addTrack");
            click(window, "addVideoTrack");
            const auto tracks = editor.tracks();
            const auto clips = editor.clips();
            check(tracks.size() == 8 && tracks[1].toMap().value("number") == 4
                      && scroller->property("contentY").toReal() == 0, "V4 was not revealed at the top.");
            check(window->grabWindow().save(dir.filePath("video-tracks.png")), "Missing video tracks screenshot.");
            {
                cutkind::Editor restored(dir.filePath("application-state/recovery.cutkind"),
                                         std::make_shared<cutkind::Images>());
                restored.recover();
                check(restored.tracks() == tracks && restored.clips() == clips, "Recovery lost the track layout.");
            }
            const auto saved = url("tracks.cutkind");
            check(editor.saveProject(saved), "Could not save added tracks.");
            editor.newProject();
            check(editor.tracks().size() == 4 && editor.openProject(saved)
                      && editor.tracks() == tracks && editor.clips() == clips && editor.captions().size() == 1,
                  "Save and reopen lost empty tracks, clip placement, or the caption row.");
            click(window, "assetAction1");
            check(clipMatches(cutkind::Track::Audio, 96, "Audio"), "Append stopped targeting A1.");
            at(100, cutkind::Track::Audio);
            editor.discardRecovery();
            QTextStream(stdout) << "Media drag, snapping, track insertion, scrolling, undo/redo, recovery and reopen passed." << Qt::endl;
            return 0;
        }
        if (mode == "file-drop") {
            const auto dropArea = item(window, "mediaDropArea");
            const QPoint point(window->width() / 2, window->height() / 3);
            // Use the event constructors available with Qt 6.5.
            QT_WARNING_PUSH
            QT_WARNING_DISABLE_DEPRECATED
            QMimeData remote;
            remote.setUrls({QUrl("https://example.invalid/video.mp4")});
            QDragEnterEvent remoteEnter(point, Qt::CopyAction, &remote, Qt::LeftButton, {});
            QCoreApplication::sendEvent(window, &remoteEnter);
            check(!remoteEnter.isAccepted() && !dropArea->property("containsDrag").toBool(),
                  "The media drop area accepted a remote URL.");
            QDragLeaveEvent remoteLeave;
            QCoreApplication::sendEvent(window, &remoteLeave);

            const QString stillName = QStringLiteral("still photo.png");
            check(QFile::copy(dir.filePath("still.png"), dir.filePath(stillName)), "Could not copy the still fixture.");
            QMimeData media;
            media.setUrls({url("clip-a.mp4"), url("bed.wav"), url(stillName), url("clip-a.mp4"),
                           QUrl("https://example.invalid/video.mp4")});
            const auto actions = Qt::CopyAction | Qt::MoveAction;
            QDragEnterEvent firstEnter(point, actions, &media, Qt::LeftButton, Qt::ShiftModifier);
            QCoreApplication::sendEvent(window, &firstEnter);
            check(firstEnter.isAccepted() && dropArea->property("containsDrag").toBool(),
                  "A file drag over the preview did not activate the media drop area.");
            QDragLeaveEvent leave;
            QCoreApplication::sendEvent(window, &leave);
            check(!dropArea->property("containsDrag").toBool() && editor.media().isEmpty(),
                  "Leaving the drop area did not clear the hover state.");

            const auto dragFiles = [&](QMimeData &files, QPoint destination) {
                QDragEnterEvent enter(point, actions, &files, Qt::LeftButton, Qt::ShiftModifier);
                QCoreApplication::sendEvent(window, &enter);
                QDragMoveEvent move(destination, actions, &files, Qt::LeftButton, Qt::ShiftModifier);
                QCoreApplication::sendEvent(window, &move);
            };
            const auto dropFiles = [&](QMimeData &files, QPoint destination, bool valid = true) {
                dragFiles(files, destination);
                QDropEvent drop(destination, actions, &files, Qt::LeftButton, Qt::ShiftModifier);
                QCoreApplication::sendEvent(window, &drop);
                check(valid ? drop.isAccepted() && drop.dropAction() == Qt::CopyAction : !drop.isAccepted(),
                      "Unexpected file drop action.");
                QCoreApplication::processEvents();
            };
            QT_WARNING_POP
            dropFiles(media, point);
            const auto assets = editor.media();
            check(assets.size() == 3 && assets[0].toMap().value("kind") == "Video"
                      && assets[1].toMap().value("kind") == "Audio"
                      && assets[2].toMap().value("name") == stillName && assets[2].toMap().value("kind") == "Image"
                      && editor.status().isEmpty() && editor.clips().isEmpty(),
                  "File drop did not import exactly the local media into the bin.");
            check(!dropArea->property("containsDrag").toBool(), "The drop target stayed highlighted after the drop.");
            editor.undo();
            check(editor.media().isEmpty(), "The file drop was not a single undoable import.");
            QMimeData video;
            video.setUrls({url("with-audio.mp4")});
            dragFiles(video, trackPoint(24, 1));
            check(item(window, "assetDropPreview")->isVisible() && item(window, "audioDropPreview")->isVisible()
                      && editor.media().isEmpty() && editor.clips().isEmpty(),
                  "A file drag onto a video track did not preview both streams before import.");
            QDragLeaveEvent cancel;
            QCoreApplication::sendEvent(window, &cancel);
            check(!item(window, "audioDropPreview")->isVisible() && editor.media().isEmpty() && editor.clips().isEmpty(),
                  "Cancelling a file drag left clips or a preview.");
            dropFiles(video, trackPoint(24, 1));
            const auto pair = editor.clips();
            check(editor.media().size() == 1 && pair.size() == 2 && pair[0].toMap()["track"] == 1
                      && pair[0].toMap()["supportsAudio"] == false && pair[1].toMap()["track"] == 0
                      && pair[1].toMap()["kind"] == "Audio" && pair[0].toMap()["start"] == 24
                      && pair[1].toMap()["start"] == 24 && pair[0].toMap()["frames"] == pair[1].toMap()["frames"]
                      && !item(window, "audioDropPreview")->isVisible(), "Finder drop did not place a synchronized pair.");
            check(window->grabWindow().save(dir.filePath("file-drop.png")), "Missing timeline file drop screenshot.");
            editor.undo();
            check(editor.clips().isEmpty() && editor.media().isEmpty(), "Undo left a partial file drop.");
            editor.redo();
            check(editor.clips() == pair && editor.media().size() == 1, "Redo lost the dropped source or clips.");
            dropFiles(video, trackPoint(23, 2));
            check(editor.media().size() == 1 && editor.clips().size() == 4 && editor.tracks().size() == 5
                      && editor.clips().last().toMap()["track"] == 4 && editor.clips().last().toMap()["start"] == 24,
                  "A repeated file drop ignored snapping, duplicated the source or overwrote busy audio.");
            editor.undo();
            QMimeData silent;
            silent.setUrls({url("clip-a.mp4")});
            dropFiles(silent, trackPoint(24, 1), false);
            check(editor.clips() == pair && editor.media().size() == 1, "An overlapping file drop left a partial import.");
            dropFiles(silent, trackPoint(84, 1));
            check(editor.clips().size() == 3 && editor.clips().last().toMap()["kind"] == "Video",
                  "Dropping silent video should only create a picture clip.");
            editor.undo();
            editor.undo();
            dropFiles(video, trackPoint(12, 0));
            check(editor.clips().size() == 1 && editor.selection()["kind"] == "Audio" && editor.selection()["start"] == 12,
                  "Dropping video on an audio track should use only the sound.");
            editor.undo();
            const auto project = url("Dropped project.cutkind");
            editor.setVertical(false);
            check(editor.saveProject(project), "Could not save the drop fixture.");
            editor.newProject();
            QMimeData document;
            document.setUrls({project});
            dropFiles(document, trackPoint(24, 1));
            check(editor.projectUrl() == project && !editor.vertical()
                      && editor.media().isEmpty(), "Dropping a project did not open it.");
            QTextStream(stdout) << "Desktop project and media drops, copy action, and import undo passed." << Qt::endl;
            return 0;
        }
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
                                {"exportDialog", folder},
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
            checkSavedFile(window, editor, dir.filePath("menu-export.srt"));
            check(editor.dirty() && item(window, "unsavedChanges")->isVisible(),
                  "Exporting captions hid unsaved project changes.");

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
            checkSavedFile(window, editor, dir.filePath("menu-copy.cutkind"));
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
            chooseExportFolder("menu");
            check(waitFor([&] { return !editor.exporting(); }, 30000) && QFile::exists(dir.filePath("menu.mp4")),
                  "File > Export did not render an MP4.");
            checkSavedFile(window, editor, dir.filePath("menu.mp4"));
            QTextStream(stdout) << "File commands, shortcuts, Save As, unsaved edits, and MP4/SRT export passed." << Qt::endl;
            return 0;
        }
        if (mode == "captions") {
            QVariantMap dialogs{
                {"importDialog", QVariantList{url("video.mp4"), url("speech.wav")}},
                {"saveDialog", url("captions.cutkind")}, {"openDialog", url("captions.cutkind")},
                {"exportDialog", folder}, {"srtSave", url("captions.srt")},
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
                check(editor.whisperAvailable() && !editor.speechModelName().isEmpty()
                          && item(window, "captionModelStatus")->property("text").toString() == editor.speechModelName(),
                      "The Captions panel did not show the available model before generation.");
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
            click(window, "captionLine0");
            check(item(window, "captionPanelContent")->property("selectedId").toString() == first.value("id").toString(),
                  "Clicking a caption did not select it in the editor.");
            auto input = item(window, "captionLine0");
            check(input->hasActiveFocus(), "Generated caption text was not editable after one click.");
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
            const auto defaults = editor.captionFormat();
            click(window, "formatCaptions");
            item(window, "captionFont")->setProperty("currentIndex", 2);
            item(window, "captionSize")->setProperty("value", 120);
            item(window, "captionTextColor")->setProperty("text", "#00ff00");
            item(window, "captionPosition")->setProperty("currentIndex", 0);
            item(window, "captionAlignment")->setProperty("currentIndex", 0);
            click(window, "captionBackground");
            QTest::qWait(100);
            check(window->grabWindow().save(dir.filePath("caption-format.png")), "Missing format screenshot.");
            click(window, "applyCaptionFormat");
            const auto custom = editor.captionFormat();
            check(custom.value("font") == "Mono" && custom.value("size").toInt() == 120
                      && custom.value("textColor") == "#00ff00" && !custom.value("background").toBool()
                      && custom.value("position") == "Top" && custom.value("alignment") == "Left",
                  "Caption formatting did not apply.");
            click(window, "undo");
            check(editor.captionFormat() == defaults, "Caption formatting undo failed.");
            click(window, "redo");
            check(editor.captionFormat() == custom, "Caption formatting redo failed.");
            click(window, "exportVideo");
            chooseExportFolder("captions-formatted");
            check(waitFor([&] { return !editor.exporting(); }, 80000)
                      && QFile::exists(dir.filePath("captions-formatted.mp4")), "Styled caption export failed.");
            click(window, "undo");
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
            chooseExportFolder("captions-burned");
            check(waitFor([&] { return !editor.exporting(); }, 80000)
                      && QFile::exists(dir.filePath("captions-burned.mp4")), "Caption burn-in export failed.");

            click(window, "burnCaptions");
            check(!editor.captionsVisible(), "Could not turn off caption burn-in.");
            click(window, "exportVideo");
            chooseExportFolder("captions-clean");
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
            {"exportDialog", folder},
            {"relinkDialog", url("relocated-b.mp4")}});
        if (mode == "sound") {
            click(window, "importMedia");
            editor.appendAsset(2);
            editor.appendAsset(2);
            const auto id = editor.selection()["id"].toString();
            QTest::qWait(120); // Let the sound fields move Apply below the volume control.
            check(item(window, "audioOut")->isVisible(), "Missing sound control in Clip inspector.");
            item(window, "audioOut")->setProperty("value", 30);
            click(window, "applyClip");
            check(editor.selection()["fadeOut"] == 30, "Sound fade did not apply.");
            editor.undo();
            check(editor.selection()["audioOut"] == 0, "Undo did not remove the sound fade.");
            editor.redo();
            check(item(window, "audioOut")->property("value") == 30, "Redo lost the sound fade.");
            window->grabWindow().save(dir.filePath("sound-level.png"));
            const auto dry = editor.mixer();
            click(window, "openMixer");
            item(window, "mixBus")->setProperty("currentIndex", 2);
            item(window, "trackGain")->setProperty("value", 80);
            item(window, "mixKeyVolume")->setProperty("value", 65);
            click(window, "mixSetKey");
            window->grabWindow().save(dir.filePath("audio-mixer.png"));
            click(window, "applyMixer");
            const auto mixed = editor.mixer();
            const auto row = mixed["tracks"].toMap().value("0").toMap();
            check(row["bus"] == "music" && row["volume"] == 80 &&
                  row["keys"].toList().value(0).toMap()["volume"] == 65, "Mixer controls did not apply.");
            editor.undo();
            check(editor.mixer() == dry, "Mixer Apply must undo as one edit.");
            editor.redo();
            check(editor.mixer() == mixed, "Redo lost track mix.");
            click(window, "effectsTab");
            item(window, "audioTransition")->setProperty("currentIndex", 1);
            click(window, "applyCrossfade");
            check(editor.selection()["mixStyle"] == "equalPower" && editor.selection()["crossfade"] == 15,
                  "Could not set an equal power audio transition.");
            click(window, "browseEffects");
            item(window, "librarySearch")->setProperty("text", "Slapback");
            QTest::qWait(100);
            click(window, "pick_slapback");
            check(editor.selection()["stack"].toList().size() == 1, "Could not add slapback.");
            window->grabWindow().save(dir.filePath("sound-effects.png"));
            const auto project = url("sound.cutkind");
            check(editor.saveProject(project) && editor.openProject(project), "Audio project failed to reload.");
            editor.select(id);
            check(editor.selection()["mixStyle"] == "equalPower" && editor.selection()["audioOut"] == 30
                  && editor.selection()["stack"].toList().first().toMap()["id"] == "slapback",
                  "Reloading lost sound effects or transition.");
            editor.setCrossfade(0);
            check(editor.selection()["start"] == 60 && editor.selection()["mixStyle"] == "dissolve",
                  "Removing the overlap failed to restore the audio cut.");
            editor.discardRecovery();
            return 0;
        }
        if (mode == "library") {
            click(window, "importMedia");
            editor.appendAsset(0);
            click(window, "effectsTab");
            click(window, "browseTransitions");
            const auto sample = item(window, "pick_dissolve");
            check(!sample->isEnabled(), "A single clip allowed applying a transition.");
            const auto still = window->grabWindow();
            check(still.save(dir.filePath("transition-samples.png")), "Missing transition sample grid.");
            const auto point = sample->mapToScene({sample->width() * .5, sample->height() * .35});
            const auto pixel = (point * still.devicePixelRatio()).toPoint();
            QTest::mouseMove(window, point.toPoint());
            check(waitFor([&] {
                return window->grabWindow().pixelColor(pixel) != still.pixelColor(pixel);
            }, 1200), "Hovering a transition without a preceding clip did not animate the sample.");
            click(window, "closeLibrary");
            editor.appendAsset(1);
            const auto id = editor.selection()["id"].toString();
            const int cut = editor.selection()["start"].toInt();
            click(window, "effectsTab");
            const auto search = [&](const QString &term) {
                item(window, "librarySearch")->setProperty("text", term);
                QTest::qWait(90);
            };
            const auto stack = [&] { return editor.selection()["stack"].toList(); };
            click(window, "browseTransitions");
            check(window->grabWindow().save(dir.filePath("transition-browser.png")), "Missing transition picker.");
            search("Push left");
            item(window, "transitionCurve")->setProperty("currentIndex", 1);
            item(window, "transitionDuration")->setProperty("value", 14);
            click(window, "pick_pushLeft");
            check(editor.selection()["mixStyle"] == "pushLeft" && editor.selection()["easing"] == 1
                  && editor.selection()["start"] == cut - 14, "Transition picker did not apply the cut.");
            click(window, "browseEffects");
            check(window->grabWindow().save(dir.filePath("effects-browser.png")), "Missing effects picker.");
            search("sepia");
            click(window, "pick_sepia");
            check(stack().size() == 1 && stack().first().toMap()["amount"] == 85, "Failed to add sepia.");
            const auto slider = item(window, "effectAmount0");
            QTest::mouseClick(window, Qt::LeftButton, {},
                              slider->mapToScene({slider->width() * .3, slider->height() / 2}).toPoint());
            QTest::qWait(100);
            check(stack().first().toMap()["amount"].toInt() < 60, "Amount control did not commit.");
            click(window, "effectReset0");
            check(stack().first().toMap()["amount"] == 85, "Amount did not reset.");
            click(window, "effectKey0");
            const int firstKey = editor.position();
            editor.seek(firstKey + 10);
            editor.updateEffect(0, 15, true);
            check(editor.effectAtFrame(0, firstKey + 5)["amount"] == 50
                  && editor.effectAtFrame(0, firstKey)["next"] == firstKey + 10,
                  "Effect strength did not interpolate between keys.");
            click(window, "browseEffects");
            search("vignette");
            click(window, "pick_vignette");
            click(window, "effectUp1");
            click(window, "effectEnabled1");
            check(stack().size() == 2 && stack().first().toMap()["id"] == "vignette"
                  && !stack().last().toMap()["enabled"].toBool(), "Effect ordering or bypass failed.");
            check(window->grabWindow().save(dir.filePath("effect-stack.png")), "Missing effects stack.");
            click(window, "effectRemove0");
            check(stack().size() == 1, "Remove effect failed.");
            editor.undo();
            check(stack().size() == 2, "Undo did not restore the effect.");
            editor.redo();
            check(stack().size() == 1, "Redo did not remove the effect.");
            editor.undo();
            editor.recover();
            editor.select(id);
            check(stack().size() == 2 && editor.selection()["mixStyle"] == "pushLeft",
                  "Recovery lost effects or transition.");
            const auto saved = url("library-ui.cutkind");
            const auto expected = stack();
            check(editor.saveProject(saved) && editor.openProject(saved), "Library project did not reopen.");
            editor.select(id);
            check(stack() == expected && editor.selection()["mixStyle"] == "pushLeft"
                  && editor.selection()["easing"] == 1, "Reopening changed the stack or transition.");
            editor.setClipTransition(14, "wipeDown", 0);
            check(editor.selection()["mixStyle"] == "wipeDown" && editor.selection()["start"] == cut - 14,
                  "Changing only the style moved the clip.");
            editor.seek(cut - 18);
            editor.togglePlayback();
            check(waitFor([&] { return editor.position() > cut; }, 3500), "Playback stopped during the wipe.");
            editor.togglePlayback(0);
            editor.appendAsset(2);
            editor.addEffect("sepia");
            check(stack().isEmpty(), "An audio track accepted a visual effect.");
            click(window, "browseEffects");
            search("Bass");
            click(window, "pick_bass");
            check(stack().size() == 1 && stack().first().toMap()["id"] == "bass", "Audio EQ missing.");
            editor.discardRecovery();
            QTextStream(stdout) << "Library, stack, transition playback and recovery passed." << Qt::endl;
            return 0;
        }
        if (mode == "crossfade") {
            click(window, "importMedia");
            editor.appendAsset(0);
            editor.appendAsset(1);
            const auto second = editor.selection().value("id").toString();
            const auto cut = editor.selection().value("start").toInt();
            editor.appendAsset(3);
            const auto third = editor.selection().value("id").toString();
            const auto lastCut = editor.selection().value("start").toInt();
            check(editor.placeAsset(2, 10, cutkind::Track::Audio), "Could not add the independent audio track.");
            editor.select(second);
            click(window, "effectsTab");
            const auto at = [&](int index) { return editor.clips().at(index).toMap(); };
            const auto frames = item(window, "crossfadeFrames");
            check(frames->property("value") == 15, "Default crossfade was not half a second.");
            click(window, "applyCrossfade");
            check(at(1)["crossfade"] == 15 && at(1)["start"] == cut - 15
                      && at(2)["start"] == lastCut - 15 && at(3)["start"] == 10
                      && editor.position() == cut - 8 && editor.hasFrame(),
                  "Crossfade did not overlap and preview the selected cut on its own track.");
            check(window->grabWindow().save(dir.filePath("crossfade-editor.png")), "Missing crossfade screenshot.");
            editor.seek(cut - 18);
            click(window, "play");
            check(waitFor([&] { return editor.position() > cut; }, 3000), "Playback stopped in the crossfade.");
            if (editor.playing())
                click(window, "play");
            frames->setProperty("value", 12);
            click(window, "applyCrossfade");
            check(at(1)["start"] == cut - 12 && at(2)["start"] == lastCut - 12,
                  "Changing the crossfade did not move later clips by the difference.");
            click(window, "undo");
            check(at(1)["crossfade"] == 15 && frames->property("value") == 15, "Undo did not restore the crossfade.");
            click(window, "redo");
            check(at(1)["crossfade"] == 12, "Redo did not restore the crossfade.");
            click(window, "removeCrossfade");
            check(at(1)["crossfade"] == 0 && at(1)["start"] == cut && at(2)["start"] == lastCut,
                  "Removing the crossfade did not restore the original cut.");
            editor.undo();
            editor.seek(cut - 6);
            editor.split();
            check(editor.clips().size() == 4, "Splitting inside a crossfade was allowed.");
            editor.seek(cut + 5);
            editor.split();
            check(editor.clips().size() == 5 && at(1)["crossfade"] == 12 && at(4)["crossfade"] == 0,
                  "Split copied a transition onto an unrelated cut.");
            editor.undo();
            editor.select(third);
            editor.setCrossfade(8);
            editor.recover();
            check(editor.status().startsWith("Recovered") && at(1)["crossfade"] == 12 && at(2)["crossfade"] == 8,
                  "Recovery lost the crossfades.");
            const auto project = url("crossfade-ui.cutkind");
            check(editor.saveProject(project) && editor.openProject(project)
                      && at(1)["crossfade"] == 12 && at(2)["crossfade"] == 8,
                  "Chained video and still crossfades did not reopen.");
            editor.select(second);
            editor.setCrossfade(lastCut - cut - 8);
            check(at(1)["crossfade"] == 12, "An overlapping pair of crossfades was allowed.");
            editor.rippleDelete();
            check(at(1)["start"] == cut && at(1)["crossfade"] == 0 && at(2)["start"] == 10,
                  "Ripple delete did not account for shared frames.");
            editor.undo();
            editor.moveClip(second, 0, cutkind::Track::UpperVideo, 0);
            check(at(1)["crossfade"] == 0 && at(2)["crossfade"] == 0,
                  "Moving a clip away left a crossfade on a different cut.");
            editor.discardRecovery();
            QTextStream(stdout) << "Crossfade controls, edits, undo/redo and save/reopen passed." << Qt::endl;
            return 0;
        }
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
            const auto viewport = item(window, "effectsScroll")->property("contentItem").value<QQuickItem *>();
            check(viewport, "Effects scroll view is missing its viewport.");
            viewport->setProperty("contentY", item(window, "applyFades")->mapToItem(viewport, {0, 0}).y() - 180);
            QTest::qWait(80);
            item(window, "fadeIn")->setProperty("value", 6);
            click(window, "applyFades");
            check(editor.selection().value("fadeIn").toInt() == 6, "Fade control did not update the clip.");
            const auto adjustmentButton = item(window, "applyImageAdjustments");
            item(window, "imageBrightness")->setProperty("value", 30);
            item(window, "imageContrast")->setProperty("value", 25);
            item(window, "imageSaturation")->setProperty("value", -100);
            // Map into the scrolling content, independent of the current scroll offset.
            const auto content = viewport->property("contentItem").value<QQuickItem *>();
            check(content, "Missing effects content.");
            viewport->setProperty("contentY", adjustmentButton->mapToItem(content, {0, 0}).y() - 150);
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
            viewport->setProperty("contentY", item(window, "colorGrade")->mapToItem(content, {0, 0}).y() - 120);
            QTest::qWait(80);
            click(window, "colorGrade");
            auto exposure = item(window, "grade_ev");
            QTest::mouseClick(window, Qt::LeftButton, {},
                exposure->mapToScene({exposure->width() * .7, exposure->height() / 2}).toPoint());
            QTest::qWait(120);
            check(window->grabWindow().save(dir.filePath("grading.png")), "Missing color grading controls.");
            click(window, "applyGrade");
            check(editor.selection().value("graded").toBool(), "Could not apply the color grade.");
            click(window, "undo");
            check(!editor.selection().value("graded").toBool(), "Undo did not clear the color grade.");
            click(window, "redo");
            check(editor.selection().value("graded").toBool(), "Redo did not restore the color grade.");
            click(window, "undo");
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
            const auto framing = editor.framingAtPlayhead();
            click(window, "fillClip");
            check(editor.selection()["fill"].toBool() && editor.framingAtPlayhead() == framing,
                  "Fill replaced the zoom keyframes.");
            click(window, "fitClip");
            check(!editor.selection()["fill"].toBool() && editor.framingAtPlayhead() == framing,
                  "Fit replaced the zoom keyframes.");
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
                chooseExportFolder("cancel");
                click(window, "replaceExport");
                check(editor.exporting(), "Export finished before cancellation could be exercised.");
                click(window, "cancelExport");
                check(waitFor([&] { return !editor.exporting(); }, 30000), "Cancel did not finish.");
                check(!item(window, "exportShareBar")->isVisible(), "Cancelled movie offered for sharing.");
                check(editor.status().contains("canceled") && editor.statusFile().isEmpty(),
                      "Cancel result missing or reported a saved file.");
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
        check(editor.selection().value("track").toInt() == cutkind::Track::UpperVideo,
              "A clip could not move to the upper video track.");
        drag(at(46, 90), at(46, 133));
        check(editor.selection().value("track").toInt() == cutkind::Track::Video,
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
        // Allow the pulse at frame 15 to reach SDL before pausing.
        check(waitFor([&] { return editor.position() >= 25; }, 3500), "Playback did not advance.");
        if (editor.playing())
            click(window, "play");
        QTest::mouseClick(window, Qt::LeftButton, {}, at(28, 10));
        QTest::qWait(180);
        check(window->grabWindow().save(dir.filePath("editor.png")), "Could not capture the editor window.");
        click(window, "exportVideo");
        click(window, "chooseExportFolder");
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

#include "ui.moc"
