// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include "captions.h"
#include <QMap>

namespace Mlt { class Profile; class Producer; class Tractor; }
namespace cutkind {

// The speed envelope lives in source coordinates. Splits and trims then take
// windows of this same output map without shifting or restarting the ramp.
struct TimePoint {
    int output, source;
    bool operator==(const TimePoint &) const = default;
};

struct Timing {
    int first = 0, length = 0;
    QMap<int, int> keys;
    int freezeAt = -1, freezeFrames = 0;
    bool active() const { return !keys.isEmpty() || freezeFrames != 0; }
    bool valid(int sourceFrames) const;
    QVector<TimePoint> points() const;
    int sourceAt(int output) const;
    int outputAt(int source) const;
    QJsonObject json() const;
    bool read(const QJsonObject &value);
    bool operator==(const Timing &) const = default;
};

struct Adjustment {
    int start, end;
    QString id;
    int amount;
    bool valid() const;
    QJsonObject json() const;
    bool operator==(const Adjustment &) const = default;
};

struct Rhythm {
    QVector<int> markers;
    QVector<Adjustment> adjustments;
    QString animation = "Auto";
    bool addBeats(int origin, int duration, int bpm);
    int nearest(int frame, int start, int end) const;
    QJsonObject json() const;
    bool read(const QJsonObject &value);
    bool operator==(const Rhythm &) const = default;
};

bool applyTiming(Mlt::Producer &source, Mlt::Profile &profile, const Timing &timing);
bool plantAdjustments(Mlt::Tractor &tractor, Mlt::Profile &profile, const QVector<Adjustment> &layers, int duration);
bool validAnimation(const QString &name);
bool titlePreset(const QString &style, CaptionFormat &format, const CaptionFormat &custom);
double captionAlpha(const QString &animation, CaptionStyle style, int offset, int length);

}
