// SPDX-License-Identifier: GPL-3.0-or-later
#include "engine.h"

#include <QApplication>
#include <QDir>
#include <QFile>
#include <QSet>
#include <QTextStream>

using namespace cutkind;

int main(int argc, char **argv)
{
    QApplication app(argc, argv);
    const QDir dir(app.arguments().at(1));
    QString error;
    const auto fail = [&](const QString &message) {
        QTextStream(stderr) << message << " " << error << Qt::endl;
        return 1;
    };
    if (!startEngine(error))
        return fail("Engine unavailable.");
    Project project;
    project.vertical = false;
    QImage pattern(640, 360, QImage::Format_RGBA8888);
    for (int y = 0; y < pattern.height(); ++y)
        for (int x = 0; x < pattern.width(); ++x)
            pattern.setPixelColor(x, y, QColor(x % 256, (y * 2) % 256, (x * y) % 256));
    for (const auto &name : {"red.mp4", "blue.mp4"}) {
        const auto video = inspectMedia(dir.filePath(name), error);
        if (!video)
            return fail("Cannot read test video.");
        project.assets.append(*video);
    }
    const auto file = dir.filePath("pattern.png");
    if (!pattern.save(file))
        return fail("Could not create test media.");
    project.assets.append({file, Kind::Image, maxFrames});
    const auto audio = inspectMedia(dir.filePath("tone.wav"), error);
    if (!audio)
        return fail("Cannot read test tone.");
    error.clear();
    project.assets.append(*audio);
    project.clips = {{newId(), 2, Track::Video, 0, 7, 24}};
    auto &clip = project.clips[0];
    const auto original = Engine(project, true).seek(9);
    if (original.isNull())
        return fail("Missing reference frame.");
    QSet<QString> ids;
    for (const auto &spec : effectCatalog()) {
        if (ids.contains(spec.id))
            return fail("Duplicate effect.");
        ids.insert(spec.id);
        clip.effects.stack = {{spec.id, spec.initial}};
        if (spec.audioService) {
            clip.track = Track::Audio;
            clip.asset = 3;
            Engine render(project, false);
            std::atomic_bool cancel = false;
            if (!project.canPlace(clip)
                || !render.exportSpeechWav(dir.filePath(QString(spec.id) + ".wav"), cancel, error))
                return fail(QString("Cannot render %1.").arg(spec.id));
            clip.track = Track::Video;
            clip.asset = 2;
            continue;
        }
        Engine preview(project, true);
        const auto result = preview.seek(9);
        if (!project.canPlace(clip) || !preview.error().isEmpty() || result.isNull())
            return fail(QString("Invalid effect %1. %2").arg(spec.id, preview.error()));
        if (result == original)
            return fail(QString("Ineffective effect %1.").arg(spec.id));
        if (preview.seek(9) != result)
            return fail(QString("Unstable effect %1.").arg(spec.id));
    }
    clip.effects.stack = {{"mono", 100}, {"invert", 100, false}};
    if (Engine(project, true).seek(9) == original)
        return fail("Monochrome was not applied.");
    clip.effects.stack[0].enabled = false;
    if (Engine(project, true).seek(9) != original)
        return fail("Bypass changed the picture.");
    clip.effects.stack = {{"bass", 5}};
    if (project.canPlace(clip))
        return fail("Applied audio EQ to a still.");
    clip.effects.stack = {{"opacity", 101}};
    if (project.canPlace(clip))
        return fail("Accepted an invalid opacity.");

    clip.asset = 0;
    clip.effects.stack = {{"invert", 0, true, {{7, 0}, {17, 100}}}};
    Engine keyed(project, true);
    const auto start = keyed.seek(0).pixelColor(70, 70);
    const auto mid = keyed.seek(5).pixelColor(70, 70);
    const auto end = keyed.seek(10).pixelColor(70, 70);
    if (start.red() < 220 || end.red() > 30 || end.blue() < 220
        || std::abs(mid.red() - 128) > 5 || std::abs(mid.blue() - 128) > 5)
        return fail(QString("Bad effect interpolation %1 %2 %3").arg(start.name(), mid.name(), end.name()));

    project.clips = {{newId(), 0, Track::Video, 0, 4, 24},
                     {newId(), 1, Track::UpperVideo, 0, 7, 24}};
    project.clips.last().effects.blend = "screen";
    const auto screen = Engine(project, true).seek(8).pixelColor(90, 80);
    project.clips.last().effects.blend = "multiply";
    const auto multiply = Engine(project, true).seek(8).pixelColor(90, 80);
    if (screen.red() < 220 || screen.blue() < 220 || multiply.red() > 25 || multiply.blue() > 25)
        return fail(QString("Incorrect blend colors %1 %2.").arg(screen.name(), multiply.name()));
    auto &upper = project.clips.last().effects;
    upper.blend = "normal";
    upper.stack = {{"circleMask", 75}, {"opacity", 50}};
    const auto masked = Engine(project, true).seek(8);
    const auto center = masked.pixelColor(320, 180);
    const auto corner = masked.pixelColor(16, 16);
    if (corner.red() < 220 || corner.blue() > 20 || center.red() < 105 || center.blue() < 105)
        return fail(QString("Incorrect layer alpha %1 %2.").arg(corner.name(), center.name()));
    upper.stack = {{"blue", 50}};
    if (Engine(project, true).seek(8).pixelColor(320, 180).red() < 220)
        return fail("The blue key did not reveal the track below.");
    upper.stack.clear();
    upper.fadeIn = upper.fadeOut = 8;
    for (int index = int(Transition::FadeThroughWhite); index < int(Transition::Count); ++index) {
        upper.transition = Transition(index);
        Engine fade(project, true);
        const auto entering = fade.seek(4);
        const auto exiting = fade.seek(19);
        if (entering.isNull() || entering != exiting || fade.seek(10).pixelColor(80, 80).blue() < 220
            || entering == fade.seek(0) || entering == fade.seek(10))
            return fail("Clip animation failed for " + fadeStyle(upper.transition));
    }
    upper.transition = Transition::WipeRight;
    const auto wipe = Engine(project, true).seek(4);
    if (wipe.pixelColor(80, 80).blue() < 220 || wipe.pixelColor(560, 80).red() < 220)
        return fail("The clip wipe did not reveal the track below.");

    project.clips = {{newId(), 0, Track::Video, 0, 4, 24},
                     {newId(), 1, Track::Video, 12, 7, 24}};
    auto &incoming = project.clips[1];
    incoming.crossfade = 12;
    ids.clear();
    for (const auto &spec : transitionCatalog()) {
        incoming.mixStyle = spec.id;
        if (!project.canPlace(incoming) || ids.contains(spec.id))
            return fail(QString("Invalid transition %1.").arg(spec.id));
        ids.insert(spec.id);
        Engine preview(project, true);
        const int sample = incoming.mixStyle == "luma" ? 15 : 18;
        const auto middle = preview.seek(sample);
        const auto first = preview.seek(12);
        const auto last = preview.seek(23);
        const auto repeat = preview.seek(sample);
        if (!preview.error().isEmpty() || middle.isNull() || first.isNull() || last.isNull()
            || first.pixelColor(90, 80).red() < 220 || last.pixelColor(90, 80).blue() < 205
            || middle == first || middle == last || middle != repeat)
            return fail(QString("Bad transition %1. %2").arg(spec.id, preview.error()));
    }
    incoming.mixStyle = "wipeRight";
    incoming.easing = Easing::EaseIn;
    const auto eased = Engine(project, true).seek(18);
    if (eased.pixelColor(80, 100).blue() < 220 || eased.pixelColor(260, 100).red() < 220)
        return fail("Wipe easing or direction failed.");
    incoming.mixStyle = "unknown";
    Project restored;
    const auto filename = dir.filePath("library.cutkind");
    if (!project.save(filename, error) || Project::load(filename, restored, error))
        return fail("Accepted an unknown transition.");
    incoming.mixStyle = "wipeRight";
    incoming.easing = Easing::Linear;
    incoming.effects.stack = {{"unknown", 1}};
    if (!project.save(filename, error) || Project::load(filename, restored, error))
        return fail("Accepted an unknown effect.");

    incoming.effects.stack = {{"mono", 100}, {"invert", 100, false, {{7, 90}, {29, 0}}}};
    project.clips.append({newId(), 3, Track::Audio, 0, 0, 36});
    project.clips.last().effects.stack = {{"lowpass", 400}};
    if (!project.save(filename, error) || !Project::load(filename, restored, error)
        || project.clips != restored.clips)
        return fail("Effects and transitions did not round-trip.");
    Engine preview(restored, true);
    if (!preview.seek(18).save(dir.filePath("preview.png")))
        return fail("Cannot save preview.");
    std::atomic_bool cancel = false;
    Engine render(restored, false);
    if (!render.exportVideo(dir.filePath("library.mp4"), cancel, [](int) {}, error))
        return fail("Export failed.");
    // Two trimmed cuts at different frequencies. The cut runs from frame 24 to 42.
    project.clips = {{newId(), 3, Track::Audio, 0, 4, 42},
                     {newId(), 3, Track::Audio, 24, 7, 42}};
    auto &first = project.clips[0];
    auto &second = project.clips[1];
    first.effects.fadeIn = 12;
    second.effects.fadeOut = 12;
    second.effects.stack = {{"frequencyShift", 120}, {"room", 25}};
    second.crossfade = 18;
    for (const auto &spec : audioTransitionCatalog()) {
        second.mixStyle = spec.id;
        if (!project.save(filename, error) || !Project::load(filename, restored, error)
            || restored.clips != project.clips || restored.duration() != 66)
            return fail("Audio transition did not round-trip.");
        Engine mix(restored, false);
        if (!mix.exportSpeechWav(dir.filePath(QString("join-%1.wav").arg(spec.id)), cancel, error))
            return fail("Could not render audio transition.");
    }
    second.mixStyle = "wipeLeft";
    if (project.canPlace(second))
        return fail("An audio clip accepted a picture wipe.");
    project.clips = {{newId(), 0, Track::Video, 0, 4, 42}};
    project.clips[0].effects.soundOut = 30;
    if (!project.save(filename, error) || !Project::load(filename, restored, error)
        || restored.clips != project.clips || restored.clips[0].effects.fadeOut)
        return fail("A sound fade changed the picture fade.");
    QTextStream(stdout) << "Checked " << effectCatalog().size() << " effects and "
                        << transitionCatalog().size() << " transition styles." << Qt::endl;
    return 0;
}
