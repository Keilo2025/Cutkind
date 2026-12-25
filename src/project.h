// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include "captions.h"
#include "graphics.h"
#include "effects.h"
#include "mixer.h"
#include "grade.h"
#include "rhythm.h"
#include <QSet>
#include <QString>
#include <QVector>

namespace cutkind {

inline constexpr int fps = 30;
inline constexpr int maxFrames = fps * 60 * 60 * 12;
inline constexpr int maxTracks = 256;
// Offsets are percentages of the output canvas. Fill plus 400% zoom can span many canvases.
inline constexpr int maxFramingOffset = 1000;
enum class Kind { Video, Audio, Image, Title };
// Source preserves the original combined playback of older timeline clips.
enum class ClipStream { Source, VideoOnly, AudioOnly };
// Persisted indices, with the two original fade styles first.
enum class Transition {
    Dissolve, FadeThroughBlack, FadeThroughWhite, WipeLeft, WipeRight, WipeUp, WipeDown,
    SlideLeft, SlideRight, SlideUp, SlideDown, Iris, Diamond, Blinds, Blur, Mosaic, Glitch, Count
};
QString fadeStyle(Transition type);

struct Track {
    // The original four IDs are part of the project file format.
    static constexpr int Audio = 0, Video = 1, UpperVideo = 2, Titles = 3;
    int id;
    Kind kind;
    int number;
};

struct FramingKey {
    int frame = 0;
    int x = 0;
    int y = 0;
    int zoom = 100;
    bool withinOffset(int limit) const { return x >= -limit && x <= limit && y >= -limit && y <= limit; }
    bool operator==(const FramingKey &) const = default;
};

struct ImageAdjustments {
    int brightness = 0;
    int contrast = 0;
    int saturation = 0;

    bool isValid() const;
    bool operator==(const ImageAdjustments &) const = default;
};

struct ClipEffects {
    int speed = 100;
    int fadeIn = 0;
    int fadeOut = 0;
    bool fadeAudio = false;
    bool fill = false;
    Transition transition = Transition::Dissolve;
    QVector<FramingKey> framing;
    ImageAdjustments imageAdjustments;
    QVector<Effect> stack;
    QString blend = QStringLiteral("normal");
    // Unlinked sound on older combined video clips. Audio tracks use fadeIn/Out.
    int soundIn = 0;
    int soundOut = 0;
    Grade grade;

    int audioIn(bool audioOnly) const { return audioOnly || fadeAudio ? fadeIn : soundIn; }
    int audioOut(bool audioOnly) const { return audioOnly || fadeAudio ? fadeOut : soundOut; }

    FramingKey framingAt(int frame) const;
    bool operator==(const ClipEffects &) const = default;
};

struct Asset {
    QString path;
    Kind kind;
    int frames;
    bool hasEmbeddedAudio = false;
};

struct Clip {
    static constexpr int maxVolume = 400;
    QString id;
    int asset = -1;
    int track = Track::Video;
    int start = 0;
    int in = 0;
    int frames = fps * 3;
    int volume = 100;
    QString text;
    ClipEffects effects;
    // Frames shared with the preceding clip on this track, included in both lengths.
    int crossfade = 0;
    QString mixStyle = QStringLiteral("dissolve");
    Easing easing = Easing::Linear;
    ClipStream stream = ClipStream::Source;
    Timing timing;
    QString titleStyle = "Original";
    CaptionFormat titleFormat;
    bool supportsAudio(Kind kind) const
    {
        return kind == Kind::Audio || (kind == Kind::Video && stream != ClipStream::VideoOnly);
    }
    void clearTransition()
    {
        crossfade = 0;
        mixStyle = QStringLiteral("dissolve");
        easing = Easing::Linear;
    }
    int end() const { return start + frames; }
    bool operator==(const Clip &) const = default;
};

struct Project {
    bool vertical = true;
    QVector<Asset> assets;
    QVector<Clip> clips;
    QVector<Caption> captions;
    QVector<Graphic> graphics;
    CaptionStyle captionStyle = CaptionStyle::Clean;
    CaptionFormat captionFormat;
    bool showCaptions = true;
    Rhythm rhythm;
    Mixer mixer;

    QVector<Track> tracks() const;
    bool addTrack(Kind kind);
    bool hasTrack(int id) const { return id >= 0 && id < trackKinds_.size(); }
    Kind trackKind(int id) const { return trackKinds_.at(id); }
    bool trackVisible(int id) const { return hasTrack(id) && !hiddenTracks_.contains(id); }
    bool setTrackVisible(int id, bool visible);
    Kind clipKind(const Clip &clip) const;
    int availableAudioTrack(int start, int frames) const;
    int duration() const;
    int sourceLimit(const Clip &clip) const;
    int crossfadeLimit(const Clip &clip) const;
    int outgoingCrossfade(const Clip &clip) const;
    bool canPlace(const Clip &clip) const;
    bool save(const QString &path, QString &error, const QString &original = {}) const;
    static bool load(const QString &path, Project &project, QString &error,
                     QString *original = nullptr);

private:
    bool validClip(const Clip &clip) const;
    bool validOverlap(const Clip &clip) const;
    // Append-only IDs remain stable when a row is inserted above existing clips.
    QVector<Kind> trackKinds_{Kind::Audio, Kind::Video, Kind::Video, Kind::Title};
    QSet<int> hiddenTracks_;
};

QString newId();

}
