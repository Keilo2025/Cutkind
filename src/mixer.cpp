// SPDX-License-Identifier: GPL-3.0-or-later
#include "mixer.h"
#include "project.h"

#include <Mlt.h>
#include <QCache>
#include <QDateTime>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <algorithm>
#include <cmath>
#include <memory>

namespace cutkind {
namespace {
bool percent(int n) { return n >= 0 && n <= 100; }

// Decode only the used source interval, retaining RMS levels, never PCM.
// Rebuilding the preview after a fader edit can reuse the same analysis.
QVector<float> levelsFor(Mlt::Profile &profile, const QString &path, const Clip &clip)
{
    const QFileInfo file(path);
    static thread_local QCache<QString, QVector<float>> cache(4 * maxFrames);
    auto key = QStringLiteral("%1:%2:%3:%4:%5:%6").arg(file.lastModified().toMSecsSinceEpoch())
        .arg(file.size()).arg(clip.effects.speed).arg(clip.in).arg(clip.frames).arg(path);
    if (clip.timing.active())
        key += QString::fromUtf8(QJsonDocument(clip.timing.json()).toJson(QJsonDocument::Compact));
    if (const auto cached = cache.object(key))
        return *cached;
    auto resource = QByteArray("avformat:") + QFile::encodeName(path);
    if (clip.effects.speed != 100)
        resource.prepend("timewarp:" + QByteArray::number(clip.effects.speed / 100.) + ':');
    Mlt::Producer reader(profile, "loader-nogl", resource.constData());
    if (!reader.is_valid())
        return {};
    reader.set("video_index", -1);
    reader.set("vstream", -1);
    if (!applyTiming(reader, profile, clip.timing))
        return {};
    reader.seek(clip.in);
    QVector<float> levels(clip.frames);
    for (auto &level : levels) {
        std::unique_ptr<Mlt::Frame> frame(reader.get_frame());
        if (!frame || !frame->is_valid())
            return {};
        int rate = 48000, channels = 2, samples = rate / fps;
        auto format = mlt_audio_f32le;
        const auto data = static_cast<float *>(frame->get_audio(format, rate, channels, samples));
        if (!data || format != mlt_audio_f32le || samples <= 0 || channels <= 0)
            return {};
        double energy = 0;
        for (int s = 0; s < samples * channels; ++s)
            energy += data[s] * data[s];
        level = std::sqrt(energy / (samples * channels));
    }
    cache.insert(key, new QVector<float>(levels), levels.size());
    return levels;
}
}

double TrackMix::gain(int frame, int first, int end) const
{
    double automation = 100;
    if (!keys.isEmpty()) {
        const auto right = keys.lowerBound(frame);
        if (right == keys.cend())
            automation = keys.last();
        else if (right == keys.cbegin())
            automation = right.value();
        else {
            const auto left = std::prev(right);
            automation = std::lerp(double(left.value()), double(right.value()),
                                   double(frame - left.key()) / (right.key() - left.key()));
        }
    }
    const double rise = fadeIn ? double(frame - first) / fadeIn : 1;
    const double fall = fadeOut ? double(end - frame) / fadeOut : 1;
    return volume * automation / 10000. * std::clamp(std::min(rise, fall), 0., 1.);
}

QJsonObject TrackMix::json() const
{
    QJsonArray points;
    for (auto it = keys.cbegin(); it != keys.cend(); ++it)
        points.append(QJsonObject{{"frame", it.key()}, {"volume", it.value()}});
    return {{"volume", volume}, {"bus", bus}, {"noise", noise}, {"speech", speech},
            {"fadeIn", fadeIn}, {"fadeOut", fadeOut}, {"keys", points}};
}

bool TrackMix::read(const QJsonObject &data)
{
    volume = data["volume"].toInt(-1);
    noise = data["noise"].toInt(-1);
    speech = data["speech"].toBool();
    bus = data["bus"].toString();
    fadeIn = data["fadeIn"].toInt(-1);
    fadeOut = data["fadeOut"].toInt(-1);
    if (!percent(volume) || !percent(noise) || !data["speech"].isBool()
        || (bus != "direct" && bus != "dialogue" && bus != "music" && bus != "effects")
        || fadeIn < 0 || fadeIn > 300 || fadeOut < 0 || fadeOut > 300 || !data["keys"].isArray())
        return false;
    keys.clear();
    for (const QJsonValue point : data["keys"].toArray()) {
        const int frame = point["frame"].toInt(-1), level = point["volume"].toInt(-1);
        if (frame < 0 || frame >= maxFrames || !percent(level) || keys.size() >= maxEffectKeys
            || (!keys.isEmpty() && keys.lastKey() >= frame))
            return false;
        keys.insert(frame, level);
    }
    return true;
}

int Mixer::level(const QString &bus) const
{
    if (bus == "music") return music;
    if (bus == "dialogue") return dialogue;
    if (bus == "effects") return effects;
    return 100;
}

QJsonObject Mixer::json() const
{
    QJsonObject routes;
    for (auto it = tracks.cbegin(); it != tracks.cend(); ++it)
        routes.insert(QString::number(it.key()), it->json());
    return {{"dialogue", dialogue}, {"music", music}, {"effects", effects}, {"duck", duck}, {"tracks", routes}};
}

bool Mixer::read(const QJsonObject &data, const Project &project)
{
    dialogue = data["dialogue"].toInt(-1);
    music = data["music"].toInt(-1);
    effects = data["effects"].toInt(-1);
    duck = data["duck"].toInt(-1);
    if (!percent(dialogue) || !percent(music) || !percent(effects) || !percent(duck)
        || !data["tracks"].isObject())
        return false;
    tracks.clear();
    const auto routes = data["tracks"].toObject();
    for (auto it = routes.begin(); it != routes.end(); ++it) {
        int id = it.key().toInt();
        TrackMix track;
        if (QString::number(id) != it.key() || !project.hasTrack(id)
            || project.trackKind(id) == Kind::Title || !track.read(it.value().toObject()))
            return false;
        if (track != TrackMix{})
            tracks.insert(id, track);
    }
    return true;
}

// Soft gate below -36 dBFS, with one frame of lookahead and a six-frame
// release. Speech also tames peaks above -18 dBFS at 2:1.
QVector<float> cleanupGain(const QVector<float> &levels, const TrackMix &track)
{
    QVector<float> result(levels.size() + 1, 1.f);
    double envelope = 0;
    for (int i = 0; i < levels.size(); ++i) {
        envelope = std::max({envelope * .84, double(levels[i]), double(levels.value(i + 1))});
        const double open = std::clamp((envelope - .003) / .013, 0., 1.);
        const double reduction = std::max(track.noise, track.speech ? 60 : 0) / 100.;
        const double compression = track.speech && envelope > .125 ? std::sqrt(.125 / envelope) : 1;
        result[i] = (1 - reduction * (1 - open)) * compression;
    }
    if (!levels.isEmpty())
        result.last() = result[levels.size() - 1];
    return result;
}

void markDialogue(QVector<float> &activity, int frame)
{
    for (int i = std::max(0, frame - 3); i <= std::min<int>(activity.size() - 1, frame + 10); ++i) {
        const float strength = i < frame ? 1 - (frame - i) / 3.f : 1 - std::max(0, i - frame - 1) / 9.f;
        activity[i] = std::max(activity[i], strength);
    }
}

QMap<QString, QVector<float>> mixCurves(const Project &project, Mlt::Profile &profile, QString &error)
{
    const auto &mix = project.mixer;
    QMap<QString, QVector<float>> curves;
    if (mix.tracks.isEmpty())
        return curves;
    QMap<int, int> first, end;
    for (const auto &c : project.clips) {
        if (c.supportsAudio(project.clipKind(c))) {
            first[c.track] = std::min(first.value(c.track, maxFrames), c.start);
            end[c.track] = std::max(end.value(c.track), c.end());
        }
    }
    QVector<float> activity(mix.duck ? project.duration() + 1 : 0);
    for (const auto &c : project.clips) {
        if (!project.trackVisible(c.track) || !mix.tracks.contains(c.track)
            || !c.volume || !c.supportsAudio(project.clipKind(c)))
            continue;
        const auto &track = mix.tracks.constFind(c.track).value();
        const bool detect = mix.duck && track.bus == "dialogue" && mix.dialogue;
        const bool clean = track.noise || track.speech;
        QVector<float> levels;
        if (clean || detect) {
            const auto &path = project.assets[c.asset].path;
            if (!QFileInfo(path).isReadable())
                continue; // Normal missing-media handling in Engine.
            levels = levelsFor(profile, path, c);
            if (levels.isEmpty()) {
                error = QStringLiteral("Cannot analyse audio in %1.").arg(QFileInfo(path).fileName());
                return {};
            }
        }
        auto gains = clean ? cleanupGain(levels, track) : QVector<float>(c.frames + 1, 1.f);
        const bool audioOnly = project.clipKind(c) == Kind::Audio;
        const int in = c.effects.audioIn(audioOnly), out = c.effects.audioOut(audioOnly);
        for (int i = 0; i <= c.frames; ++i) {
            gains[i] *= track.gain(c.start + i, first[c.track], end[c.track]) * mix.level(track.bus) / 100.;
            if (detect && i < c.frames) {
                const double fade = std::min({1., in ? (i + .5) / in : 1., out ? (c.frames - i - .5) / out : 1.});
                if (levels[i] * gains[i] * c.volume / 100. * fade >= .016)
                    markDialogue(activity, c.start + i);
            }
        }
        curves.insert(c.id, std::move(gains));
    }
    if (mix.duck) {
        for (const auto &c : project.clips) {
            if (mix.tracks.value(c.track).bus != "music" || !curves.contains(c.id))
                continue;
            auto &curve = curves[c.id];
            for (int i = 0; i <= c.frames; ++i)
                curve[i] *= 1 - activity[c.start + i] * mix.duck / 100.;
        }
    }
    return curves;
}
}
