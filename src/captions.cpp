// SPDX-License-Identifier: GPL-3.0-or-later
#include "captions.h"
#include "project.h"

#include <QFile>
#include <QRegularExpression>
#include <QSaveFile>
#include <QSet>
#include <QStringDecoder>
#include <algorithm>

namespace cutkind {
namespace {

constexpr int maxSubtitleBytes = 8 * 1024 * 1024;

int milliseconds(const QRegularExpressionMatch &match, int offset)
{
    const auto hours = match.captured(offset).toInt();
    const auto minutes = match.captured(offset + 1).toInt();
    const auto seconds = match.captured(offset + 2).toInt();
    if (minutes > 59 || seconds > 59)
        return -1;
    return ((hours * 60 + minutes) * 60 + seconds) * 1000 + match.captured(offset + 3).toInt();
}

int toFrame(int ms) { return int((qint64(ms) * fps + 500) / 1000); }

QString timestamp(int frame)
{
    const auto ms = (qint64(frame) * 1000 + fps / 2) / fps;
    return QStringLiteral("%1:%2:%3,%4")
        .arg(ms / 3600000, 2, 10, QLatin1Char('0'))
        .arg(ms / 60000 % 60, 2, 10, QLatin1Char('0'))
        .arg(ms / 1000 % 60, 2, 10, QLatin1Char('0'))
        .arg(ms % 1000, 3, 10, QLatin1Char('0'));
}

}

QJsonObject CaptionFormat::serialize() const
{
    return {{"font", font}, {"size", size}, {"textColor", textColor}, {"background", background},
            {"backgroundColor", backgroundColor}, {"position", position}, {"alignment", alignment}};
}

bool CaptionFormat::read(const QJsonObject &fields)
{
    const auto color = [](const QJsonValue &value) {
        static const QRegularExpression hex(QStringLiteral("\\A#[0-9a-fA-F]{6}\\z"));
        return value.isString() && (value.toString().isEmpty() || hex.match(value.toString()).hasMatch());
    };
    const auto face = fields["font"].toString();
    const auto scale = fields["size"].toInt();
    const auto y = fields["position"].toString();
    const auto x = fields["alignment"].toString();
    if ((face != "System" && face != "Serif" && face != "Mono")
        || scale < 50 || scale > 200 || scale % 10
        || !color(fields["textColor"]) || !color(fields["backgroundColor"]) || !fields["background"].isBool()
        || (y != "Top" && y != "Middle" && y != "Bottom")
        || (x != "Left" && x != "Center" && x != "Right"))
        return false;
    *this = {face, scale, fields["textColor"].toString(), fields["background"].toBool(),
             fields["backgroundColor"].toString(), y, x};
    return true;
}

bool validateCaptions(QVector<Caption> &captions, QString &error)
{
    std::ranges::sort(captions, {}, &Caption::start);
    int previousEnd = 0;
    QSet<QString> ids;
    for (const auto &cue : captions) {
        if (cue.id.isEmpty() || ids.contains(cue.id) || cue.start < 0 || cue.start > maxFrames
            || cue.frames < 1 || cue.frames > maxFrames - cue.start || cue.text.size() > 500
            || cue.text.trimmed().isEmpty() || cue.text.contains(QChar::Null)) {
            error = QStringLiteral("Caption timing or text is invalid.");
            return false;
        }
        if (cue.start < previousEnd) {
            error = QStringLiteral("Captions overlap. Adjust their start or end times.");
            return false;
        }
        ids.insert(cue.id);
        previousEnd = cue.end();
    }
    error.clear();
    return true;
}

bool readSrt(const QString &path, QVector<Caption> &captions, QString &error)
{
    QFile file(path);
    if (!file.open(QIODevice::ReadOnly)) {
        error = file.errorString();
        return false;
    }
    if (file.size() > maxSubtitleBytes) {
        error = QStringLiteral("The subtitle file exceeds the 8 MB limit.");
        return false;
    }

    QStringDecoder decoder(QStringDecoder::Utf8);
    QString text = decoder(file.readAll());
    if (decoder.hasError()) {
        error = QStringLiteral("Open a UTF-8 SRT subtitle file.");
        return false;
    }
    text.replace(QStringLiteral("\r\n"), QStringLiteral("\n"));
    text.replace(u'\r', u'\n');
    static const QRegularExpression separator(QStringLiteral("\n(?:[ \t]*\n)+"));
    static const QRegularExpression timing(QStringLiteral(
        R"(^\s*(\d{1,2}):(\d{2}):(\d{2})[,\.](\d{3})\s*-->\s*(\d{1,2}):(\d{2}):(\d{2})[,\.](\d{3})(?:\s+.*)?$)"));
    static const QRegularExpression number(QStringLiteral(R"(^\s*\d+\s*$)"));
    static const QRegularExpression markup(QStringLiteral(R"(</?(?:i|b|u|font)(?:\s+[^>]*)?>)"),
                                            QRegularExpression::CaseInsensitiveOption);
    QVector<Caption> result;
    const auto blocks = text.trimmed().split(separator, Qt::SkipEmptyParts);
    for (const auto &block : blocks) {
        const auto lines = block.split(u'\n');
        const auto at = number.match(lines.first()).hasMatch() ? 1 : 0;
        const auto match = timing.match(lines.value(at));
        const auto from = milliseconds(match, 1);
        const auto until = milliseconds(match, 5);
        if (!match.hasMatch() || lines.size() <= at + 1 || from < 0 || until <= from) {
            error = QStringLiteral("Invalid timing or text in SRT cue %1.").arg(result.size() + 1);
            return false;
        }
        const auto start = toFrame(from);
        const auto end = std::max(start + 1, toFrame(until));
        auto content = lines.sliced(at + 1).join(u'\n').trimmed();
        content.remove(markup);
        result.append({newId(), start, end - start, std::move(content)});
    }
    if (!validateCaptions(result, error))
        return false;
    captions = std::move(result);
    return true;
}

bool writeSrt(const QString &path, const QVector<Caption> &captions, QString &error)
{
    QByteArray data;
    int position = 1;
    for (const auto &cue : captions) {
        auto content = cue.text.trimmed();
        static const QRegularExpression blankLines(QStringLiteral("\n(?:[ \t]*\n)+"));
        content.replace(blankLines, QStringLiteral("\n"));
        data += QStringLiteral("%1\n%2 --> %3\n%4\n\n")
                    .arg(position++).arg(timestamp(cue.start), timestamp(cue.end()), content).toUtf8();
    }
    if (data.size() > maxSubtitleBytes) {
        error = QStringLiteral("The subtitle file exceeds the 8 MB limit.");
        return false;
    }
    QSaveFile file(path);
    if (!file.open(QIODevice::WriteOnly) || file.write(data) != data.size() || !file.commit()) {
        error = file.errorString();
        return false;
    }
    error.clear();
    return true;
}

}
