// SPDX-License-Identifier: GPL-3.0-or-later
#include "engine.h"

#include <QApplication>
#include <QDir>
#include <QFile>
#include <QJsonArray>
#include <QJsonDocument>
#include <cmath>

using namespace cutkind;

int main(int argc, char **argv)
{
    QApplication app(argc, argv);
    QString error;
    if (argc != 3 || !startEngine(error))
        qFatal("Startup failed: %s", qPrintable(error));
    QFile fixture(argv[1]);
    if (!fixture.open(QIODevice::ReadOnly))
        qFatal("Missing mixer fixture");
    const auto f = QJsonDocument::fromJson(fixture.readAll()).object();
    const QDir folder(argv[2]);
    const int frames = f["frames"].toInt();
    Project p;
    if (f["fps"].toInt() != fps || !p.mixer.read(f["mixer"].toObject(), p))
        qFatal("Invalid fixture");
    const auto path = folder.filePath("signal.mp4");
    p.assets.append({path, Kind::Video, frames * 2, true});
    Clip bed{newId(), 0, 0, 0, 0, frames};
    bed.stream = ClipStream::AudioOnly;
    p.clips = {bed, Clip{newId(), 0, 1, 0, frames, frames}};
    const auto saved = folder.filePath("mix.cutkind");
    Project loaded;
    if (!p.save(saved, error) || !Project::load(saved, loaded, error) || loaded.mixer != p.mixer)
        qFatal("Mixer round trip failed: %s", qPrintable(error));
    QFile savedFile(saved);
    if (!savedFile.open(QIODevice::ReadOnly)
        || QJsonDocument::fromJson(savedFile.readAll()).object()["version"].toInt() != 13)
        qFatal("Mixer settings need project version 13");
    auto track = p.mixer.tracks[0].json();
    auto keys = track["keys"].toArray();
    keys.append(keys.last());
    track["keys"] = keys;
    if (TrackMix{}.read(track))
        qFatal("Duplicate key accepted");
    auto cleanup = p.mixer.tracks[1];
    if (std::abs(cleanupGain({.001f}, cleanup)[0] - .2) > .0001
        || std::abs(cleanupGain({.5f}, cleanup)[0] - .5) > .0001)
        qFatal("Incorrect gate or compressor");
    Engine preview(loaded, true);
    if (!preview.error().isEmpty())
        qFatal("Preview failed: %s", qPrintable(preview.error()));
    const auto gains = mixCurves(loaded, preview.profile(), error).value(bed.id);
    for (const QJsonValue pair : f["musicGain"].toArray()) {
        const int frame = pair[0].toInt();
        const double expected = pair[1].toDouble();
        if (std::abs(gains.value(frame, -1) - expected) > .0001)
            qFatal("Frame %d got %f expected %f", frame, gains.value(frame), expected);
    }
    // Split a track under an active key ramp. Its second clip and a parallel
    // music track must see the same bus reduction at the same timeline time.
    Project split = p;
    split.clips[0].frames = 25;
    auto tail = bed;
    tail.id = newId();
    tail.start = tail.in = 25;
    tail.frames -= 25;
    split.clips.append(tail);
    if (!split.addTrack(Kind::Audio))
        qFatal("Cannot add a parallel music track");
    auto parallel = bed;
    parallel.id = newId();
    parallel.track = 4;
    split.clips.append(parallel);
    split.mixer.tracks[4].bus = "music";
    const auto grouped = mixCurves(split, preview.profile(), error);
    if (grouped.value(tail.id) != gains.mid(25) ||
        std::abs(grouped.value(parallel.id).value(30) - .2f) > .0001)
        qFatal("Track automation or submix was restarted by the split");
    loaded.setTrackVisible(1, false);
    if (std::abs(mixCurves(loaded, preview.profile(), error).value(bed.id).value(30) - .45) > .0001)
        qFatal("Muted dialogue still ducked music");
    Engine render(p, VideoExport{.resolution = 360});
    std::atomic_bool cancel = false;
    if (!render.exportVideo(folder.filePath("mixer.mp4"), cancel, [](int) {}, error)
        || !render.exportSpeechWav(folder.filePath("mixer.wav"), cancel, error))
        qFatal("Mixer render failed: %s", qPrintable(error));
}
