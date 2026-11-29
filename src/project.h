// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include "captions.h"
#include <QString>
#include <QVector>

namespace cutkind {

inline constexpr int fps = 30;
inline constexpr int maxFrames = fps * 60 * 60 * 12;
enum class Track { Audio, Video, UpperVideo, Titles };
enum class Kind { Video, Audio, Image, Title };
enum class Transition { Dissolve, FadeThroughBlack };

struct FramingKey {
    int frame = 0;
    int x = 0;
    int y = 0;
    int zoom = 100;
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

    FramingKey framingAt(int frame) const;
    bool operator==(const ClipEffects &) const = default;
};

struct Asset {
    QString path;
    Kind kind;
    int frames;
};

struct Clip {
    QString id;
    int asset = -1;
    Track track = Track::Video;
    int start = 0;
    int in = 0;
    int frames = fps * 3;
    int volume = 100;
    QString text;
    ClipEffects effects;
    int end() const { return start + frames; }
    bool operator==(const Clip &) const = default;
};

struct Project {
    bool vertical = true;
    QVector<Asset> assets;
    QVector<Clip> clips;
    QVector<Caption> captions;
    CaptionStyle captionStyle = CaptionStyle::Clean;
    bool showCaptions = true;

    int duration() const;
    int sourceLimit(const Clip &clip) const;
    bool canPlace(const Clip &clip) const;
    bool save(const QString &path, QString &error, const QString &original = {}) const;
    static bool load(const QString &path, Project &project, QString &error,
                     QString *original = nullptr);
};

QString newId();

}
