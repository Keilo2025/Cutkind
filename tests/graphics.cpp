// SPDX-License-Identifier: GPL-3.0-or-later
#include "engine.h"
#include <QApplication>
#include <QDir>
#include <QFile>
#include <QJsonArray>
#include <QJsonDocument>
#include <QTemporaryDir>

using namespace cutkind;

int main(int argc, char **argv)
{
    QApplication app(argc, argv);
    QTemporaryDir tmp;
    QString error;
    const auto check = [&](bool ok, const char *step) {
        if (!ok)
            qFatal("%s: %s", step, qPrintable(error));
    };
    QFile file(QFileInfo(__FILE__).dir().filePath("../shared/fixtures/graphics.json"));
    check(file.open(QIODevice::ReadOnly), "fixture");
    const auto fixture = QJsonDocument::fromJson(file.readAll()).object();
    auto data = fixture["graphics"].toArray().first().toObject();
    Graphic graphic;
    check(graphic.read(data) && graphic.json() == data, "read");
    check(graphic.at(fixture["sampleFrame"].toInt() - graphic.start).json() == fixture["expected"], "interpolate");
    check(graphic.at(19).x == 10, "hold");
    Graphic invalid;
    data["frames"] = 10;
    check(!invalid.read(data), "reject keys outside duration");
    auto ellipse = graphic;
    ellipse.mask = "Ellipse";
    const auto image = ellipse.render({640, 360}, 0);
    check(image.pixelColor(66, 255).alpha() == 0 && image.pixelColor(265, 288).alpha() > 200, "ellipse");
    check(startEngine(error), "initialize");
    Project project;
    if (argc > 1) {
        auto asset = inspectMedia(QString::fromLocal8Bit(argv[1]), error);
        check(asset.has_value(), "test media");
        project.assets.append(*asset);
        project.clips.append({newId(), 0, Track::Video, 0, 0, 30});
    } else {
        project.clips.append({newId(), -1, Track::Titles, 0, 0, 30, 100, "Background"});
    }
    project.graphics.append(graphic);
    const auto path = tmp.filePath("graphic.cutkind");
    Project restored;
    check(project.save(path, error) && Project::load(path, restored, error)
          && project.graphics == restored.graphics, "save and reopen");
    Engine engine(restored, true);
    check(engine.error().isEmpty(), "preview");
    for (const auto &field : {QString("activeFrames"), QString("emptyFrames")}) {
        for (const auto &f : fixture[field].toArray()) {
            const auto frame = engine.seek(f.toInt());
            int green = 0;
            for (int y = frame.height() / 2; y < frame.height(); ++y)
                for (int x = 0; x < frame.width(); ++x) {
                    const auto c = frame.pixelColor(x, y);
                    green += c.green() > 150 && c.red() < 110 && c.blue() < 120;
                }
            qInfo() << "frame" << f.toInt() << "green pixels" << green;
            check(!frame.isNull() && (green > 35) == (field == "activeFrames"), "preview bounds");
        }
    }
    if (argc > 2) {
        Engine output(restored, VideoExport{.resolution = 1080});
        check(output.exportVideo(QString::fromLocal8Bit(argv[2]), false, [](int) {}, error), "export");
    }
}
