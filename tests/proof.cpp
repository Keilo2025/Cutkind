// SPDX-License-Identifier: GPL-3.0-or-later
#include "engine.h"
#include <QDir>
#include <QApplication>
#include <QTextStream>
#include <cstdlib>
#include <limits>

using namespace cutkind;

bool proveSpeed(const Asset &motion, QString &error)
{
    Project timing;
    timing.vertical = false;
    timing.assets = {motion};
    timing.clips = {{newId(), 0, Track::Video, 0, 0, 60}};
    Engine original(timing, true);
    timing.clips[0].effects.speed = 200;
    timing.clips[0].in = 6;
    timing.clips[0].frames = 20;
    Engine faster(timing, true);
    timing.clips[0].effects.speed = 50;
    timing.clips[0].in = 12;
    timing.clips[0].frames = 48;
    Engine slower(timing, true);
    const auto nearest = [&](const QImage &target) {
        int closest = -1;
        qint64 best = std::numeric_limits<qint64>::max();
        for (int frame = 0; frame < 55; ++frame) {
            const auto reference = original.seek(frame);
            qint64 distance = 0;
            for (int y = 8; y < target.height(); y += 16) {
                for (int x = 8; x < target.width(); x += 16) {
                    const auto a = reference.pixelColor(x, y);
                    const auto b = target.pixelColor(x, y);
                    distance += abs(a.red() - b.red()) + abs(a.green() - b.green()) + abs(a.blue() - b.blue());
                }
            }
            if (distance < best) {
                closest = frame;
                best = distance;
            }
        }
        return closest;
    };
    const auto fast = faster.seek(10);
    const auto slow = slower.seek(12);
    if (!faster.error().isEmpty() || !slower.error().isEmpty() || fast.isNull() || slow.isNull()
        || original.seek(32) != fast || original.seek(12) != slow) {
        error = QStringLiteral("Timewarp selected frames %1 and %2, expected 32 and 12. %3 %4")
                    .arg(fast.isNull() ? -1 : nearest(fast)).arg(slow.isNull() ? -1 : nearest(slow))
                    .arg(faster.error(), slower.error());
        return false;
    }
    return true;
}

bool proveTracks(const QDir &folder, Project project, QString &error)
{
    const auto secondBed = inspectMedia(folder.filePath("second-bed.wav"), error);
    if (!secondBed || !project.addTrack(Kind::Audio) || !project.addTrack(Kind::Video))
        return false;
    const auto rows = project.tracks();
    const int v3 = rows[1].id, a2 = rows.last().id;
    project.assets.append(*secondBed);
    project.clips.append({newId(), 0, v3, 10, 0, 10});
    project.clips.append({newId(), 3, a2, 0, 0, 30});
    if (project.canPlace({newId(), 0, a2, 30, 0, 10})
        || project.canPlace({newId(), 2, v3, 0, 0, 10})
        || project.canPlace({newId(), 0, v3, 15, 0, 10})
        || project.canPlace({newId(), 0, 99, 0, 0, 10})) {
        error = "Invalid placement accepted on an additional or missing track.";
        return false;
    }

    Engine preview(project, true);
    const auto center = [&](int frame) {
        const auto image = preview.seek(frame);
        return image.isNull() ? QColor{} : image.pixelColor(image.width() / 2, image.height() / 2);
    };
    if (center(9).blue() < 220 || center(10).red() < 220
        || center(19).red() < 220 || center(20).blue() < 220) {
        error = "V3 did not cover V2 for exactly its ten frames.";
        return false;
    }
    std::atomic_bool cancel = false;
    Engine render(project, false);
    Engine speech(project, false);
    if (!render.exportVideo(folder.filePath("tracks.mp4"), cancel, [](int) {}, error)
        || !speech.exportSpeechWav(folder.filePath("tracks.wav"), cancel, error))
        return false;

    project.clips.append({newId(), -1, Track::Titles, 0, 0, 36, 100, "Hidden title"});
    if (!project.setTrackVisible(v3, false) || !project.setTrackVisible(a2, false)
        || !project.setTrackVisible(Track::Titles, false) || project.setTrackVisible(99, false)
        || project.setTrackVisible(a2, false)) {
        error = "Track visibility accepted an invalid change or rejected a valid one.";
        return false;
    }
    Engine filtered(project, true);
    if (filtered.seek(15) != preview.seek(9) || project.duration() != 36) {
        error = "Hidden tracks changed the duration or covered the lower video.";
        return false;
    }
    Engine filteredRender(project, VideoExport{.resolution = 360});
    Engine filteredSpeech(project, true);
    return filteredRender.exportVideo(folder.filePath("filtered.mp4"), cancel, [](int) {}, error)
        && filteredSpeech.exportSpeechWav(folder.filePath("filtered.wav"), cancel, error);
}

bool proveCrossfade(const QDir &folder, QString &error)
{
    Project project;
    for (const auto &name : {"first-av.mp4", "second-av.mp4", "bed.wav", "second-bed.wav"}) {
        const auto asset = inspectMedia(folder.filePath(name), error);
        if (!asset)
            return false;
        project.assets.append(*asset);
    }
    // Insert out of order, with different source trims. Frames 18 through 29 are shared.
    project.clips = {{newId(), 1, Track::Video, 18, 9, 30},
                     {newId(), 0, Track::Video, 0, 5, 30}};
    auto &incoming = project.clips[0];
    if (project.canPlace(incoming)) {
        error = "Unmarked overlap was accepted.";
        return false;
    }
    incoming.crossfade = 12;
    const auto saved = folder.filePath("crossfade.cutkind");
    Project reopened;
    if (!project.save(saved, error) || !Project::load(saved, reopened, error)
        || reopened.clips != project.clips || reopened.duration() != 48) {
        error = "Crossfade did not round-trip.";
        return false;
    }
    Engine preview(reopened, true);
    const auto center = [&](int frame) {
        const auto image = preview.seek(frame);
        return image.isNull() ? QColor{} : image.pixelColor(image.width() / 2, image.height() / 2);
    };
    const auto middle = center(24), first = center(18), end = center(29), after = center(30);
    if (!preview.error().isEmpty() || first.red() < 225 || first.blue() > 20
        || middle.red() < 105 || middle.blue() < 105 || end.blue() < 210 || after.blue() < 225
        || center(24) != middle || center(47).blue() < 225) {
        error = QStringLiteral("Crossfade preview: %1, %2, %3, %4. %5")
                    .arg(first.name(), middle.name(), end.name(), after.name(), preview.error());
        return false;
    }
    std::atomic_bool cancel = false;
    Engine render(reopened, false);
    if (!render.exportVideo(folder.filePath("crossfade.mp4"), cancel, [](int) {}, error))
        return false;
    for (auto &clip : reopened.clips) {
        clip.track = Track::Audio;
        clip.asset += 2;
    }
    Engine speech(reopened, false);
    if (!speech.exportSpeechWav(folder.filePath("crossfade.wav"), cancel, error))
        return false;

    incoming.crossfade = 11;
    if (!project.save(folder.filePath("invalid-crossfade.cutkind"), error))
        return false;
    if (Project::load(folder.filePath("invalid-crossfade.cutkind"), reopened, error)) {
        error = "Mismatched crossfade length was accepted.";
        return false;
    }
    error.clear();
    return true;
}

bool proveEffects(const QDir &folder, const Asset &bed, QString &error)
{
    const auto still = [&](const QString &name, QSize size, const QColor &color) {
        const auto path = folder.filePath(name);
        QImage image(size, QImage::Format_RGB32);
        image.fill(color);
        if (!image.save(path))
            return QString{};
        return path;
    };
    const auto red = still("base-red.png", {180, 320}, Qt::red);
    const auto blue = still("wide-blue.png", {320, 180}, Qt::blue);
    if (red.isEmpty() || blue.isEmpty()) {
        error = "Could not write effect test images.";
        return false;
    }

    Project project;
    project.assets = {{red, Kind::Image, maxFrames}, {blue, Kind::Image, maxFrames}, bed};
    project.clips = {{newId(), 0, Track::Video, 0, 0, 30},
                     {newId(), 1, Track::UpperVideo, 0, 5, 30},
                     {newId(), 2, Track::Audio, 0, 5, 30}};
    if (!proveTracks(folder, project, error))
        return false;
    project.clips[1].effects.fill = true;
    project.clips[1].effects.fadeIn = 10;
    project.clips[2].effects.fadeIn = 10;
    project.clips[2].effects.fadeOut = 10;
    const auto saved = folder.filePath("effects.cutkind");
    Project reopened;
    if (!project.save(saved, error) || !Project::load(saved, reopened, error)
        || reopened.clips != project.clips) {
        error = "Clip effects did not round-trip.";
        return false;
    }

    const auto sample = [](Engine &engine, int frame, int x = 50, int y = 50) {
        const auto image = engine.seek(frame);
        return image.isNull() ? QColor{} : image.pixelColor(image.width() * x / 100, image.height() * y / 100);
    };
    Project stills;
    stills.assets = reopened.assets;
    stills.clips = {{newId(), 0, Track::Video, 0, 0, 30},
                    {newId(), 1, Track::Video, 20, 5, 30},
                    {newId(), 0, Track::Video, 40, 0, 30}};
    stills.clips[1].effects.fill = true;
    stills.clips[1].crossfade = stills.clips[2].crossfade = 10;
    Engine chain(stills, true);
    const auto firstMix = sample(chain, 25, 50, 10);
    for (const int frame : {45, 25, 45}) {
        const auto mix = sample(chain, frame, 50, 10);
        if (mix.red() < 105 || mix.blue() < 105 || mix.green() > 20 || mix != firstMix) {
            error = QStringLiteral("Inconsistent still crossfade at frame %1: %2, %3.")
                        .arg(frame).arg(firstMix.name(), mix.name());
            return false;
        }
    }
    Engine transition(reopened, true);
    const auto first = sample(transition, 0);
    const auto middle = sample(transition, 5);
    const auto filled = sample(transition, 12, 50, 10);
    if (first.red() < 220 || first.blue() > 20 || middle.red() < 95 || middle.blue() < 95
        || filled.blue() < 220 || filled.red() > 20) {
        error = QStringLiteral("Dissolve or fill produced wrong colors: %1, %2, %3.")
                    .arg(first.name(), middle.name(), filled.name());
        return false;
    }

    std::atomic_bool cancel = false;
    Engine render(reopened, false);
    if (!render.exportVideo(folder.filePath("effects.mp4"), cancel, [](int) {}, error))
        return false;

    reopened.clips[1].effects.transition = Transition::FadeThroughBlack;
    Engine dip(reopened, true);
    const auto black = sample(dip, 0);
    if (black.red() > 20 || black.green() > 20 || black.blue() > 20) {
        error = QStringLiteral("Fade through black started at %1.").arg(black.name());
        return false;
    }

    auto &effects = reopened.clips[1].effects;
    effects = {};
    effects.framing = {{5, -35, 0, 80}, {25, 35, 0, 80}};
    Engine animated(reopened, true);
    if (sample(animated, 0, 25).blue() < 220 || sample(animated, 10, 50).blue() < 220
        || sample(animated, 20, 75).blue() < 220 || sample(animated, 20, 25).red() < 220) {
        error = "Framing keyframes did not interpolate over the trimmed clip.";
        return false;
    }

    return true;
}

bool proveImageAdjustments(const QDir &folder, const Asset &video, QString &error)
{
    const auto path = folder.filePath("adjustment-still.png");
    QImage still(320, 180, QImage::Format_RGBA8888);
    for (int y = 0; y < still.height(); ++y) {
        for (int x = 0; x < still.width(); ++x) {
            const int gray = x < 240 ? 72 : 180;
            still.setPixelColor(x, y, QColor(gray, gray, gray, x < 160 ? 0 : 255));
        }
    }
    if (!still.save(path)) {
        error = "Could not write the transparent adjustment fixture.";
        return false;
    }

    Project project;
    project.vertical = false;
    project.assets = {video, {path, Kind::Image, maxFrames}};
    project.clips = {{newId(), 0, Track::Video, 0, 5, 30},
                     {newId(), 1, Track::UpperVideo, 0, 8, 10},
                     {newId(), 1, Track::UpperVideo, 10, 8, 10},
                     {newId(), 0, Track::UpperVideo, 20, 5, 10}};
    project.clips[2].effects.imageAdjustments = {20, 65, 0};
    project.clips[3].effects.imageAdjustments.saturation = -100;
    const auto saved = folder.filePath("adjustments.cutkind");
    Project loaded;
    if (!project.save(saved, error) || !Project::load(saved, loaded, error) || loaded.clips != project.clips) {
        error = "Image adjustments did not round-trip.";
        return false;
    }

    Engine preview(loaded, true);
    const auto neutral = preview.seek(5);
    const auto adjusted = preview.seek(15);
    const auto desaturated = preview.seek(25);
    if (neutral.isNull() || adjusted.isNull() || desaturated.isNull()) {
        error = "Could not render the image adjustment preview.";
        return false;
    }
    const auto sample = [](const QImage &image, int eighth) {
        return image.pixelColor(image.width() * eighth / 8, image.height() / 2);
    };
    const auto lower = sample(adjusted, 3);
    const auto dark = sample(adjusted, 5);
    const auto light = sample(adjusted, 7);
    const auto mono = sample(desaturated, 4);
    if (lower.red() < 220 || lower.green() > 20 || lower.blue() > 20
        || std::abs(dark.red() - sample(neutral, 5).red()) > 20
        || light.red() < sample(neutral, 7).red() + 40
        || mono.red() > 180 || mono.red() < 25 || std::abs(mono.red() - mono.green()) > 5
        || std::abs(mono.green() - mono.blue()) > 5) {
        error = QStringLiteral("Unexpected adjustment preview: transparent %1, dark %2, light %3, video %4.")
                    .arg(lower.name(), dark.name(), light.name(), mono.name());
        return false;
    }

    std::atomic_bool cancel = false;
    Engine render(loaded, false);
    return render.exportVideo(folder.filePath("adjustments.mp4"), cancel, [](int) {}, error);
}

int main(int argc, char **argv)
{
    QApplication app(argc, argv);
    const auto args = app.arguments();
    if (args.size() != 6)
        return 2;
    QString error;
    const auto fail = [&] {
        QTextStream(stderr) << error << Qt::endl;
        return 1;
    };
    if (!startEngine(error))
        return fail();
    const auto motion = inspectMedia(args[5], error);
    if (!motion || !proveSpeed(*motion, error))
        return fail();

    Project project;
    for (int argument = 1; argument <= 3; ++argument) {
        const auto asset = inspectMedia(args[argument], error);
        if (!asset || asset->frames < 60)
            return fail();
        project.assets.append(*asset);
    }
    project.clips = {{newId(), 0, Track::Video, 0, 12, 30},
                     {newId(), 1, Track::Video, 30, 15, 30},
                     {newId(), 2, Track::Audio, 0, 0, 60}};
    const QDir folder(args[4]);
    const auto file = folder.filePath("proof.cutkind");
    if (!project.save(file, error))
        return fail();
    Project reopened;
    if (!Project::load(file, reopened, error) || reopened.clips != project.clips)
        return fail();
    Engine preview(reopened, true);
    Engine render(reopened, false);
    if (!(error = preview.error()).isEmpty() || !(error = render.error()).isEmpty())
        return fail();
    if (!preview.seek(29).save(folder.filePath("before.png"))
        || !preview.seek(30).save(folder.filePath("after.png"))) {
        error = "Scrubbed frames could not be saved.";
        return fail();
    }
    std::atomic_bool cancel = false;
    if (!render.exportVideo(folder.filePath("proof.mp4"), cancel, [](int) {}, error))
        return fail();
    Project layered = reopened;
    layered.vertical = false;
    layered.clips[1].track = Track::UpperVideo;
    layered.clips[1].start = 0;
    Engine noTitle(layered, true);
    const auto upperFrame = noTitle.seek(12);
    layered.clips.append({newId(), -1, Track::Titles, 4, 0, 20, 100, "Cutkind"});
    Engine titlePreview(layered, true);
    const auto titledFrame = titlePreview.seek(12);
    if (upperFrame.isNull() || titledFrame.isNull()
        || upperFrame.pixelColor(upperFrame.width() / 2, upperFrame.height() / 2)
            != titledFrame.pixelColor(titledFrame.width() / 2, titledFrame.height() / 2)
        || upperFrame == titledFrame || titlePreview.seek(26) != noTitle.seek(26)) {
        error = "The title did not overlay the upper video for its selected duration.";
        return fail();
    }
    Engine landscape(layered, false);
    if (!landscape.exportVideo(folder.filePath("landscape.mp4"), cancel, [](int) {}, error))
        return fail();
    if (!titledFrame.save(folder.filePath("overlay.png")))
        return fail();
    if (!proveCrossfade(folder, error) || !proveEffects(folder, reopened.assets[2], error)
        || !proveImageAdjustments(folder, reopened.assets[0], error))
        return fail();
    return 0;
}
