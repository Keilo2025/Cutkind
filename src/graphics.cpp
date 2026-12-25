// SPDX-License-Identifier: GPL-3.0-or-later
#include "project.h"
#include <QJsonArray>
#include <QPainter>
#include <QPainterPath>
#include <QRegularExpression>
#include <algorithm>
#include <cmath>

namespace cutkind {

QJsonObject GraphicKey::json() const
{
    return {{"frame", frame}, {"x", x}, {"y", y}, {"scale", scale}, {"rotation", rotation},
            {"opacity", opacity}, {"width", width}, {"height", height}};
}

QJsonObject Graphic::json() const
{
    QJsonArray poses;
    for (const auto &key : keys)
        poses.append(key.json());
    return {{"start", start}, {"frames", frames}, {"style", style}, {"font", font},
            {"text", text}, {"detail", detail}, {"color", color}, {"mask", mask}, {"keys", poses}};
}

bool Graphic::read(const QJsonObject &value)
{
    start = value["start"].toInt(-1);
    frames = value["frames"].toInt();
    style = value["style"].toString();
    font = value["font"].toString();
    text = value["text"].toString();
    detail = value["detail"].toString();
    color = value["color"].toString();
    mask = value["mask"].toString();
    static const QRegularExpression hex("^#[A-Fa-f0-9]{6}\\z");
    static const QRegularExpression control("[\\x00\\r\\n]");
    if (start < 0 || start >= maxFrames || frames <= 0 || frames > maxFrames - start
        || (style != "Lower third" && style != "Title")
        || (font != "System" && font != "Serif" && font != "Mono")
        || (mask != "None" && mask != "Rectangle" && mask != "Ellipse")
        || text.trimmed().isEmpty() || text.size() > 100 || !value["detail"].isString()
        || detail.size() > 100 || text.contains(control) || detail.contains(control)
        || !hex.match(color).hasMatch())
        return false;
    keys.clear();
    const auto poses = value["keys"].toArray();
    if (poses.isEmpty() || poses.size() > 5000)
        return false;
    for (const auto &pose : poses) {
        const auto p = pose.toObject();
        GraphicKey key{p["frame"].toInt(-1), p["x"].toInt(-101), p["y"].toInt(-101),
                       p["scale"].toInt(), p["rotation"].toInt(-361), p["opacity"].toInt(-1),
                       p["width"].toInt(-1), p["height"].toInt(-1)};
        if (key.frame < 0 || key.frame >= frames || (!keys.isEmpty() && key.frame <= keys.last().frame)
            || key.x < -100 || key.x > 100 || key.y < -100 || key.y > 100 || key.scale < 25 || key.scale > 400
            || key.rotation < -360 || key.rotation > 360 || key.opacity < 0 || key.opacity > 100
            || key.width < 0 || key.width > 100 || key.height < 0 || key.height > 100)
            return false;
        keys.append(key);
    }
    return true;
}

GraphicKey Graphic::at(int local) const
{
    const auto right = std::ranges::upper_bound(keys, local, {}, &GraphicKey::frame);
    auto pose = right == keys.begin() ? keys.first() : *std::prev(right);
    if (right != keys.begin() && right != keys.end()) {
        const auto mix = [&](int a, int b) {
            return int(std::floor(a + double(b - a) * (local - pose.frame) / (right->frame - pose.frame) + .5));
        };
        pose.x = mix(pose.x, right->x);
        pose.y = mix(pose.y, right->y);
        pose.scale = mix(pose.scale, right->scale);
        pose.rotation = mix(pose.rotation, right->rotation);
        pose.opacity = mix(pose.opacity, right->opacity);
        pose.width = mix(pose.width, right->width);
        pose.height = mix(pose.height, right->height);
    }
    pose.frame = local;
    return pose;
}

QImage Graphic::render(QSize size, int local) const
{
    QImage image(size, QImage::Format_RGBA8888);
    image.fill(Qt::transparent);
    const auto pose = at(local);
    if (!pose.opacity || (mask != "None" && (!pose.width || !pose.height)))
        return image;
    const double w = size.width(), h = size.height(), unit = std::min(w, h);
    const bool lower = style == "Lower third";
    const double bw = lower ? std::min(.8 * w, 1.12 * unit) : .8 * w, bh = .2 * unit;
    QPainter painter(&image);
    painter.setRenderHints(QPainter::Antialiasing | QPainter::TextAntialiasing);
    painter.translate((lower ? .1 * w + bw / 2 : w / 2) + w * pose.x / 100.,
                      h * ((lower ? .8 : .5) + pose.y / 100.));
    painter.rotate(pose.rotation);
    painter.scale(pose.scale / 100., pose.scale / 100.);
    painter.translate(-bw / 2, -bh / 2);
    const double mw = bw * pose.width / 100., mh = bh * pose.height / 100.;
    if (mask == "Rectangle")
        painter.setClipRect(QRectF(0, (bh - mh) / 2, mw, mh));
    if (mask == "Ellipse") {
        QPainterPath path;
        path.addEllipse(QRectF((bw - mw) / 2, (bh - mh) / 2, mw, mh));
        painter.setClipPath(path);
    }
    if (lower) {
        painter.fillRect(QRectF(0, 0, bw, bh), QColor(18, 17, 24, 235));
        painter.fillRect(QRectF(0, 0, .012 * unit, bh), QColor(color));
    }
    const auto line = [&](const QString &value, double center, double pixels, QColor ink, bool bold) {
        QFont face;
        if (font != "System")
            face.setFamily(font == "Serif" ? "Georgia" : "Menlo");
        face.setBold(bold);
        face.setPixelSize(100);
        QFontMetricsF metrics(face);
        const double pad = lower ? .04 * unit : 0;
        const double width = metrics.horizontalAdvance(value);
        const double factor = std::min(pixels / 100., (bw - 2 * pad) / std::max(1., width));
        painter.save();
        painter.translate(lower ? pad : (bw - width * factor) / 2, center);
        painter.scale(factor, factor);
        painter.setFont(face);
        painter.setPen(ink);
        painter.drawText(QPointF(0, (metrics.ascent() - metrics.descent()) / 2), value);
        painter.restore();
    };
    line(text, bh * (detail.isEmpty() ? .5 : .34), unit * (lower ? .064 : .083),
         lower ? QColor(Qt::white) : QColor(color), true);
    if (!detail.isEmpty())
        line(detail, bh * .73, .04 * unit, lower ? QColor(color) : QColor(Qt::white), false);
    painter.end();
    // Apply opacity once to the combined artwork, including overlapping glyphs and panel.
    if (pose.opacity < 100) {
        auto *pixels = image.bits();
        const auto bytes = image.sizeInBytes();
        for (qsizetype i = 3; i < bytes; i += 4)
            pixels[i] = uchar(pixels[i] * pose.opacity / 100);
    }
    return image;
}

}
