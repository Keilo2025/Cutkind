// SPDX-License-Identifier: GPL-3.0-or-later
#include "project.h"

#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QSaveFile>
#include <QUuid>
#include <algorithm>
#include <array>
#include <cmath>
#include <utility>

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
    if (effects.soundIn || effects.soundOut) {
        fields.insert("soundIn", effects.soundIn);
        fields.insert("soundOut", effects.soundOut);
    }
    const auto &adjustments = effects.imageAdjustments;
    if (adjustments != ImageAdjustments{}) {
        fields.insert("imageAdjustments", QJsonObject{{"brightness", adjustments.brightness},
                                                     {"contrast", adjustments.contrast},
                                                     {"saturation", adjustments.saturation}});
    }
    if (effects.grade != Grade{})
        fields.insert("grade", effects.grade.serialize());
    if (effects.blend != "normal")
        fields.insert("blend", effects.blend);
    if (!effects.stack.isEmpty()) {
        QJsonArray stack;
        for (const auto &effect : effects.stack) {
            QJsonObject entry{{"id", effect.id}, {"amount", effect.amount}, {"enabled", effect.enabled}};
            if (!effect.keys.isEmpty()) {
                QJsonArray keys;
                for (auto it = effect.keys.cbegin(); it != effect.keys.cend(); ++it)
                    keys.append(QJsonObject{{"frame", it.key()}, {"amount", it.value()}});
                entry.insert("keys", keys);
            }
            stack.append(entry);
        }
        fields.insert("stack", stack);
    }
    return fields;
}

bool readEffects(const QJsonValue &value, ClipEffects &effects, int version)
{
    const auto fields = value.toObject();
    const int transition = fields["transition"].toInt(-1);
    const int lastStyle = version < 6 ? int(Transition::FadeThroughBlack) : int(Transition::Count) - 1;
    if (transition < 0 || transition > lastStyle
        || !fields["framing"].isArray() || !fields["fill"].isBool() || !fields["fadeAudio"].isBool())
        return false;
    effects.speed = fields["speed"].toInt(-1);
    effects.fadeIn = fields["fadeIn"].toInt(-1);
    effects.fadeOut = fields["fadeOut"].toInt(-1);
    effects.fadeAudio = fields["fadeAudio"].toBool();
    if (fields.contains("soundIn") || fields.contains("soundOut")) {
        if (version < 9)
            return false;
        effects.soundIn = fields["soundIn"].toInt(-1);
        effects.soundOut = fields["soundOut"].toInt(-1);
    }
    effects.fill = fields["fill"].toBool();
    effects.transition = Transition(transition);
    if (version >= 6 && fields.contains("blend"))
        effects.blend = fields["blend"].toString();
    if (version >= 6 && fields.contains("stack")) {
        if (!fields["stack"].isArray() || fields["stack"].toArray().size() > maxEffects)
            return false;
        for (const auto &item : fields["stack"].toArray()) {
            const auto entry = item.toObject();
            if (!entry["enabled"].isBool())
                return false;
            Effect effect{entry["id"].toString(), entry["amount"].toInt(INT_MIN), entry["enabled"].toBool()};
            if (entry.contains("keys")) {
                if (!entry["keys"].isArray() || entry["keys"].toArray().size() > maxEffectKeys)
                    return false;
                for (const auto &key : entry["keys"].toArray()) {
                    const auto object = key.toObject();
                    const auto frame = object["frame"].toInt(-1);
                    if (!effect.keys.isEmpty() && frame <= effect.keys.lastKey())
                        return false;
                    effect.keys.insert(frame, object["amount"].toInt(INT_MIN));
                }
            }
            effects.stack.append(std::move(effect));
        }
    }
    if (fields.contains("grade") && (version < 12 || !effects.grade.read(fields["grade"].toObject())))
        return false;
    if (fields.contains("imageAdjustments")) {
        const auto adjustments = fields["imageAdjustments"].toObject();
        effects.imageAdjustments = {adjustments["brightness"].toInt(101),
                                    adjustments["contrast"].toInt(101),
                                    adjustments["saturation"].toInt(101)};
    }
    for (const auto &value : fields["framing"].toArray()) {
        const auto key = value.toObject();
        const FramingKey frame{key["frame"].toInt(-1), key["x"].toInt(INT_MIN),
                               key["y"].toInt(INT_MIN), key["zoom"].toInt(-1)};
        if (version < 8 && !frame.withinOffset(100))
            return false;
        effects.framing.append(frame);
    }
    return true;
}
}

QString newId() { return QUuid::createUuid().toString(QUuid::WithoutBraces); }

QString fadeStyle(Transition type)
{
    static constexpr std::array ids{
        "dissolve", "black", "white", "wipeLeft", "wipeRight", "wipeUp", "wipeDown",
        "slideLeft", "slideRight", "slideUp", "slideDown", "circle", "diamond", "blinds",
        "blur", "mosaic", "glitch"
    };
    static_assert(ids.size() == int(Transition::Count));
    return QString::fromLatin1(ids.at(int(type)));
}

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

QVector<Track> Project::tracks() const
{
    // Top to bottom in the timeline. The engine composites in reverse order.
    QVector<Track> rows;
    int videos = 0, audios = 0;
    for (int id = 0; id < trackKinds_.size(); ++id) {
        const auto kind = trackKind(id);
        if (kind == Kind::Video)
            rows.prepend({id, kind, ++videos});
        else if (kind == Kind::Audio)
            rows.append({id, kind, ++audios});
    }
    rows.prepend({Track::Titles, Kind::Title, 1});
    return rows;
}

bool Project::addTrack(Kind kind)
{
    if ((kind != Kind::Video && kind != Kind::Audio) || trackKinds_.size() >= maxTracks)
        return false;
    trackKinds_.append(kind);
    return true;
}

bool Project::setTrackVisible(int id, bool visible)
{
    if (!hasTrack(id) || trackVisible(id) == visible)
        return false;
    if (visible)
        hiddenTracks_.remove(id);
    else
        hiddenTracks_.insert(id);
    return true;
}

Kind Project::clipKind(const Clip &clip) const
{
    if (clip.asset < 0)
        return Kind::Title;
    return clip.stream == ClipStream::AudioOnly ? Kind::Audio : assets.at(clip.asset).kind;
}

int Project::availableAudioTrack(int start, int frames) const
{
    QSet<int> occupied;
    for (const auto &clip : clips) {
        if (clip.start < start + frames && start < clip.end())
            occupied.insert(clip.track);
    }
    for (int id = 0; id < trackKinds_.size(); ++id) {
        if (trackKind(id) == Kind::Audio && !occupied.contains(id))
            return id;
    }
    // Preview and insertion share the ID of the next append-only track.
    return trackKinds_.size() < maxTracks ? int(trackKinds_.size()) : -1;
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
    if (clip.timing.active())
        return clip.timing.valid(assets.at(clip.asset).frames) ? clip.timing.points().last().output : 0;
    return std::clamp(assets.at(clip.asset).frames * 100 / clip.effects.speed, 1, maxFrames);
}

int Project::outgoingCrossfade(const Clip &clip) const
{
    for (const auto &other : clips) {
        if (other.track == clip.track && other.start > clip.start && other.start < clip.end())
            return other.crossfade;
    }
    return 0;
}

int Project::crossfadeLimit(const Clip &clip) const
{
    if (clip.asset < 0)
        return 0;
    for (const auto &previous : clips) {
        if (previous.track == clip.track && previous.end() == clip.start + clip.crossfade) {
            // Leave a frame outside the mixes on each side, even in a chain of cuts.
            const int available = std::min(previous.frames - previous.crossfade,
                                           clip.frames - outgoingCrossfade(clip)) - 1;
            return available >= 2 ? available : 0;
        }
    }
    return 0;
}

bool Project::validClip(const Clip &clip) const
{
    if (clip.start < 0 || clip.start > maxFrames || clip.in < 0 || clip.in > maxFrames
        || clip.frames < 1 || clip.frames > maxFrames - clip.start
        || clip.asset < -1 || clip.asset >= assets.size() || !hasTrack(clip.track)
        || (clip.crossfade != 0 && (clip.crossfade < 2 || clip.crossfade >= clip.frames
                                    || clip.asset < 0))
        || clip.volume < 0 || clip.volume > Clip::maxVolume
        || clip.effects.speed < 25 || clip.effects.speed > 400
        || clip.effects.fadeIn < 0 || clip.effects.fadeIn > maxFrames
        || clip.effects.fadeOut < 0 || clip.effects.fadeOut > maxFrames
        || clip.effects.framing.size() > 5000 || !clip.effects.imageAdjustments.isValid()
        || ((clip.asset == -1 || trackKind(clip.track) == Kind::Audio)
            && clip.effects.imageAdjustments != ImageAdjustments{}))
        return false;

    if (clip.stream != ClipStream::Source
        && (clip.asset < 0 || assets.at(clip.asset).kind != Kind::Video
            || (clip.stream == ClipStream::AudioOnly && !assets.at(clip.asset).hasEmbeddedAudio)))
        return false;
    const auto kind = clipKind(clip);
    if (clip.timing.active() && (clip.asset < 0 || assets.at(clip.asset).kind != Kind::Video
                                 || clip.effects.speed != 100))
        return false;
    if (clip.titleStyle != "Original" || clip.titleFormat != CaptionFormat{}) {
        CaptionFormat expected;
        if (kind != Kind::Title || !titlePreset(clip.titleStyle, expected, clip.titleFormat)
            || expected != clip.titleFormat)
            return false;
    }
    if (!clip.effects.grade.valid() || ((kind == Kind::Audio || kind == Kind::Title) && clip.effects.grade != Grade{}))
        return false;
    if (!validStack(clip.effects.stack, kind != Kind::Audio, clip.supportsAudio(kind))
        || clip.effects.transition < Transition::Dissolve || clip.effects.transition >= Transition::Count
        || !blendSpec(clip.effects.blend) || (kind == Kind::Audio && (clip.effects.blend != "normal"
            || clip.effects.transition > Transition::FadeThroughBlack))
        || !transitionSpec(clip.mixStyle, kind == Kind::Audio)
        || clip.easing < Easing::Linear || clip.easing > Easing::EaseOut
        || (!clip.crossfade && clip.mixStyle != "dissolve")
        || ((!clip.crossfade || kind == Kind::Audio) && clip.easing != Easing::Linear)
        || clip.effects.soundIn < 0 || clip.effects.soundIn > maxFrames
        || clip.effects.soundOut < 0 || clip.effects.soundOut > maxFrames
        || ((clip.effects.soundIn || clip.effects.soundOut)
            && (kind != Kind::Video || !clip.supportsAudio(kind) || clip.effects.fadeAudio)))
        return false;

    for (const auto &effect : clip.effects.stack) {
        if (!effect.keys.isEmpty() && (effect.keys.firstKey() < 0 || effect.keys.lastKey() >= maxFrames))
            return false;
    }
    int previousKey = -1;
    for (const auto &key : clip.effects.framing) {
        if (key.frame <= previousKey || key.frame >= maxFrames || !key.withinOffset(maxFramingOffset)
            || key.zoom < 25 || key.zoom > 400)
            return false;
        previousKey = key.frame;
    }

    if (clip.asset == -1) {
        if (clip.track != Track::Titles || clip.text.trimmed().isEmpty() || clip.text.size() > 500)
            return false;
        if (clip.effects.speed != 100)
            return false;
    } else {
        if (trackKind(clip.track) != (kind == Kind::Image ? Kind::Video : kind))
            return false;
        if ((kind == Kind::Image && clip.effects.speed != 100)
            || (kind == Kind::Audio && (clip.effects.fill || !clip.effects.framing.isEmpty())))
            return false;
    }

    return clip.frames <= sourceLimit(clip) - clip.in;
}

bool Project::validOverlap(const Clip &clip) const
{
    bool needsPrevious = clip.crossfade > 0;
    for (const auto &existing : clips) {
        if (existing.id == clip.id || existing.track != clip.track
            || existing.start >= clip.end() || clip.start >= existing.end())
            continue;
        const bool incoming = existing.start < clip.start;
        const auto &left = incoming ? existing : clip;
        const auto &right = incoming ? clip : existing;
        if (left.end() != right.start + right.crossfade
            || left.crossfade + right.crossfade >= left.frames)
            return false;
        if (incoming)
            needsPrevious = false;
    }
    return !needsPrevious;
}

bool Project::canPlace(const Clip &clip) const
{
    return validClip(clip) && validOverlap(clip);
}

bool Project::save(const QString &path, QString &error, const QString &original) const
{
    QJsonArray media, timeline, subtitles;
    int version = trackKinds_.size() > Track::Titles + 1 ? 4 : 3;
    for (const auto &asset : assets) {
        QJsonObject entry{{"path", asset.path}, {"kind", int(asset.kind)}, {"frames", asset.frames}};
        if (asset.hasEmbeddedAudio) {
            entry.insert("hasEmbeddedAudio", true);
            version = 7;
        }
        media.append(entry);
    }
    for (const auto &clip : clips) {
        QJsonObject entry{{"id", clip.id}, {"asset", clip.asset}, {"track", clip.track},
                          {"start", clip.start}, {"in", clip.in}, {"frames", clip.frames},
                          {"volume", clip.volume}, {"text", clip.text},
                          {"effects", saveEffects(clip.effects)}};
        if (clip.stream != ClipStream::Source) {
            entry.insert("stream", clip.stream == ClipStream::AudioOnly ? "audio" : "video");
            version = std::max(version, 7);
        }
        if (std::ranges::any_of(clip.effects.framing, [](const auto &key) { return !key.withinOffset(100); }))
            version = std::max(version, 8);
        if (clip.effects.soundIn || clip.effects.soundOut
            || (clipKind(clip) == Kind::Audio && clip.mixStyle != "dissolve"))
            version = 9;
        if (!clip.effects.stack.isEmpty() || clip.effects.blend != "normal"
            || clip.effects.transition > Transition::FadeThroughBlack)
            version = std::max(version, 6);
        if (clip.crossfade) {
            entry.insert("crossfade", clip.crossfade);
            version = std::max(version, 5);
            if (clip.mixStyle != "dissolve" || clip.easing != Easing::Linear) {
                entry.insert("mixStyle", clip.mixStyle);
                entry.insert("easing", int(clip.easing));
                version = std::max(version, 6);
            }
        }
        if (clip.timing.active())
            entry.insert("timing", clip.timing.json());
        if (clip.titleStyle != "Original") {
            entry.insert("titleStyle", clip.titleStyle);
            entry.insert("titleFormat", clip.titleFormat.serialize());
        }
        timeline.append(entry);
    }
    for (const auto &cue : captions) {
        subtitles.append(QJsonObject{{"id", cue.id}, {"start", cue.start},
                                     {"frames", cue.frames}, {"text", cue.text}});
    }
    if (!hiddenTracks_.isEmpty())
        version = 10;
    if (captionFormat != CaptionFormat{})
        version = 11;
    if (std::ranges::any_of(clips, [](const Clip &clip) { return clip.effects.grade != Grade{}; }))
        version = 12;
    if (mixer != Mixer{})
        version = std::max(version, 13);
    QJsonArray overlays;
    for (const auto &graphic : graphics)
        overlays.append(graphic.json());
    if (!overlays.isEmpty())
        version = std::max(version, 14);
    if (rhythm != Rhythm{} || std::ranges::any_of(clips, [](const Clip &clip) {
            return clip.timing.active() || clip.titleStyle != "Original";
        }))
        version = std::max(version, 15);
    if (std::ranges::any_of(clips, [](const Clip &clip) { return clip.volume > 200; }))
        version = 16;
    QJsonObject data{{"format", "cutkind"}, {"version", version}, {"fps", fps}, {"vertical", vertical},
                     {"assets", media}, {"clips", timeline}, {"captions", subtitles},
                     {"captionStyle", int(captionStyle)}, {"showCaptions", showCaptions}};
    if (!overlays.isEmpty())
        data.insert("graphics", overlays);
    if (rhythm != Rhythm{})
        data.insert("rhythm", rhythm.json());
    QJsonArray additionalTracks;
    for (int id = Track::Titles + 1; id < trackKinds_.size(); ++id)
        additionalTracks.append(trackKind(id) == Kind::Video ? "video" : "audio");
    if (version >= 4)
        data.insert("additionalTracks", additionalTracks);
    if (mixer != Mixer{})
        data.insert("mixer", mixer.json());
    if (version >= 11)
        data.insert("captionFormat", captionFormat.serialize());
    if (version >= 10) {
        QJsonArray hidden;
        for (int id = 0; id < trackKinds_.size(); ++id) {
            if (hiddenTracks_.contains(id))
                hidden.append(id);
        }
        data.insert("hiddenTracks", hidden);
    }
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
    if (root["format"] != QStringLiteral("cutkind") || version < 1 || version > 16
        || root["fps"].toInt() != fps || !root["vertical"].isBool()
        || !root["assets"].isArray() || !root["clips"].isArray()) {
        error = QStringLiteral("Unsupported or damaged Cutkind project.");
        return false;
    }
    Project result;
    result.vertical = root["vertical"].toBool();
    error = QStringLiteral("This project contains invalid media or timeline entries.");
    if (root.contains("rhythm") && (version < 15 || !result.rhythm.read(root["rhythm"].toObject())))
        return false;
    if (version >= 4) {
        if (!root["additionalTracks"].isArray())
            return false;
        for (const auto &value : root["additionalTracks"].toArray()) {
            const auto kind = value.toString();
            if ((kind != "video" && kind != "audio")
                || !result.addTrack(kind == "video" ? Kind::Video : Kind::Audio))
                return false;
        }
    }
    if (root.contains("mixer") && (version < 13 || !result.mixer.read(root["mixer"].toObject(), result)))
        return false;
    if (version >= 10) {
        if (!root["hiddenTracks"].isArray())
            return false;
        for (const auto &value : root["hiddenTracks"].toArray()) {
            if (!result.setTrackVisible(value.toInt(-1), false))
                return false;
        }
    }
    QSet<QString> ids;
    for (const auto &value : root["assets"].toArray()) {
        const auto object = value.toObject();
        const auto location = object["path"].toString();
        const auto kind = object["kind"].toInt(-1);
        const auto frames = object["frames"].toInt();
        if (!QDir::isAbsolutePath(location) || location.contains(QChar::Null)
            || kind < 0 || kind > int(Kind::Image) || frames < 1 || frames > maxFrames)
            return false;
        const auto embedded = object["hasEmbeddedAudio"];
        if (version >= 7 && !embedded.isUndefined() && (!embedded.isBool() || kind != int(Kind::Video)))
            return false;
        result.assets.append({location, Kind(kind), frames, version >= 7 && embedded.toBool()});
    }
    for (const auto &value : root["clips"].toArray()) {
        const auto object = value.toObject();
        const auto track = object["track"].toInt(-1);
        Clip clip{object["id"].toString(), object["asset"].toInt(-2), track,
                  object["start"].toInt(-1), object["in"].toInt(-1), object["frames"].toInt(),
                  object["volume"].toInt(-1), object["text"].toString()};
        if (version < 16 && clip.volume > 200)
            return false;
        if (object.contains("timing") && (version < 15 || !clip.timing.read(object["timing"].toObject())))
            return false;
        if (object.contains("titleStyle") || object.contains("titleFormat")) {
            clip.titleStyle = object["titleStyle"].toString();
            if (version < 15 || clip.titleStyle == "Original" || !clip.titleFormat.read(object["titleFormat"].toObject()))
                return false;
        }
        if (version >= 5 && object.contains("crossfade"))
            clip.crossfade = object["crossfade"].toInt(-1);
        if (version >= 6 && (object.contains("mixStyle") || object.contains("easing"))) {
            clip.mixStyle = object["mixStyle"].toString();
            clip.easing = Easing(object["easing"].toInt(-1));
        }
        if (version >= 7 && object.contains("stream")) {
            const auto stream = object["stream"].toString();
            if (stream != "audio" && stream != "video")
                return false;
            clip.stream = stream == "audio" ? ClipStream::AudioOnly : ClipStream::VideoOnly;
        }
        if ((version >= 3 && !readEffects(object["effects"], clip.effects, version))
            || clip.id.isEmpty() || ids.contains(clip.id) || !result.validClip(clip)
            || (version < 9 && result.clipKind(clip) == Kind::Audio && clip.mixStyle != "dissolve"))
            return false;
        ids.insert(clip.id);
        result.clips.append(clip);
    }
    // Clips are saved in edit order. A crossfade can precede its partner in the file.
    for (const auto &clip : std::as_const(result.clips)) {
        if (!result.validOverlap(clip))
            return false;
    }
    if (version >= 2) {
        const int style = root["captionStyle"].toInt(-1);
        if (style < 0 || style > int(CaptionStyle::Punch) || !root["captions"].isArray()
            || !root["showCaptions"].isBool()
            || (version >= 11 && !result.captionFormat.read(root["captionFormat"].toObject()))) {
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
    if (root.contains("graphics")) {
        error = QStringLiteral("This project contains invalid motion graphics.");
        const auto overlays = root["graphics"].toArray();
        if (version < 14 || overlays.isEmpty())
            return false;
        for (const auto &item : overlays) {
            Graphic graphic;
            if (!graphic.read(item.toObject())
                || (!result.graphics.isEmpty() && graphic.start < result.graphics.last().end()))
                return false;
            result.graphics.append(graphic);
        }
    }
    project = std::move(result);
    if (original)
        *original = root["original"].toString();
    error.clear();
    return true;
}

}
