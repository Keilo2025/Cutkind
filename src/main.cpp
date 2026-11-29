// SPDX-License-Identifier: GPL-3.0-or-later
#include "editor.h"
#include <QApplication>
#include <QDir>
#include <QFileInfo>
#include <QKeySequence>
#include <QLockFile>
#include <QMessageBox>
#include <QQmlApplicationEngine>
#include <QQmlContext>
#include <QQuickImageProvider>
#include <QQuickStyle>
#include <QStandardPaths>

#ifdef CUTKIND_UI_TEST
int runUiTest(QQmlApplicationEngine &qml, cutkind::Editor &editor, const QStringList &args);
#endif

namespace {
class ShortcutText final : public QObject {
    Q_OBJECT
public:
    Q_INVOKABLE QString standardBindings(int key) const
    {
        QStringList labels;
        for (const auto &binding : QKeySequence::keyBindings(QKeySequence::StandardKey(key)))
            labels.append(binding.toString(QKeySequence::NativeText));
        return labels.join(QStringLiteral(" / "));
    }
};

class ImageProvider final : public QQuickImageProvider {
public:
    explicit ImageProvider(std::shared_ptr<cutkind::Images> images)
        : QQuickImageProvider(Image), images_(std::move(images)) {}

    QImage requestImage(const QString &id, QSize *size, const QSize &requestedSize) override
    {
        const QMutexLocker lock(&images_->mutex);
        const auto image = id.startsWith("monitor/") ? images_->frame : images_->thumbnails.value(id);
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
    QApplication app(argc, argv);
    app.setApplicationName("Cutkind");
    app.setOrganizationName("Cutkind");
    app.setApplicationVersion("0.1.0");
    QQuickStyle::setStyle("Basic");

    const auto args = app.arguments();
    QString folder = QStandardPaths::writableLocation(QStandardPaths::AppLocalDataLocation);
#ifdef CUTKIND_UI_TEST
    if (args.size() >= 3 && args.at(1) == "--ui-test")
        folder = QDir(args.at(2)).filePath("application-state");
#endif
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
    qml.rootContext()->setContextProperty("editor", &editor);
    qml.rootContext()->setContextProperty("shortcutText", &shortcutText);
    qml.load(QUrl(QStringLiteral("qrc:/cutkind/Main.qml")));
    if (qml.rootObjects().isEmpty())
        return 1;

#ifdef CUTKIND_UI_TEST
    if (args.size() >= 4 && args.at(1) == "--ui-test")
        return runUiTest(qml, editor, args);
#endif
    if (args.size() == 2 && QFileInfo(args.at(1)).isFile() && !editor.recoveryAvailable())
        editor.openProject(QUrl::fromLocalFile(QFileInfo(args.at(1)).absoluteFilePath()));
    return app.exec();
}

#include "main.moc"
