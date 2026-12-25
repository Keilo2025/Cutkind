// SPDX-License-Identifier: GPL-3.0-or-later
#include "grade.h"
#include <algorithm>
#include <cmath>

namespace cutkind {

bool ColorCube::valid() const
{
    return size >= 2 && size <= 65 && rgb.size() == 3 * size * size * size
        && !name.isEmpty() && name.size() <= 255;
}

std::optional<ColorCube> ColorCube::parse(const QByteArray &file, const QString &name)
{
    if (file.size() > 16 * 1024 * 1024)
        return {};
    ColorCube result{name};
    qsizetype begin = 0;
    while (begin < file.size()) {
        auto end = file.indexOf('\n', begin);
        if (end < 0) end = file.size();
        auto line = file.sliced(begin, end - begin);
        begin = end + 1;
        const auto comment = line.indexOf('#');
        if (comment >= 0) line.truncate(comment);
        line = line.simplified();
        if (line.isEmpty()) continue;
        const auto words = line.split(' ');
        if (words.first() == "TITLE") continue;
        if (words.first() == "LUT_3D_SIZE") {
            if (words.size() != 2 || result.size) return {};
            result.size = words[1].toInt();
            if (result.size < 2 || result.size > 65) return {};
            result.rgb.reserve(3 * result.size * result.size * result.size);
            continue;
        }
        const bool domain = words.first() == "DOMAIN_MIN" || words.first() == "DOMAIN_MAX";
        if (words.size() != (domain ? 4 : 3) || (!domain && (!result.size
            || result.rgb.size() >= 3 * result.size * result.size * result.size))) return {};
        for (int i = domain ? 1 : 0; i < words.size(); ++i) {
            bool ok = false;
            const auto value = words[i].toDouble(&ok);
            if (!ok || !std::isfinite(value)) return {};
            if (domain) {
                if (value != (words.first() == "DOMAIN_MAX" ? 1. : 0.)) return {};
            } else result.rgb.append(char(qRound(std::clamp(value, 0., 1.) * 255)));
        }
    }
    if (!result.valid()) return {};
    return result;
}

bool Grade::valid() const
{
    for (const auto &control : gradeCatalog())
        if (this->*control.field < control.minimum || this->*control.field > control.maximum)
            return false;
    return lut == ColorCube{} || lut.valid();
}

QJsonObject Grade::settings() const
{
    QJsonObject result{{"invert", invert}};
    for (const auto &control : gradeCatalog())
        result.insert(control.id, this->*control.field);
    return result;
}

bool Grade::setSettings(const QJsonObject &values)
{
    if (!values["invert"].isBool()) return false;
    invert = values["invert"].toBool();
    for (const auto &control : gradeCatalog())
        this->*control.field = values[control.id].toInt(control.minimum - 1);
    return valid();
}

QJsonObject Grade::serialize() const
{
    auto result = settings();
    if (lut.size)
        result.insert("lut", QJsonObject{{"size", lut.size}, {"name", lut.name},
                                         {"rgb", QString::fromLatin1(lut.rgb.toBase64())}});
    return result;
}

bool Grade::read(const QJsonObject &values)
{
    lut = {};
    if (values.contains("lut")) {
        const auto cube = values["lut"].toObject();
        lut.name = cube["name"].toString();
        lut.size = cube["size"].toInt();
        const auto encoded = cube["rgb"].toString();
        if (lut.size < 2 || lut.size > 65 || encoded.size() != 4 * lut.size * lut.size * lut.size) return false;
        lut.rgb = QByteArray::fromBase64(encoded.toLatin1(), QByteArray::AbortOnBase64DecodingErrors);
        if (!lut.valid()) return false;
    }
    return setSettings(values);
}

void Grade::apply(QImage &image) const
{
    const bool lookup = lut.size && intensity;
    if (image.isNull() || (!ev && !temperature && !tint && !lookup)) return;
    const float scale = std::exp2(ev / 22.f); // tenths of a stop, SDR gamma 2.2
    const float gain[] = {scale * (1 + temperature * .004f + tint * .002f),
                          scale * (1 - tint * .003f), scale * (1 - temperature * .004f + tint * .002f)};
    const auto *table = reinterpret_cast<const uchar *>(lut.rgb.constData());
    const int n = lut.size;
    for (int y = 0; y < image.height(); ++y) {
        auto *pixel = image.scanLine(y);
        const float dy = std::abs(((y + .5f) * 100 / image.height() - centerY) * 2 / height);
        for (int x = 0; x < image.width(); ++x, pixel += 4) {
            if (!pixel[3]) continue;
            float weight = 1;
            if (mask) {
                const float dx = std::abs(((x + .5f) * 100 / image.width() - centerX) * 2 / width);
                const float d = mask == 1 ? std::sqrt(dx * dx + dy * dy) : std::max(dx, dy);
                weight = feather ? std::clamp((1 - d) * 100 / feather, 0.f, 1.f) : float(d <= 1);
                if (invert) weight = 1 - weight;
            }
            if (target) {
                const float tone = (.2126f * pixel[0] + .7152f * pixel[1] + .0722f * pixel[2]) / 127.5f - 1;
                weight *= target == 1 ? std::max(0.f, -tone) : target == 2 ? 1 - std::abs(tone) : std::max(0.f, tone);
            }
            if (weight <= 0) continue;
            float color[3];
            for (int c = 0; c < 3; ++c) color[c] = std::min(255.f, pixel[c] * gain[c]);
            if (lookup) {
                int base = 0;
                float f[3];
                for (int c = 2; c >= 0; --c) {
                    const float v = color[c] * (n - 1) / 255;
                    const int i = std::min(n - 2, int(v));
                    base = base * n + i;
                    f[c] = v - i;
                }
                for (int c = 0; c < 3; ++c) {
                    auto plane = [&](int z) {
                        auto row = [&](int y) {
                            const auto *p = table + 3 * (base + n * (y + n * z)) + c;
                            return p[0] + (p[3] - p[0]) * f[0];
                        };
                        return row(0) * (1 - f[1]) + row(1) * f[1];
                    };
                    color[c] += (plane(0) * (1 - f[2]) + plane(1) * f[2] - color[c]) * (intensity / 100.f);
                }
            }
            for (int c = 0; c < 3; ++c) pixel[c] = qRound(pixel[c] + (color[c] - pixel[c]) * weight);
        }
    }
}

QImage gradeScope(const QImage &image, bool waveform)
{
    QImage scope(256, 100, QImage::Format_RGB32);
    scope.fill(QColor("#100e16"));
    int bins[3][256]{}, peak = 1;
    for (int y = 0; y < image.height(); ++y) {
        auto p = image.constScanLine(y);
        for (int x = 0; x < image.width(); ++x, p += 4) {
            if (waveform) {
                const int row = 99 - qRound((.2126*p[0] + .7152*p[1] + .0722*p[2]) * 99/255);
                scope.setPixel(x * 256 / image.width(), row, qRgb(130, 230, 212));
            } else {
                for (int c = 0; c < 3; ++c) peak = std::max(peak, ++bins[c][p[c]]);
            }
        }
    }
    if (!waveform) {
        for (int x = 0; x < 256; ++x)
            for (int y = 0; y < 100; ++y) {
                auto channel = [&](int c) { return std::log1p(bins[c][x]) * 100 > y * std::log1p(peak) ? 240 : 20; };
                scope.setPixel(x, 99-y, qRgb(channel(0), channel(1), channel(2)));
            }
    }
    return scope;
}
}
