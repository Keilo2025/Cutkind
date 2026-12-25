// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include <QJsonObject>
#include <QImage>
#include <optional>
#include <span>

namespace cutkind {

// Red varies fastest in .cube files. Keep the samples with the edit so that
// projects, clipboard copies and undo don't depend on the import location.
struct ColorCube {
    QString name;
    int size = 0;
    QByteArray rgb;
    bool valid() const;
    static std::optional<ColorCube> parse(const QByteArray &file, const QString &name);
    bool operator==(const ColorCube &) const = default;
};

struct Grade {
    int ev = 0, temperature = 0, tint = 0, intensity = 100;
    int target = 0, mask = 0, centerX = 50, centerY = 50, width = 50, height = 50, feather = 20;
    bool invert = false;
    ColorCube lut;
    bool valid() const;
    QJsonObject settings() const;
    bool setSettings(const QJsonObject &values);
    QJsonObject serialize() const;
    bool read(const QJsonObject &values);
    void apply(QImage &image) const;
    bool operator==(const Grade &) const = default;
};

struct GradeControl {
    const char *id;
    const char *name;
    int Grade::*field;
    int minimum, maximum;
};
std::span<const GradeControl> gradeCatalog();
QImage gradeScope(const QImage &image, bool waveform);
}
