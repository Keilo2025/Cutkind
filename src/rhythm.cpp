// SPDX-License-Identifier: GPL-3.0-or-later
#include "rhythm.h"
#include "project.h"
#include <QJsonArray>
#include <algorithm>
#include <cmath>

namespace cutkind {

bool Timing::valid(int sourceFrames) const
{
    if (!active())
        return *this == Timing{};
    if (first < 0 || length < 1 || length > sourceFrames || first > sourceFrames - length
        || keys.size() > 64 || freezeFrames < 0 || freezeFrames > 300
        || (freezeFrames ? freezeAt < 0 || freezeAt >= length : freezeAt != -1))
        return false;
    for (auto it = keys.cbegin(); it != keys.cend(); ++it)
        if (it.key() < 0 || it.key() > length || it.value() < 25 || it.value() > 400)
            return false;
    return points().last().output <= maxFrames;
}

QVector<TimePoint> Timing::points() const
{
    auto limits = keys;
    limits.insert(0, keys.isEmpty() ? 100 : keys.first());
    limits.insert(length, keys.isEmpty() ? 100 : keys.last());
    QVector<TimePoint> map{{0, 0}};
    double elapsed = 0;
    for (auto it = limits.cbegin(); std::next(it) != limits.cend(); ++it) {
        const auto right = std::next(it);
        const int start = it.key(), end = right.key();
        auto advance = [&](int from, int to) {
            const int count = it.value() == right.value() ? 1 : std::clamp((to - from) / 6, 1, 60);
            int a = from;
            for (int i = 1; i <= count; ++i) {
                const int b = from + i * (to - from) / count;
                const double middle = (a + b) * .5;
                const double speed = it.value() + (right.value() - it.value()) * (middle - start) / (end - start);
                elapsed += (b - a) * 100. / speed;
                map.append({std::max(map.last().output + 1, qRound(elapsed)), b});
                a = b;
            }
        };
        if (start <= freezeAt && freezeAt < end) {
            if (start < freezeAt)
                advance(start, freezeAt);
            elapsed += freezeFrames;
            map.append({map.last().output + freezeFrames, freezeAt});
            advance(freezeAt, end);
        } else {
            advance(start, end);
        }
    }
    return map;
}

int Timing::sourceAt(int output) const
{
    const auto map = points();
    const auto right = std::ranges::upper_bound(map, std::max(output, 0), {}, &TimePoint::output);
    if (right == map.end())
        return length;
    const auto &a = *std::prev(right);
    return a.source + qint64(output - a.output) * (right->source - a.source) / (right->output - a.output);
}

int Timing::outputAt(int source) const
{
    const auto map = points();
    const auto right = std::ranges::lower_bound(map, source, {}, &TimePoint::source);
    if (right == map.end())
        return map.last().output;
    if (right == map.begin() || right->source == source)
        return right->output;
    const auto &a = *std::prev(right);
    return a.output + qint64(source - a.source) * (right->output - a.output) / (right->source - a.source);
}

QJsonObject Timing::json() const
{
    QJsonArray values;
    for (auto it = keys.cbegin(); it != keys.cend(); ++it)
        values.append(QJsonObject{{"frame", it.key()}, {"speed", it.value()}});
    return {{"first", first}, {"length", length}, {"keys", values},
            {"freezeAt", freezeAt}, {"freezeFrames", freezeFrames}};
}

bool Timing::read(const QJsonObject &value)
{
    first = value["first"].toInt(-1);
    length = value["length"].toInt(-1);
    freezeAt = value["freezeAt"].toInt(-2);
    freezeFrames = value["freezeFrames"].toInt(-1);
    const auto values = value["keys"].toArray();
    if (!value["keys"].isArray() || values.size() > 64)
        return false;
    keys.clear();
    for (const auto &key : values) {
        const int frame = key.toObject()["frame"].toInt(-1);
        if (!keys.isEmpty() && frame <= keys.lastKey())
            return false;
        keys.insert(frame, key.toObject()["speed"].toInt(-1));
    }
    return active() && valid(maxFrames);
}

bool Adjustment::valid() const
{
    return start >= 0 && start < end && end <= maxFrames && amount >= 0 && amount <= 100
        && (id == "mono" || id == "sepia" || id == "invert");
}

QJsonObject Adjustment::json() const
{
    return {{"start", start}, {"end", end}, {"id", id}, {"amount", amount}};
}

bool Rhythm::addBeats(int origin, int duration, int bpm)
{
    if (origin < 0 || origin >= duration || duration > maxFrames || bpm < 30 || bpm > 300)
        return false;
    QSet<int> all(markers.cbegin(), markers.cend());
    for (int beat = 0; ; ++beat) {
        const int frame = origin + (beat * 60 * fps + bpm / 2) / bpm;
        if (frame >= duration)
            break;
        all.insert(frame);
        if (all.size() > 10000)
            return false;
    }
    markers = all.values();
    std::ranges::sort(markers);
    return true;
}

int Rhythm::nearest(int frame, int start, int end) const
{
    int best = -1;
    for (int marker : markers) {
        if (marker >= end)
            break;
        if (marker >= start && (best < 0 || std::abs(frame - marker) < std::abs(frame - best)))
            best = marker;
    }
    return best;
}

QJsonObject Rhythm::json() const
{
    QJsonArray beats, layers;
    for (int marker : markers)
        beats.append(marker);
    for (const auto &layer : adjustments)
        layers.append(layer.json());
    return {{"animation", animation}, {"markers", beats}, {"adjustments", layers}};
}

bool Rhythm::read(const QJsonObject &value)
{
    animation = value["animation"].toString();
    if (!validAnimation(animation) || !value["markers"].isArray() || !value["adjustments"].isArray()
        || value["markers"].toArray().size() > 10000 || value["adjustments"].toArray().size() > 64)
        return false;
    markers.clear();
    adjustments.clear();
    for (const auto &entry : value["markers"].toArray()) {
        const int frame = entry.toInt(-1);
        if (frame < 0 || frame >= maxFrames || (!markers.isEmpty() && markers.last() >= frame))
            return false;
        markers.append(frame);
    }
    for (const auto &entry : value["adjustments"].toArray()) {
        const auto layer = entry.toObject();
        Adjustment item{layer["start"].toInt(-1), layer["end"].toInt(-1),
                        layer["id"].toString(), layer["amount"].toInt(-1)};
        if (!item.valid())
            return false;
        adjustments.append(item);
    }
    return true;
}

bool validAnimation(const QString &name)
{
    return name == "Auto" || name == "None" || name == "Fade" || name == "Pop";
}

double captionAlpha(const QString &animation, CaptionStyle style, int offset, int length)
{
    if (animation == "Fade" && length >= 3) {
        const int ramp = std::min(6, (length - 1) / 2);
        return double(std::min({ramp, offset, length - 1 - offset})) / ramp;
    }
    if (length >= 6 && (animation == "Pop" || (animation == "Auto" && style == CaptionStyle::Punch)))
        return .3 + .7 * std::min(4, offset) / 4;
    return 1;
}

bool titlePreset(const QString &style, CaptionFormat &format, const CaptionFormat &custom)
{
    if (style == "Original")
        format = {};
    else if (style == "Headline")
        format = {"System", 160, {}, false, {}, "Middle", "Center"};
    else if (style == "Lower third")
        format = {"System", 110, {}, true, {}, "Bottom", "Left"};
    else if (style == "Editorial")
        format = {"Serif", 140, "#ffe59a", false, {}, "Top", "Center"};
    else if (style == "Caption format")
        format = custom;
    else
        return false;
    return true;
}

}
