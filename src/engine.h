// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include "project.h"
#include <QImage>
#include <QMap>
#include <atomic>
#include <functional>
#include <memory>
#include <optional>

namespace Mlt { class Filter; class Profile; class Tractor; }
class QTemporaryDir;

namespace cutkind {

bool startEngine(QString &error);
std::optional<Asset> inspectMedia(const QString &path, QString &error);

struct VideoFormat {
    const char *extension;
    const char *name;
    const char *muxer;
    bool vp9;
    bool fastStart;
};

inline constexpr VideoFormat videoFormats[] = {
    {"mp4", "MP4", "mp4", false, true},
    {"mov", "MOV", "mov", false, true},
    {"mkv", "MKV", "matroska", false, false},
    {"webm", "WebM", "webm", true, false},
};
inline constexpr int videoResolutions[] = {360, 540, 720, 1080, 1440, 2160};

struct VideoExport {
    QString extension = QStringLiteral("mp4");
    int resolution = 1080; // Preset short edge, or zero for explicit pixel dimensions.
    bool compact = false;
    QSize customSize;

    const VideoFormat *format() const;
    QSize frameSize(bool vertical) const;
    int audioKbps() const { return compact ? 128 : 192; }
    qint64 estimatedBytes(bool vertical, int frames, double coverage = 1.0) const;
};

class Engine {
public:
    Engine(const Project &project, bool preview);
    Engine(const Project &project, const VideoExport &video);
    ~Engine();
    QString error() const { return error_; }
    double videoCoverage(QSize output) const;
    QImage seek(int position);
    QPoint panLimits(const QString &id, int zoom) const;
    QImage previewFraming(const Clip &clip, int position, const FramingKey &key);
    Mlt::Tractor &tractor() const;
    Mlt::Profile &profile() const;
    static QImage imageFromFrame(void *frame);
    bool exportVideo(const QString &file, const std::atomic_bool &cancel,
                     const std::function<void(int)> &progress, QString &error);
    bool exportSpeechWav(const QString &file, const std::atomic_bool &cancel, QString &error);
private:
    bool render(const QString &file, bool audioOnly, const std::atomic_bool &cancel,
                const std::function<void(int)> &progress, QString &error);
    VideoExport video_;
    QMap<double, int> framesByAspect_;
    std::unique_ptr<QTemporaryDir> titles_;
    std::unique_ptr<Mlt::Profile> profile_;
    std::unique_ptr<Mlt::Tractor> tractor_;
    struct PictureTransform {
        std::shared_ptr<Mlt::Filter> filter;
        double relativeAspect;
        double fill;
    };
    QMap<QString, PictureTransform> transforms_;
    int duration_;
    bool rgba_ = false;
    QString error_;
};

}
