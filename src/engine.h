// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include "project.h"
#include <QImage>
#include <atomic>
#include <functional>
#include <memory>
#include <optional>

namespace Mlt { class Profile; class Tractor; }
class QTemporaryDir;

namespace cutkind {

bool startEngine(QString &error);
std::optional<Asset> inspectMedia(const QString &path, QString &error);

class Engine {
public:
    Engine(const Project &project, bool preview);
    ~Engine();
    QString error() const { return error_; }
    QImage seek(int position);
    Mlt::Tractor &tractor() const;
    Mlt::Profile &profile() const;
    static QImage imageFromFrame(void *frame);
    bool exportMp4(const QString &file, const std::atomic_bool &cancel,
                   const std::function<void(int)> &progress, QString &error);
    bool exportSpeechWav(const QString &file, const std::atomic_bool &cancel, QString &error);
private:
    bool render(const QString &file, bool audioOnly, const std::atomic_bool &cancel,
                const std::function<void(int)> &progress, QString &error);
    std::unique_ptr<QTemporaryDir> titles_;
    std::unique_ptr<Mlt::Profile> profile_;
    std::unique_ptr<Mlt::Tractor> tractor_;
    int duration_;
    QString error_;
};

}
