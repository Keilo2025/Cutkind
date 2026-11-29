// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include <QString>
#include <QVector>

namespace cutkind {

enum class CaptionStyle { Clean, Punch };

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
