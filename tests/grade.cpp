// SPDX-License-Identifier: GPL-3.0-or-later
#include "engine.h"
#include <QApplication>
#include <QDir>
#include <QFile>
#include <QJsonArray>
#include <QJsonDocument>
#include <QTextStream>

using namespace cutkind;

int main(int argc, char **argv)
{
    QApplication app(argc, argv);
    const QDir dir(app.arguments().at(1));
    QFile file(app.arguments().at(2));
    QString error;
    const auto fail = [&](const QString &message) {
        QTextStream(stderr) << message << " " << error << Qt::endl;
        return 1;
    };
    if (!file.open(QIODevice::ReadOnly) || !startEngine(error)) return fail("Setup failed");
    const auto f = QJsonDocument::fromJson(file.readAll()).object();
    const auto cube = f["cube"].toString().toUtf8();
    const auto lut = ColorCube::parse(cube, "swap.cube");
    Grade grade;
    if (f["fps"].toInt() != fps || !grade.setSettings(f["grade"].toObject())) return fail("Invalid settings");
    if (!lut) return fail("Unable to parse valid 3D LUT");
    if (ColorCube::parse(cube + "1 1 1", "too many")) return fail("Accepted extra samples");
    if (ColorCube::parse("LUT_3D_SIZE 66", "bad")) return fail("Invalid size accepted");
    if (ColorCube::parse(cube.left(cube.size() - 6), "short")) return fail("Accepted short cube");
    grade.lut = *lut;
    const auto check = [&](const QImage &image, bool invert, int tolerance) {
        if (image.isNull()) return false;
        for (int y : {3, 7}) {
            const auto expected = f[(y == 3) != invert ? "inside" : "outside"].toArray();
            auto pixel = image.pixelColor(image.width()/2, image.height()*y/10);
            if (std::abs(pixel.red() - expected[0].toInt()) > tolerance
                || std::abs(pixel.green() - expected[1].toInt()) > tolerance
                || std::abs(pixel.blue() - expected[2].toInt()) > tolerance) {
                error = QString("Unexpected %1 at y=%2").arg(pixel.name()).arg(y);
                return false;
            }
        }
        return true;
    };
    QImage original(360, 640, QImage::Format_RGBA8888);
    const auto rgb = f["input"].toArray();
    original.fill(QColor(rgb[0].toInt(), rgb[1].toInt(), rgb[2].toInt()));
    auto image = original;
    grade.apply(image);
    if (!check(image, false, 1) || gradeScope(image, true) == gradeScope(original, true)
        || gradeScope(image, false) == gradeScope(original, false)) return fail("Grade and scopes");
    Grade inverse = grade;
    inverse.mask = 2;
    inverse.invert = true;
    image = original;
    inverse.apply(image);
    if (!check(image, true, 1)) return fail("Inverted rectangle");
    Grade selected = grade;
    selected.target = 3;
    image = original;
    selected.apply(image);
    if (image != original) return fail("Highlights leaked into shadows");
    Project project;
    const auto asset = inspectMedia(dir.filePath("source.mp4"), error);
    if (!asset) return fail("Missing media");
    project.assets = {*asset};
    project.clips = {{newId(), 0, Track::Video, 0, 0, f["frames"].toInt()}};
    project.clips[0].effects.grade = grade;
    auto invalid = project.clips[0];
    invalid.effects.grade.width = 0;
    if (project.canPlace(invalid)) return fail("Invalid mask accepted");
    const auto path = dir.filePath("graded.cutkind");
    Project restored;
    if (!project.save(path, error) || !Project::load(path, restored, error)
        || restored.clips != project.clips) return fail("Round trip failed");
    Engine preview(restored, true);
    if (!check(preview.seek(10), false, f["tolerance"].toInt())) return fail("Preview");
    Engine output(restored, VideoExport{QStringLiteral("mp4"), 360});
    std::atomic_bool cancel = false;
    if (!output.exportVideo(dir.filePath("graded.mp4"), cancel, [](int) {}, error)) return fail("MP4");
    return 0;
}
