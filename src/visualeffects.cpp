// SPDX-License-Identifier: GPL-3.0-or-later
#include "effects.h"

#include <QImage>
#include <QPainter>
#include <algorithm>
#include <array>
#include <cmath>
#include <numbers>

namespace cutkind {
namespace {

using Pixel = unsigned char *;

int luma(const unsigned char *p)
{
    return (54 * p[0] + 183 * p[1] + 19 * p[2] + 128) >> 8;
}

unsigned char byte(double v)
{
    return static_cast<unsigned char>(std::clamp(v + 0.5, 0., 255.));
}

template<class Function>
void pixels(QImage &image, Function fn)
{
    const int width = image.width();
    for (int y = 0; y < image.height(); ++y) {
        auto p = image.scanLine(y);
        for (int x = 0; x < width; ++x, p += 4)
            fn(p, x, y);
    }
}

// Blur premultiplied colors so transparent edges don't pick up a dark fringe.
// Work at a smaller resolution for large radii, keeping cost bounded at 1080p.
QImage blur(const QImage &image, double radius)
{
    const auto size = image.size();
    const double divisor = std::max(1., radius);
    const QSize reduced(std::max(1, qRound(size.width() / divisor)),
                        std::max(1, qRound(size.height() / divisor)));
    auto input = image.convertToFormat(QImage::Format_RGBA8888_Premultiplied)
                     .scaled(reduced, Qt::IgnoreAspectRatio, Qt::SmoothTransformation);
    QImage temp(reduced, input.format());
    const int w = reduced.width(), h = reduced.height();
    for (int y = 0; y < h; ++y) {
        const auto row = input.constScanLine(y);
        auto out = temp.scanLine(y);
        for (int i = 0; i < w * 4; ++i)
            out[i] = (row[i < 4 ? i : i - 4] + row[i] * 2 + row[i + 4 >= w * 4 ? i : i + 4] + 2) / 4;
    }
    for (int y = 0; y < h; ++y) {
        const auto above = temp.constScanLine(std::max(0, y - 1));
        const auto row = temp.constScanLine(y);
        const auto below = temp.constScanLine(std::min(h - 1, y + 1));
        auto out = input.scanLine(y);
        for (int i = 0; i < w * 4; ++i)
            out[i] = (above[i] + row[i] * 2 + below[i] + 2) / 4;
    }
    return input.scaled(size, Qt::IgnoreAspectRatio, Qt::SmoothTransformation)
                .convertToFormat(QImage::Format_RGBA8888);
}

void detail(QImage &image, const QString &id, double strength)
{
    const int w = image.width(), h = image.height();
    const double unit = std::min(w, h) / 360.;
    const bool sharpen = id == "sharpen", glow = id == "glow", tilt = id == "tiltShift";
    const auto blurred = blur(image, unit * (sharpen ? 1 : 1 + 16 * strength));
    if (id == "blur") {
        image = blurred;
        return;
    }
    pixels(image, [&](Pixel p, int x, int y) {
        const auto b = blurred.constScanLine(y) + x * 4;
        const double mix = tilt ? std::clamp((std::abs((y + .5) / h - .5) - .1) * 5, 0., 1.) : strength;
        for (int c = 0; c < 3; ++c) {
            const double change = glow ? (255 - p[c]) * b[c] / 255.
                : sharpen ? 2 * (p[c] - b[c]) : b[c] - p[c];
            p[c] = byte(p[c] + change * mix);
        }
    });
}

void transform(QImage &image, const Effect &effect, int frame, int frames)
{
    const auto &id = effect.id;
    const double t = double(frame) / std::max(1, frames - 1);
    const double amount = effect.amount / 100.;
    double zoom = 1, dx = 0, dy = 0, angle = 0;
    if (id == "rotate") {
        angle = effect.amount;
    } else if (id == "shake") {
        zoom += .12 * amount;
        dx = .05 * amount * std::sin(frame * 1.731);
        dy = .05 * amount * std::cos(frame * 2.331);
    } else if (id == "pulse") {
        zoom += .1 * amount * (1 - std::cos(frame * std::numbers::pi / 12));
    } else if (id == "panLeft" || id == "panRight") {
        zoom += .5 * amount;
        dx = (id == "panLeft" ? .5 - t : t - .5) * (zoom - 1);
    } else {
        zoom += amount * (id == "zoomIn" ? t : 1 - t);
    }
    QImage output(image.size(), image.format());
    output.fill(Qt::transparent);
    QPainter painter(&output);
    painter.setRenderHint(QPainter::SmoothPixmapTransform);
    painter.translate(image.width() * (.5 + dx), image.height() * (.5 + dy));
    painter.rotate(angle);
    painter.scale(zoom, zoom);
    painter.drawImage(QPointF(-image.width() * .5, -image.height() * .5), image);
    painter.end();
    image = std::move(output);
}

void color(QImage &image, const Effect &effect)
{
    const auto &id = effect.id;
    const double a = effect.amount / 100.;
    if (id == "exposure" || id == "gamma" || id == "poster" || id == "shadows" || id == "highlights") {
        std::array<unsigned char, 256> lut;
        const int levels = qRound(2 + 30 * (1 - a) * (1 - a));
        for (int i = 0; i < 256; ++i) {
            const double v = i / 255.;
            const double mapped = id == "exposure" ? v * std::exp2(2 * a)
                : id == "gamma" ? std::pow(v, std::exp2(-a))
                : id == "poster" ? std::round(v * levels) / levels
                : v + .45 * a * (id == "shadows" ? (1 - v) * (1 - v) : v * v);
            lut[i] = byte(mapped * 255);
        }
        pixels(image, [&](Pixel p, int, int) {
            for (int c = 0; c < 3; ++c)
                p[c] = lut[p[c]];
        });
        return;
    }
    if (id == "hue") {
        const double radians = effect.amount * std::numbers::pi / 180;
        const double cs = std::cos(radians), sn = std::sin(radians);
        pixels(image, [&](Pixel p, int, int) {
            const double y = luma(p), u = (p[2] - y) / 1.8556, v = (p[0] - y) / 1.5748;
            const double r = 1.5748 * (u * sn + v * cs), b = 1.8556 * (u * cs - v * sn);
            p[0] = byte(y + r);
            p[1] = byte(y - (.2126 * r + .0722 * b) / .7152);
            p[2] = byte(y + b);
        });
        return;
    }
    // Choose the operation once per frame, keeping string dispatch out of the pixel loop.
    const auto grade = [&](auto fn) {
        pixels(image, [&](Pixel p, int, int) {
            const auto rgb = fn(double(p[0]), double(p[1]), double(p[2]), double(luma(p)));
            for (int c = 0; c < 3; ++c)
                p[c] = byte(p[c] + a * (rgb[c] - p[c]));
        });
    };
    using RGB = std::array<double, 3>;
    if (id == "warmth")
        grade([](double r, double g, double b, double) { return RGB{r + 55, g + 6, b - 55}; });
    else if (id == "tint")
        grade([](double r, double g, double b, double) { return RGB{r + 25, g - 50, b + 25}; });
    else if (id == "vibrance")
        grade([](double r, double g, double b, double y) {
            const double k = 1 - (std::max({r,g,b}) - std::min({r,g,b})) / 255;
            return RGB{r + (r - y) * k, g + (g - y) * k, b + (b - y) * k};
        });
    else if (id == "mono")
        grade([](double, double, double, double y) { return RGB{y, y, y}; });
    else if (id == "noir")
        grade([](double, double, double, double y) {
            y = (y - 120) * 1.65 + 110;
            return RGB{y, y, y};
        });
    else if (id == "sepia")
        grade([](double, double, double, double y) { return RGB{1.15*y + 18, y + 6, .78*y}; });
    else if (id == "teal")
        grade([](double r, double g, double b, double y) {
            return RGB{r + .38*y - 42, g + 18 - .07*y, b + 39 - .35*y};
        });
    else if (id == "film")
        grade([](double r, double g, double b, double y) { return RGB{r*.65 + y*.18 + 45, g*.67 + y*.17 + 30, b*.6 + y*.11 + 45}; });
    else if (id == "bleach")
        grade([](double r, double g, double b, double y) { return RGB{r + y - 128, g + y - 128, b + y - 128}; });
    else if (id == "duotone")
        grade([](double, double, double, double y) { return RGB{26 + .89*y, 14 + .68*y, 65 + .48*y}; });
    else if (id == "invert")
        grade([](double r, double g, double b, double) { return RGB{255-r, 255-g, 255-b}; });
}

}

void applyVisual(QImage &image, const Effect &effect, int frame, int frames)
{
    const auto &id = effect.id;
    if (!effect.enabled || image.isNull())
        return;
    if (!effect.amount && id != "opacity" && id != "threshold" && id != "circleMask" && id != "ovalMask")
        return;
    const int w = image.width(), h = image.height(), side = std::min(w, h);
    const double a = effect.amount / 100.;
    if (id == "blur" || id == "tiltShift" || id == "glow" || id == "soft" || id == "sharpen") {
        detail(image, id, a);
    } else if (id == "pixelate") {
        const int block = std::max(2, qRound(side * .09 * a));
        image = image.scaled(std::max(1, w / block), std::max(1, h / block),
                             Qt::IgnoreAspectRatio, Qt::SmoothTransformation).scaled(w, h)
                     .convertToFormat(QImage::Format_RGBA8888);
    } else if (id == "vignette") {
        pixels(image, [&](Pixel p, int x, int y) {
            const double dx = (x + .5) / w - .5, dy = (y + .5) / h - .5;
            const double gain = 1 - a * std::clamp(2.7 * (dx*dx + dy*dy - .05), 0., 1.);
            for (int c = 0; c < 3; ++c)
                p[c] = byte(p[c] * gain);
        });
    } else if (id == "scanlines") {
        const int line = std::max(1, side / 360);
        pixels(image, [&](Pixel p, int, int y) {
            if ((y / line) % 3 == 0)
                for (int c = 0; c < 3; ++c)
                    p[c] = byte(p[c] * (1 - .8 * a));
        });
    } else if (id == "grain") {
        // Seed from the source frame so repeats and non-sequential seeks agree.
        quint32 state = frame + 1;
        pixels(image, [&](Pixel p, int, int) {
            state = 1664525u * state + 1013904223u;
            const double noise = (int(state >> 24) - 128) * .44 * a;
            for (int c = 0; c < 3; ++c)
                p[c] = byte(p[c] + noise);
        });
    } else if (id == "rgb" || id == "glitch") {
        const bool glitch = id == "glitch";
        const auto original = image;
        const int offset = std::max(1, qRound(side * .035 * a));
        for (int y = 0; y < h; ++y) {
            const auto row = original.constScanLine(y);
            const int band = y * 37 / h;
            const int shift = glitch && (band + frame) % 4 == 0
                ? qRound(std::sin(band * 13 + frame * 3) * offset * 6) : 0;
            auto p = image.scanLine(y);
            for (int x = 0; x < w; ++x, p += 4) {
                const int center = (x + shift + w) % w;
                p[0] = row[4 * std::max(0, center - offset)];
                p[1] = row[4 * center + 1];
                p[2] = row[4 * std::min(w - 1, center + offset) + 2];
                p[3] = row[4 * center + 3];
            }
        }
    } else if (id == "threshold") {
        pixels(image, [&](Pixel p, int, int) { p[0] = p[1] = p[2] = luma(p) >= 255 * a ? 255 : 0; });
    } else if (id == "edges" || id == "sketch") {
        const bool sketch = id == "sketch";
        const auto original = image;
        const int step = std::max(1, side / 360);
        pixels(image, [&](Pixel p, int x, int y) {
            const int value = luma(p);
            const int dx = luma(original.constScanLine(y) + 4 * std::min(w - 1, x + step)) - value;
            const int dy = luma(original.constScanLine(std::min(h - 1, y + step)) + 4 * x) - value;
            const int edge = std::min(255, (std::abs(dx) + std::abs(dy)) * 3);
            for (int c = 0; c < 3; ++c)
                p[c] = byte(std::lerp(double(p[c]), double(sketch ? 255 - edge : edge), a));
        });
    } else if (id == "opacity") {
        pixels(image, [&](Pixel p, int, int) { p[3] = byte(p[3] * a); });
    } else if (id == "circleMask" || id == "ovalMask") {
        const bool circle = id == "circleMask";
        const double feather = circle ? 2. / side : .24;
        pixels(image, [&](Pixel p, int x, int y) {
            const double dx = (2 * x + 1 - w) / double(circle ? side : w);
            const double dy = (2 * y + 1 - h) / double(circle ? side : h);
            const double keep = std::clamp((a - std::sqrt(dx*dx + dy*dy)) / feather, 0., 1.);
            p[3] = byte(p[3] * keep);
        });
    } else if (id == "cropX" || id == "cropY") {
        const bool sides = id == "cropX";
        pixels(image, [&](Pixel p, int x, int y) {
            const double d = sides ? std::abs(2 * x + 1 - w) / double(w) : std::abs(2 * y + 1 - h) / double(h);
            if (a == 1 || d > 1 - a)
                p[3] = 0;
        });
    } else if (id == "green" || id == "blue" || id == "luma") {
        const bool keyLuma = id == "luma";
        const int channel = id == "green" ? 1 : 2;
        pixels(image, [&](Pixel p, int, int) {
            const int other = std::max(p[0], p[3 - channel]);
            const double distance = keyLuma ? luma(p) - 255 * a : other - p[channel] + (1 - a) * 200;
            const double keep = std::clamp(distance / 20. + .5, 0., 1.);
            p[3] = byte(p[3] * keep);
            if (!keyLuma && keep < 1)
                p[channel] = std::min<int>(p[channel], other);
        });
    } else if (id == "letterbox") {
        const int band = qRound(h * .28 * a);
        QPainter painter(&image);
        painter.fillRect(0, 0, w, band, Qt::black);
        painter.fillRect(0, h - band, w, band, Qt::black);
    } else if (id == "flipX" || id == "flipY") {
#if QT_VERSION >= QT_VERSION_CHECK(6, 9, 0)
        image.flip(id == "flipX" ? Qt::Horizontal : Qt::Vertical);
#else
        image = image.mirrored(id == "flipX", id == "flipY");
#endif
    } else if (id == "mirror") {
        for (int y = 0; y < h; ++y) {
            auto row = image.scanLine(y);
            for (int x = 0; x < w / 2; ++x)
                std::copy_n(row + 4 * x, 4, row + 4 * (w - x - 1));
        }
    } else if (id == "rotate" || id == "panLeft" || id == "panRight" || id == "zoomIn"
               || id == "zoomOut" || id == "shake" || id == "pulse") {
        transform(image, effect, frame, frames);
    } else {
        color(image, effect);
    }
}

}
