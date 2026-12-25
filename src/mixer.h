// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include <QJsonObject>
#include <QMap>
#include <QVector>

namespace Mlt { class Profile; }
namespace cutkind {
struct Project;

struct TrackMix {
    QString bus = QStringLiteral("direct");
    int volume = 100, fadeIn = 0, fadeOut = 0, noise = 0;
    bool speech = false;
    QMap<int, int> keys; // Absolute timeline frames, independent of trims and splits.
    double gain(int frame, int first, int end) const;
    QJsonObject json() const;
    bool read(const QJsonObject &data);
    bool operator==(const TrackMix &) const = default;
};

struct Mixer {
    int dialogue = 100, music = 100, effects = 100, duck = 0;
    QMap<int, TrackMix> tracks;
    int level(const QString &bus) const;
    QJsonObject json() const;
    bool read(const QJsonObject &data, const Project &project);
    bool operator==(const Mixer &) const = default;
};

// One value per frame boundary. The audio filter interpolates between samples.
QVector<float> cleanupGain(const QVector<float> &levels, const TrackMix &track);
void markDialogue(QVector<float> &activity, int frame);
QMap<QString, QVector<float>> mixCurves(const Project &project, Mlt::Profile &profile, QString &error);
}
