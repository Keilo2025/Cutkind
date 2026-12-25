// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include <QJsonObject>
#include <QString>
#include <QVector>

namespace cutkind {

enum class CaptionStyle { Clean, Punch };

// Empty colors follow the Clean/Punch preset. Overrides apply to the whole track.
struct CaptionFormat {
    QString font = QStringLiteral("System");
    int size = 100;
    QString textColor;
    bool background = true;
    QString backgroundColor;
    QString position = QStringLiteral("Bottom");
    QString alignment = QStringLiteral("Center");

    bool operator==(const CaptionFormat &) const = default;
    QJsonObject serialize() const;
    bool read(const QJsonObject &fields);
};

struct Caption {
    QString id;
    int start = 0;
    int frames = 0;
    QString text;

    int end() const { return start + frames; }
    bool operator==(const Caption &) const = default;
};

bool validateCaptions(QVector<Caption> &captions, QString &error);
bool readSrt(const QString &path, QVector<Caption> &captions, QString &error);
bool writeSrt(const QString &path, const QVector<Caption> &captions, QString &error);

}
