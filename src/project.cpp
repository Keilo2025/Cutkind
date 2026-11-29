// SPDX-License-Identifier: GPL-3.0-or-later
#include "project.h"

#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QSaveFile>
#include <QSet>
#include <QUuid>
#include <algorithm>
#include <cmath>

namespace cutkind {
namespace {
constexpr qint64 maxProjectBytes = 16 * 1024 * 1024;

QJsonObject saveEffects(const ClipEffects &effects)
{
    QJsonArray keys;
    for (const auto &key : effects.framing)
        keys.append(QJsonObject{{"frame", key.frame}, {"x", key.x}, {"y", key.y}, {"zoom", key.zoom}});
    QJsonObject fields{{"speed", effects.speed}, {"fadeIn", effects.fadeIn}, {"fadeOut", effects.fadeOut},
                       {"fadeAudio", effects.fadeAudio}, {"fill", effects.fill},
                       {"transition", int(effects.transition)}, {"framing", keys}};
    const auto &adjustments = effects.imageAdjustments;
    if (adjustments != ImageAdjustments{}) {
        fields.insert("imageAdjustments", QJsonObject{{"brightness", adjustments.brightness},
                                                     {"contrast", adjustments.contrast},
                                                     {"saturation", adjustments.saturation}});
    }
    return fields;
}

bool readEffects(const QJsonValue &value, ClipEffects &effects)
{
    const auto fields = value.toObject();
    const int transition = fields["transition"].toInt(-1);
    if (transition < 0 || transition > int(Transition::FadeThroughBlack)
        || !fields["framing"].isArray() || !fields["fill"].isBool() || !fields["fadeAudio"].isBool())
        return false;
    effects.speed = fields["speed"].toInt(-1);
    effects.fadeIn = fields["fadeIn"].toInt(-1);
    effects.fadeOut = fields["fadeOut"].toInt(-1);
    effects.fadeAudio = fields["fadeAudio"].toBool();
    effects.fill = fields["fill"].toBool();
    effects.transition = Transition(transition);
    if (fields.contains("imageAdjustments")) {
        const auto adjustments = fields["imageAdjustments"].toObject();
        effects.imageAdjustments = {adjustments["brightness"].toInt(101),
                                    adjustments["contrast"].toInt(101),
                                    adjustments["saturation"].toInt(101)};
    }
    for (const auto &value : fields["framing"].toArray()) {
        const auto key = value.toObject();
        effects.framing.append({key["frame"].toInt(-1), key["x"].toInt(101),
                                key["y"].toInt(101), key["zoom"].toInt(-1)});
    }
    return true;
}
}

QString newId() { return QUuid::createUuid().toString(QUuid::WithoutBraces); }

bool ImageAdjustments::isValid() const
{
    const auto inRange = [](int value) { return value >= -100 && value <= 100; };
    return inRange(brightness) && inRange(contrast) && inRange(saturation);
}

FramingKey ClipEffects::framingAt(int frame) const
{
    if (framing.isEmpty())
        return {frame};
    const auto right = std::ranges::upper_bound(framing, frame, {}, &FramingKey::frame);
    if (right == framing.begin())
        return {frame, right->x, right->y, right->zoom};
    const auto &left = *(right - 1);
    if (right == framing.end())
        return {frame, left.x, left.y, left.zoom};
    const double amount = double(frame - left.frame) / (right->frame - left.frame);
    return {frame, int(std::lround(std::lerp(left.x, right->x, amount))),
            int(std::lround(std::lerp(left.y, right->y, amount))),
            int(std::lround(std::lerp(left.zoom, right->zoom, amount)))};
}

int Project::duration() const
{
    int result = 0;
    for (const auto &clip : clips)
        result = std::max(result, clip.end());
    return result;
}

int Project::sourceLimit(const Clip &clip) const
{
    if (clip.asset < 0)
        return maxFrames;
    return std::clamp(assets.at(clip.asset).frames * 100 / clip.effects.speed, 1, maxFrames);
}

bool Project::canPlace(const Clip &clip) const
{
    if (clip.start < 0 || clip.start > maxFrames || clip.in < 0 || clip.in > maxFrames
        || clip.frames < 1 || clip.frames > maxFrames - clip.start
        || clip.asset < -1 || clip.asset >= assets.size()
        || clip.volume < 0 || clip.volume > 200
        || clip.effects.speed < 25 || clip.effects.speed > 400
        || clip.effects.fadeIn < 0 || clip.effects.fadeIn > maxFrames
        || clip.effects.fadeOut < 0 || clip.effects.fadeOut > maxFrames
        || clip.effects.framing.size() > 5000 || !clip.effects.imageAdjustments.isValid()
        || ((clip.asset == -1 || clip.track == Track::Audio)
            && clip.effects.imageAdjustments != ImageAdjustments{}))
        return false;

    int previousKey = -1;
    for (const auto &key : clip.effects.framing) {
        if (key.frame <= previousKey || key.frame >= maxFrames || key.x < -100 || key.x > 100
            || key.y < -100 || key.y > 100 || key.zoom < 25 || key.zoom > 400)
            return false;
        previousKey = key.frame;
    }

    if (clip.asset == -1) {
        if (clip.track != Track::Titles || clip.text.trimmed().isEmpty() || clip.text.size() > 500)
            return false;
        if (clip.effects.speed != 100)
            return false;
    } else {
        const auto kind = assets.at(clip.asset).kind;
        if (clip.track == Track::Titles || (clip.track == Track::Audio) != (kind == Kind::Audio))
            return false;
        if ((kind == Kind::Image && clip.effects.speed != 100)
            || (kind == Kind::Audio && (clip.effects.fill || !clip.effects.framing.isEmpty())))
            return false;
    }

    if (clip.frames > sourceLimit(clip) - clip.in)
        return false;

    for (const auto &existing : clips) {
        if (existing.id != clip.id && existing.track == clip.track
            && existing.start < clip.end() && clip.start < existing.end())
            return false;
    }
    return true;
}

bool Project::save(const QString &path, QString &error, const QString &original) const
{
    QJsonArray media, timeline, subtitles;
    for (const auto &asset : assets)
        media.append(QJsonObject{{"path", asset.path}, {"kind", int(asset.kind)}, {"frames", asset.frames}});
    for (const auto &clip : clips) {
        timeline.append(QJsonObject{{"id", clip.id}, {"asset", clip.asset}, {"track", int(clip.track)},
                                   {"start", clip.start}, {"in", clip.in}, {"frames", clip.frames},
                                   {"volume", clip.volume}, {"text", clip.text},
                                   {"effects", saveEffects(clip.effects)}});
    }
    for (const auto &cue : captions) {
        subtitles.append(QJsonObject{{"id", cue.id}, {"start", cue.start},
                                     {"frames", cue.frames}, {"text", cue.text}});
    }
    QJsonObject data{{"format", "cutkind"}, {"version", 3}, {"fps", fps}, {"vertical", vertical},
                     {"assets", media}, {"clips", timeline}, {"captions", subtitles},
                     {"captionStyle", int(captionStyle)}, {"showCaptions", showCaptions}};
    if (!original.isEmpty())
        data.insert("original", original);
    const auto contents = QJsonDocument(data).toJson();
    if (contents.size() > maxProjectBytes) {
        error = QStringLiteral("This project exceeds the 16 MB project limit.");
        return false;
    }
    QSaveFile file(path);
    if (!file.open(QIODevice::WriteOnly) || file.write(contents) != contents.size() || !file.commit()) {
        error = file.errorString();
        return false;
    }
    return true;
}

bool Project::load(const QString &path, Project &project, QString &error, QString *original)
{
    QFile file(path);
    if (!file.open(QIODevice::ReadOnly)) {
        error = file.errorString();
        return false;
    }
    if (file.size() > maxProjectBytes) {
        error = QStringLiteral("This project exceeds the 16 MB project limit.");
        return false;
    }
    const auto root = QJsonDocument::fromJson(file.readAll()).object();
    const int version = root["version"].toInt();
    if (root["format"] != QStringLiteral("cutkind") || version < 1 || version > 3
        || root["fps"].toInt() != fps || !root["vertical"].isBool()
        || !root["assets"].isArray() || !root["clips"].isArray()) {
        error = QStringLiteral("Unsupported or damaged Cutkind project.");
        return false;
    }
    Project result;
    result.vertical = root["vertical"].toBool();
    error = QStringLiteral("This project contains invalid media or timeline entries.");
    QSet<QString> ids;
    for (const auto &value : root["assets"].toArray()) {
        const auto object = value.toObject();
        const auto location = object["path"].toString();
        const auto kind = object["kind"].toInt(-1);
        const auto frames = object["frames"].toInt();
        if (!QDir::isAbsolutePath(location) || location.contains(QChar::Null)
            || kind < 0 || kind > int(Kind::Image) || frames < 1 || frames > maxFrames)
            return false;
        result.assets.append({location, Kind(kind), frames});
    }
    for (const auto &value : root["clips"].toArray()) {
        const auto object = value.toObject();
        const auto track = object["track"].toInt(-1);
        if (track < 0 || track > int(Track::Titles))
            return false;
        Clip clip{object["id"].toString(), object["asset"].toInt(-2), Track(track),
                  object["start"].toInt(-1), object["in"].toInt(-1), object["frames"].toInt(),
                  object["volume"].toInt(-1), object["text"].toString()};
        if ((version >= 3 && !readEffects(object["effects"], clip.effects))
            || clip.id.isEmpty() || ids.contains(clip.id) || !result.canPlace(clip))
            return false;
        ids.insert(clip.id);
        result.clips.append(clip);
    }
    if (version >= 2) {
        const int style = root["captionStyle"].toInt(-1);
        if (style < 0 || style > int(CaptionStyle::Punch) || !root["captions"].isArray()
            || !root["showCaptions"].isBool()) {
            error = QStringLiteral("This project contains invalid caption settings.");
            return false;
        }
        result.captionStyle = CaptionStyle(style);
        result.showCaptions = root["showCaptions"].toBool();
        for (const auto &value : root["captions"].toArray()) {
            const auto cue = value.toObject();
            result.captions.append({cue["id"].toString(), cue["start"].toInt(-1),
                                    cue["frames"].toInt(), cue["text"].toString()});
        }
        if (!validateCaptions(result.captions, error))
            return false;
    }
    project = std::move(result);
    if (original)
        *original = root["original"].toString();
    error.clear();
    return true;
}

}
