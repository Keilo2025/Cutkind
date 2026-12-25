// SPDX-License-Identifier: GPL-3.0-or-later
#include "engine.h"

#include <QApplication>
#include <QDir>
#include <QFile>
#include <QJsonArray>
#include <QJsonDocument>
#include <QTextStream>
#include <cmath>

using namespace cutkind;

#define CHECK(condition) do { if (!(condition)) { \
    QTextStream(stderr) << "Rhythm proof line " << __LINE__ << ": " << #condition << " " << error << Qt::endl; \
    return 1; } } while (false)

int main(int argc, char **argv)
{
    QApplication app(argc, argv);
    QString error;
    CHECK(argc == 4);
    QFile data(argv[1]);
    CHECK(data.open(QIODevice::ReadOnly));
    const auto spec = QJsonDocument::fromJson(data.readAll()).object();
    Timing timing;
    auto input = spec;
    input.insert("first", 0);
    input.insert("length", spec["sourceFrames"]);
    CHECK(timing.read(input));
    QJsonArray ends;
    for (const auto &p : timing.points())
        if (p.output)
            ends.append(p.output);
    CHECK(ends == spec["outputEnds"].toArray());
    CHECK(timing.sourceAt(24) == 30 && timing.sourceAt(38) == 30 && timing.sourceAt(43) == 36);
    CHECK(timing.outputAt(30) == 24 && timing.outputAt(36) == 43);
    CHECK(!timing.valid(59));
    Timing invalid = timing;
    invalid.keys.insert(11, 0);
    CHECK(!invalid.valid(60));
    invalid = timing;
    invalid.freezeAt = 60;
    CHECK(!invalid.valid(60));
    const Timing slow{5, 20, {{0, 25}}};
    CHECK(slow.valid(60) && slow.points().last().output == 80);
    CHECK(slow.sourceAt(0) == 0 && slow.sourceAt(3) == 0 && slow.sourceAt(79) == 19);
    const Timing fast{5, 20, {{0, 400}}, 0, 30};
    CHECK(fast.valid(60) && fast.points().last().output == 35 && fast.sourceAt(31) == 4);
    CHECK(captionAlpha("None", CaptionStyle::Punch, 0, 6) == 1);
    CHECK(captionAlpha("Auto", CaptionStyle::Punch, 0, 6) == .3);
    CHECK(captionAlpha("Pop", CaptionStyle::Clean, 0, 6) == .3);
    CHECK(captionAlpha("Fade", CaptionStyle::Clean, 1, 3) == 1);
    CHECK(captionAlpha("Fade", CaptionStyle::Clean, 0, 2) == 1);
    const int duration = spec["duration"].toInt();
    Project project;
    const auto caption = spec["caption"].toObject(), title = spec["title"].toObject();
    auto &rhythm = project.rhythm;
    CHECK(rhythm.read({{"animation", caption["animation"]}, {"markers", QJsonArray{}},
                       {"adjustments", QJsonArray{spec["adjustment"]}}}));
    CHECK(rhythm.addBeats(spec["origin"].toInt(), duration, spec["bpm"].toInt()));
    CHECK(rhythm.json()["markers"] == spec["markers"]);
    CHECK(rhythm.nearest(10, 0, duration) == 3 && rhythm.nearest(10, 4, duration) == 18);
    CHECK(!rhythm.addBeats(0, maxFrames, 300) && rhythm.json()["markers"] == spec["markers"]);
    for (int i = 0; i < spec["captionFrames"].toArray().size(); ++i) {
        const int frame = spec["captionFrames"].toArray().at(i).toInt();
        const auto alpha = captionAlpha(rhythm.animation, CaptionStyle::Clean, frame - caption["start"].toInt(),
                                        caption["end"].toInt() - caption["start"].toInt());
        CHECK(std::abs(alpha - spec["captionAlpha"].toArray().at(i).toDouble()) < .00001);
    }

    CHECK(startEngine(error));
    const auto asset = inspectMedia(argv[2], error);
    CHECK(asset && asset->frames == timing.length);
    project.assets.append(*asset);
    Clip video{newId(), 0, Track::Video, 0, 0, duration};
    video.timing = timing;
    CHECK(project.canPlace(video));
    project.clips.append(video);
    Clip text{newId(), -1, Track::Titles, title["start"].toInt(), 0,
              title["end"].toInt() - title["start"].toInt(), 100, title["text"].toString()};
    text.titleStyle = title["style"].toString();
    CHECK(titlePreset(text.titleStyle, text.titleFormat, {}) && project.canPlace(text));
    project.clips.append(text);
    project.captions.append({newId(), caption["start"].toInt(),
                             caption["end"].toInt() - caption["start"].toInt(), caption["text"].toString()});
    QDir out(argv[3]);
    const auto file = out.filePath("rhythm.cutkind");
    CHECK(project.save(file, error));
    Project loaded;
    CHECK(Project::load(file, loaded, error) && loaded.rhythm == rhythm && loaded.clips == project.clips);
    QFile saved(file);
    CHECK(saved.open(QIODevice::ReadOnly));
    auto document = QJsonDocument::fromJson(saved.readAll()).object();
    CHECK(document["version"].toInt() == 15);
    saved.close();
    const auto rejects = [&](const QJsonObject &object) {
        QFile damaged(out.filePath("damaged.cutkind"));
        if (!damaged.open(QIODevice::WriteOnly))
            return false;
        damaged.write(QJsonDocument(object).toJson());
        damaged.close();
        Project intact = loaded;
        QString message;
        return !Project::load(damaged.fileName(), intact, message) && intact.clips == loaded.clips;
    };
    document["version"] = 14;
    CHECK(rejects(document));
    document["version"] = 15;
    auto beatData = rhythm.json();
    beatData["markers"] = QJsonArray{3, 3};
    document["rhythm"] = beatData;
    CHECK(rejects(document));
    beatData = rhythm.json();
    beatData["adjustments"] = QJsonArray{Adjustment{1, 5, "unrecognized", 100}.json()};
    document["rhythm"] = beatData;
    CHECK(rejects(document));
    Engine preview(loaded, true);
    error = preview.error();
    CHECK(error.isEmpty());
    for (int frame : {0, 11, 12, 24, 38, 44, 45, 56, 30}) {
        const auto image = preview.seek(frame);
        CHECK(!image.isNull());
        const auto rgb = image.pixelColor(322, 64);
        QTextStream(stderr) << frame << " " << rgb.name() << Qt::endl;
        CHECK((rgb.red() - rgb.green() < 20) == (frame >= 12 && frame < 45));
        if (frame < 12 || frame >= 45)
            CHECK(rgb.red() > 230 && rgb.green() < 20 && rgb.blue() < 20);
    }
    CHECK(preview.seek(24) == preview.seek(38));
    CHECK(preview.seek(23) != preview.seek(24));
    // Holding, splitting and trimming should not restart the ramp.
    auto trimmed = loaded;
    trimmed.clips.first().in = 27;
    trimmed.clips.first().frames = 25;
    trimmed.clips.first().start = 27;
    CHECK(trimmed.canPlace(trimmed.clips.first()));
    Engine cut(trimmed, true);
    CHECK(cut.seek(28) == preview.seek(28));
    // The shorter edit clips the final caption and starts its fade earlier.
    // Compare the moving picture above the caption, including the swatch.
    const QRect picture(0, 0, 360, 480);
    for (int frame : {38, 39, 40, 48, 51})
        CHECK(cut.seek(frame).copy(picture) == preview.seek(frame).copy(picture));
    // Scaling untagged SD footage to HD can change RGB independently of
    // the grade. Compare the ungraded swatch with the same upscale path.
    Project plain;
    plain.assets.append(*asset);
    plain.clips.append({newId(), 0, Track::Video, 0, 0, asset->frames});
    const auto baseline = Engine(plain, false).seek(0).pixelColor(966, 192);
    CHECK(baseline.red() > 220 && baseline.green() < 20 && baseline.blue() < 20);
    QFile reference(out.filePath("reference.txt"));
    CHECK(reference.open(QIODevice::WriteOnly));
    QTextStream(&reference) << baseline.red() << " " << baseline.green() << " " << baseline.blue() << Qt::endl;
    reference.close();
    Engine render(loaded, false);
    CHECK(render.seek(0).pixelColor(966, 192) == baseline);
    std::atomic_bool cancel = false;
    CHECK(render.exportVideo(out.filePath("rhythm.mp4"), cancel, [](int) {}, error));
    return 0;
}
