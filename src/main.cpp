// SPDX-License-Identifier: GPL-3.0-or-later
#include "editor.h"
#include <QApplication>
#include <QDir>
#include <QFile>
#include <QJsonDocument>
#include <QFileInfo>
#include <QFileOpenEvent>
#include <QKeySequence>
#include <QLockFile>
#include <QMessageBox>
#include <QQmlApplicationEngine>
#include <QQmlContext>
#include <QQuickImageProvider>
#include <QQuickStyle>
#include <QStandardPaths>
#include <algorithm>

#ifdef CUTKIND_UI_TEST
int runUiTest(QQmlApplicationEngine &qml, cutkind::Editor &editor, const QStringList &args);
#endif

namespace {
class CutkindApplication final : public QApplication {
    Q_OBJECT
    Q_PROPERTY(QUrl requestedProject MEMBER requestedProject NOTIFY requestedProjectChanged)
public:
    using QApplication::QApplication;

    // Finder can deliver a file before the editor window is ready.
    QUrl requestedProject;

    Q_INVOKABLE bool isProjectFile(const QUrl &url) const
    {
        return url.isLocalFile() && url.toLocalFile().endsWith(".cutkind", Qt::CaseInsensitive);
    }

signals:
    void requestedProjectChanged();

protected:
    bool event(QEvent *event) override
    {
        if (event->type() == QEvent::FileOpen) {
            const auto url = static_cast<QFileOpenEvent *>(event)->url();
            if (isProjectFile(url)) {
                requestedProject = url;
                emit requestedProjectChanged();
                return true;
            }
        }
        return QApplication::event(event);
    }
};

class ShortcutText final : public QObject {
    Q_OBJECT
public:
    Q_INVOKABLE QStringList standardBindings(int key) const
    {
        QStringList keys;
        for (const auto &binding : QKeySequence::keyBindings(QKeySequence::StandardKey(key)))
            keys.append(binding.toString(QKeySequence::PortableText));
        return keys;
    }

    Q_INVOKABLE QString nativeBindings(const QStringList &keys) const
    {
        QStringList labels;
        for (const auto &key : keys)
            labels.append(QKeySequence::fromString(key).toString(QKeySequence::NativeText));
        return labels.join(QStringLiteral(" / "));
    }
};

class ImageProvider final : public QQuickImageProvider {
public:
    explicit ImageProvider(std::shared_ptr<cutkind::Images> images)
        : QQuickImageProvider(Image), images_(std::move(images)) {}

    QImage requestImage(const QString &id, QSize *size, const QSize &requestedSize) override
    {
        const auto parts = id.split('/');
        const bool sample = parts.size() >= 4 && (parts[0] == "effect" || parts[0] == "transition");
        QImage image, previous;
        {
            const QMutexLocker lock(&images_->mutex);
            if (sample) {
                image = images_->thumbnails.value(parts[3]);
                previous = images_->thumbnails.value(parts.value(4));
            } else if (parts[0] == "graphic") {
                image = images_->graphic;
            } else if (parts[0] == "graded") {
                image = images_->graded;
            } else if (parts[0] == "scope") {
                image = images_->scope;
            } else {
                image = id.startsWith("monitor/") ? images_->frame : images_->thumbnails.value(id);
            }
        }
        if (sample && parts[0] == "transition"
            && (image.isNull() || previous.size() != image.size() || parts[3] == parts.value(4))) {
            // Split clips can share a thumbnail. Use two distinct frames to show the transition.
            static const auto lake = QImage(":/cutkind/transitions/lake.png").convertToFormat(QImage::Format_RGBA8888);
            static const auto balloon = QImage(":/cutkind/transitions/balloon.png").convertToFormat(QImage::Format_RGBA8888);
            previous = lake;
            image = balloon;
        }
        if (sample && !image.isNull()) {
            image = image.convertToFormat(QImage::Format_RGBA8888);
            const int frame = std::clamp(parts[2].toInt(), 0, 30);
            if (parts[0] == "effect") {
                if (const auto *spec = cutkind::effectSpec(parts[1]))
                    cutkind::applyVisual(image, {spec->id, spec->initial}, frame, 31);
            } else if (previous.size() == image.size()) {
                image = cutkind::compositeTransition(previous.convertToFormat(QImage::Format_RGBA8888),
                                                      image, parts[1], frame / 30.);
            }
        }
        if (size)
            *size = image.size();
        return requestedSize.isValid() && !image.isNull()
            ? image.scaled(requestedSize, Qt::KeepAspectRatio, Qt::SmoothTransformation) : image;
    }
private:
    std::shared_ptr<cutkind::Images> images_;
};
}

int main(int argc, char **argv)
{
    CutkindApplication app(argc, argv);
    app.setApplicationName("Cutkind");
    app.setOrganizationName("Cutkind");
    app.setApplicationVersion("0.1.0");
    QQuickStyle::setStyle("Basic");

    const auto args = app.arguments();
    if (args.size() == 2 && QFileInfo(args.at(1)).isFile())
        app.requestedProject = QUrl::fromLocalFile(QFileInfo(args.at(1)).absoluteFilePath());
    QString folder = QStandardPaths::writableLocation(QStandardPaths::AppLocalDataLocation);
#ifdef CUTKIND_UI_TEST
    const bool uiTest = args.size() >= 4 && args.at(1) == "--ui-test";
#else
    constexpr bool uiTest = false;
#endif
    if (uiTest)
        folder = QDir(args.at(2)).filePath("application-state");
    // SDL's dummy driver reports successful playback but discards every sample.
    // Don't inherit it from a test shell when launching the interactive editor.
    if (!uiTest && qgetenv("SDL_AUDIODRIVER").toLower() == "dummy")
        qunsetenv("SDL_AUDIODRIVER");
    if (!QDir().mkpath(folder)) {
        QMessageBox::critical(nullptr, "Cutkind", "The local project recovery folder could not be created.");
        return 1;
    }
    QLockFile lock(QDir(folder).filePath("editor.lock"));
    if (!lock.tryLock()) {
        QMessageBox::warning(nullptr, "Cutkind", "Cutkind already has an open editor.");
        return 1;
    }

    QString error;
    if (!cutkind::startEngine(error)) {
        QMessageBox::critical(nullptr, "Cutkind", error);
        return 1;
    }
    const auto images = std::make_shared<cutkind::Images>();
    cutkind::Editor editor(QDir(folder).filePath("recovery.cutkind"), images);
    ShortcutText shortcutText;
    QQmlApplicationEngine qml;
    qml.addImageProvider("cutkind", new ImageProvider(images));
    qml.rootContext()->setContextProperty("cutkindApp", &app);
    qml.rootContext()->setContextProperty("editor", &editor);
    qml.rootContext()->setContextProperty("shortcutText", &shortcutText);
    QFile guide(":/cutkind/help/guide.json");
    qml.rootContext()->setContextProperty("helpTopics", guide.open(QIODevice::ReadOnly)
        ? QJsonDocument::fromJson(guide.readAll()).toVariant() : QVariant(QVariantList{}));
    qml.load(QUrl(QStringLiteral("qrc:/cutkind/Main.qml")));
    if (qml.rootObjects().isEmpty())
        return 1;

#ifdef CUTKIND_UI_TEST
    if (uiTest)
        return runUiTest(qml, editor, args);
#endif
    return app.exec();
}

#include "main.moc"
