// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include <QImage>
#include <QJsonObject>
#include <QVector>

namespace cutkind {

// Local frames, canvas offsets in percent, clockwise degrees, remaining values in percent.
struct GraphicKey {
    int frame = 0, x = 0, y = 0, scale = 100, rotation = 0, opacity = 100, width = 100, height = 100;
    QJsonObject json() const;
    bool operator==(const GraphicKey &) const = default;
};

struct Graphic {
    int start = 0, frames = 90;
    QString style = "Lower third", font = "System", text, detail, color = "#f0b4ca", mask = "None";
    QVector<GraphicKey> keys{{}};

    int end() const { return start + frames; }
    GraphicKey at(int local) const;
    QImage render(QSize size, int local) const;
    QJsonObject json() const;
    bool read(const QJsonObject &value);
    bool operator==(const Graphic &) const = default;
};

}
