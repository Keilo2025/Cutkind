// SPDX-License-Identifier: GPL-3.0-or-later
#include "effects.h"

#include <QImage>
#include <QPainter>
#include <algorithm>
#include <cmath>
#include <numbers>

namespace cutkind {
namespace {

// Interpolate premultiplied colors so two translucent clips can reveal a lower track.
void blend(unsigned char *out, const unsigned char *a, const unsigned char *b, double amount)
{
    const int t = qRound(255 * amount);
    const int left = (255 - t) * a[3], right = t * b[3], sum = left + right;
    for (int c = 0; c < 3; ++c)
        out[c] = sum ? (a[c] * left + b[c] * right + sum / 2) / sum : 0;
    out[3] = (sum + 127) / 255;
}

QImage travel(const QImage &a, const QImage &b, const QString &style, double t)
{
    QImage output(a.size(), a.format());
    output.fill(Qt::transparent);
    const int dx = style.endsWith("Left") ? -a.width() : style.endsWith("Right") ? a.width() : 0;
    const int dy = style.endsWith("Up") ? -a.height() : style.endsWith("Down") ? a.height() : 0;
    const QPoint offset(qRound(dx * t), qRound(dy * t));
    QPainter painter(&output);
    painter.drawImage(style.startsWith("push") ? offset : QPoint{}, a);
    painter.drawImage(offset - QPoint(dx, dy), b);
    painter.end();
    return output;
}

QImage turn(const QImage &input, double angle, double scale)
{
    QImage output(input.size(), input.format());
    output.fill(Qt::transparent);
    QPainter painter(&output);
    painter.setRenderHint(QPainter::SmoothPixmapTransform);
    const QPointF center(input.width() * .5, input.height() * .5);
    painter.translate(center);
    painter.rotate(angle);
    painter.scale(scale, scale);
    painter.drawImage(-center, input);
    painter.end();
    return output;
}

}

QImage compositeTransition(const QImage &a, const QImage &b, const QString &style, double t)
{
    if (t <= 0 || a.isNull())
        return a;
    if (t >= 1 || b.isNull())
        return b;
    if (style.startsWith("push") || style.startsWith("slide"))
        return travel(a, b, style, t);

    const int w = a.width(), h = a.height();
    QImage output(a.size(), a.format());
    const double peak = 4 * t * (1 - t);
    auto left = a, right = b;
    if (style == "black" || style == "white") {
        output.fill(style == "black" ? Qt::black : Qt::white);
        QPainter painter(&output);
        painter.setOpacity(std::abs(t * 2 - 1));
        painter.drawImage(0, 0, t < .5 ? a : b);
        painter.end();
        return output;
    }
    if (style == "flash") {
        output.fill(Qt::white);
        QPainter painter(&output);
        painter.setOpacity(1 - std::pow(peak, 5));
        painter.drawImage(0, 0, t < .5 ? a : b);
        painter.end();
        return output;
    }
    if (style == "zoomIn" || style == "zoomOut") {
        if (style == "zoomIn")
            left = turn(a, 0, std::exp2(t));
        else
            right = turn(b, 0, std::exp2(1 - t));
    } else if (style == "spin") {
        // Cover the canvas through the rotation in both portrait and landscape.
        const double angle = std::numbers::pi * t;
        const double scale = std::abs(std::cos(angle))
            + std::abs(std::sin(angle)) * std::max(w, h) / std::min(w, h);
        left = turn(a, 180 * t, scale);
        right = turn(b, 180 * (t - 1), scale);
    } else if (style == "whip") {
        auto pan = travel(a, b, "pushLeft", t);
        const int reduced = std::max(1, qRound(w / (1 + 64 * peak)));
        return pan.scaled(reduced, h, Qt::IgnoreAspectRatio, Qt::SmoothTransformation)
            .scaled(w, h, Qt::IgnoreAspectRatio, Qt::SmoothTransformation)
            .convertToFormat(QImage::Format_RGBA8888);
    } else if (style == "blur" || style == "mosaic" || style == "glitch") {
        const Effect effect{style == "mosaic" ? QStringLiteral("pixelate") : style, qRound(90 * peak)};
        applyVisual(left, effect, qRound(30 * t), 31);
        applyVisual(right, effect, qRound(30 * t), 31);
    }

    const double edge = 1. / std::min(w, h);
    const auto reveal = [&](auto mask, double feather) {
        for (int y = 0; y < h; ++y) {
            auto dst = output.scanLine(y);
            auto pa = left.constScanLine(y);
            auto pb = right.constScanLine(y);
            for (int x = 0; x < w; ++x, dst += 4, pa += 4, pb += 4) {
                const double threshold = mask((x + .5) / w, (y + .5) / h, pa);
                const double amount = (t * (1 + feather) - threshold) / feather;
                if (amount <= 0)
                    std::copy_n(pa, 4, dst);
                else if (amount >= 1)
                    std::copy_n(pb, 4, dst);
                else
                    blend(dst, pa, pb, amount);
            }
        }
    };
    using Src = const unsigned char *;
    if (style == "wipeLeft")
        reveal([](double x, double, Src) { return 1 - x; }, edge);
    else if (style == "wipeRight")
        reveal([](double x, double, Src) { return x; }, edge);
    else if (style == "wipeUp")
        reveal([](double, double y, Src) { return 1 - y; }, edge);
    else if (style == "wipeDown")
        reveal([](double, double y, Src) { return y; }, edge);
    else if (style == "diagonal")
        reveal([](double x, double y, Src) { return (x + y) * .5; }, edge);
    else if (style == "diagonalBack")
        reveal([](double x, double y, Src) { return (1 - x + y) * .5; }, edge);
    else if (style == "clock")
        reveal([=](double x, double y, Src) {
            return .5 + std::atan2((.5 - x) * w, (y - .5) * h) / (2 * std::numbers::pi);
        }, edge);
    else if (style == "blinds")
        reveal([](double, double y, Src) { return y * 12 - int(y * 12); }, edge * 12);
    else if (style == "checker")
        reveal([](double x, double y, Src) { return ((int(x * 10) + int(y * 10)) % 2 + x * 10 - int(x * 10)) * .5; }, edge * 5);
    else if (style == "splitX")
        reveal([](double, double y, Src) { return std::abs(2 * y - 1); }, edge);
    else if (style == "splitY")
        reveal([](double x, double, Src) { return std::abs(2 * x - 1); }, edge);
    else if (style == "circle" || style == "circleClose") {
        const bool close = style == "circleClose";
        const double radius = .5 * std::hypot(w, h);
        reveal([=](double x, double y, Src) {
            const double dx = (x - .5) * w, dy = (y - .5) * h;
            const double distance = std::sqrt(dx*dx + dy*dy) / radius;
            return close ? 1 - distance : distance;
        }, edge);
    } else if (style == "diamond")
        reveal([](double x, double y, Src) { return std::abs(x - .5) + std::abs(y - .5); }, edge);
    else if (style == "box")
        reveal([](double x, double y, Src) { return 2 * std::max(std::abs(x - .5), std::abs(y - .5)); }, edge);
    else if (style == "luma")
        reveal([](double, double, Src p) { return (54 * p[0] + 183 * p[1] + 19 * p[2]) / 65280.; }, .16);
    else if (style == "dither")
        reveal([](double x, double y, Src) {
            quint32 seed = int(x * 360) + 360 * int(y * 360);
            seed = (seed ^ (seed >> 13)) * 0x9e3779b9u;
            return (seed ^ (seed >> 16)) / 4294967296.;
        }, .04);
    else {
        for (int y = 0; y < h; ++y) {
            auto dst = output.scanLine(y);
            const auto pa = left.constScanLine(y), pb = right.constScanLine(y);
            for (int x = 0; x < w * 4; x += 4)
                blend(dst + x, pa + x, pb + x, t);
        }
    }
    return output;
}

}
