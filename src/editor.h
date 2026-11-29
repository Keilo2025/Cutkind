// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include "engine.h"
#include <QObject>
#include <QMutex>
#include <QHash>
#include <QStringList>
#include <QUrl>
#include <QVariantList>
#include <optional>
#include <thread>

namespace Mlt { class Consumer; class Event; }

namespace cutkind {

struct Images {
    QMutex mutex;
    QImage frame;
    QHash<QString, QImage> thumbnails;
};

class Editor : public QObject {
    Q_OBJECT
    Q_PROPERTY(QVariantList media READ media NOTIFY changed)
    Q_PROPERTY(QVariantList clips READ clips NOTIFY changed)
    Q_PROPERTY(QVariantList captions READ captions NOTIFY changed)
    Q_PROPERTY(int captionStyle READ captionStyle NOTIFY changed)
    Q_PROPERTY(bool captionsVisible READ captionsVisible NOTIFY changed)
    Q_PROPERTY(bool captionBusy READ captionBusy NOTIFY captionJobChanged)
    Q_PROPERTY(QString speechModelName READ speechModelName NOTIFY captionJobChanged)
    Q_PROPERTY(QVariantMap selection READ selection NOTIFY selectionChanged)
    Q_PROPERTY(int duration READ duration NOTIFY changed)
    Q_PROPERTY(int position READ position NOTIFY positionChanged)
    Q_PROPERTY(bool hasFrame READ hasFrame NOTIFY frameChanged)
    Q_PROPERTY(int frameRevision READ frameRevision NOTIFY frameChanged)
    Q_PROPERTY(bool vertical READ vertical NOTIFY changed)
    Q_PROPERTY(bool canUndo READ canUndo NOTIFY changed)
    Q_PROPERTY(bool canRedo READ canRedo NOTIFY changed)
    Q_PROPERTY(bool dirty READ dirty NOTIFY changed)
    Q_PROPERTY(bool playing READ playing NOTIFY playingChanged)
    Q_PROPERTY(bool exporting READ exporting NOTIFY exportChanged)
    Q_PROPERTY(int progress READ progress NOTIFY exportChanged)
    Q_PROPERTY(bool recoveryAvailable READ recoveryAvailable NOTIFY changed)
    Q_PROPERTY(QString projectName READ projectName NOTIFY changed)
    Q_PROPERTY(QUrl projectUrl READ projectUrl NOTIFY changed)
    Q_PROPERTY(QVariantList recentProjects READ recentProjects NOTIFY recentProjectsChanged)
    Q_PROPERTY(QString status READ status NOTIFY statusChanged)
public:
    Editor(QString recoveryPath, std::shared_ptr<Images> images);
    ~Editor() override;

    QVariantList media() const;
    QVariantList clips() const;
    QVariantList captions() const;
    int captionStyle() const { return int(project_.captionStyle); }
    bool captionsVisible() const { return project_.showCaptions; }
    bool captionBusy() const { return captionBusy_; }
    QString speechModelName() const;
    QVariantMap selection() const;
    int duration() const { return project_.duration(); }
    int position() const { return position_; }
    bool hasFrame() const { return hasFrame_; }
    int frameRevision() const { return revision_; }
    bool vertical() const { return project_.vertical; }
    bool canUndo() const { return !undo_.isEmpty(); }
    bool canRedo() const { return !redo_.isEmpty(); }
    bool dirty() const { return dirty_; }
    bool playing() const { return playbackDirection_ != 0; }
    bool exporting() const { return exporting_; }
    int progress() const { return progress_; }
    bool recoveryAvailable() const { return recoveryAvailable_; }
    QString projectName() const;
    QUrl projectUrl() const;
    QVariantList recentProjects() const;
    QString status() const { return status_; }

    Q_INVOKABLE void importMedia(const QList<QUrl> &urls);
    Q_INVOKABLE void appendAsset(int index);
    Q_INVOKABLE QVariantMap assetPlacement(int index, int frame, int track, int snapFrames) const;
    Q_INVOKABLE bool placeAsset(int index, int frame, int track);
    Q_INVOKABLE void addTitle();
    Q_INVOKABLE void select(const QString &id);
    Q_INVOKABLE void seek(int frame);
    Q_INVOKABLE void togglePlayback();
    Q_INVOKABLE void togglePlayback(int direction);
    Q_INVOKABLE void split();
    Q_INVOKABLE void remove();
    Q_INVOKABLE void rippleDelete();
    Q_INVOKABLE void duplicateClip();
    Q_INVOKABLE void trimToPlayhead(bool leading);
    Q_INVOKABLE void setClipSpeed(int speed);
    Q_INVOKABLE void setClipFades(int fadeIn, int fadeOut, int transition, bool fadeAudio);
    Q_INVOKABLE void setClipImageAdjustments(int brightness, int contrast, int saturation);
    Q_INVOKABLE QVariantMap framingAtPlayhead() const;
    Q_INVOKABLE void setClipFraming(bool fill, int x, int y, int zoom, bool keyframe);
    Q_INVOKABLE void removeFramingKey();
    Q_INVOKABLE void seekFramingKey(bool forward);
    Q_INVOKABLE void editSelection(int start, int in, int frames, int track, int volume,
                                   const QString &text);
    Q_INVOKABLE void moveClip(const QString &id, int start, int track, int snapFrames);
    Q_INVOKABLE void trimClip(const QString &id, int delta, bool leading, int snapFrames);
    Q_INVOKABLE void undo();
    Q_INVOKABLE void redo();
    Q_INVOKABLE void setVertical(bool vertical);
    Q_INVOKABLE void newProject();
    Q_INVOKABLE bool saveProject(const QUrl &url);
    Q_INVOKABLE bool openProject(const QUrl &url);
    Q_INVOKABLE void clearRecentProjects();
    Q_INVOKABLE void relink(int index, const QUrl &url);
    Q_INVOKABLE void recover();
    Q_INVOKABLE void discardRecovery();
    Q_INVOKABLE void exportVideo(const QUrl &url);
    Q_INVOKABLE void cancelExport();
    Q_INVOKABLE void setSpeechModel(const QUrl &url);
    Q_INVOKABLE void generateCaptions();
    Q_INVOKABLE void cancelCaptionJob();
    Q_INVOKABLE void importCaptions(const QUrl &url);
    Q_INVOKABLE void exportCaptions(const QUrl &url);
    Q_INVOKABLE QString addCaption();
    Q_INVOKABLE bool editCaption(const QString &id, int start, int end, const QString &text);
    Q_INVOKABLE void removeCaption(const QString &id);
    Q_INVOKABLE void setCaptionStyle(int style);
    Q_INVOKABLE void setCaptionsVisible(bool visible);

signals:
    void changed();
    void frameChanged();
    void positionChanged();
    void selectionChanged();
    void playingChanged();
    void exportChanged();
    void statusChanged();
    void captionJobChanged();
    void recentProjectsChanged();

private:
    std::optional<Clip> assetClip(int index, int frame, int track) const;
    bool insertAssetClip(Clip clip, const QString &placementError);
    void commit(Project project);
    bool replaceClip(const Clip &clip);
    bool replaceCaptions(QVector<Caption> captions, bool show);
    void refresh();
    void autosave();
    void rememberProject(const QString &path);
    void setRecentProjectPaths(QStringList paths);
    QString settingsPath() const;
    void setStatus(const QString &status);
    void setImage(QImage image);
    void stopPlayback();
    void makeThumbnail(const Asset &asset);
    const Clip *findClip(const QString &id) const;
    QVariantMap describe(const Clip &clip) const;
    int snap(int frame, const Clip &clip, int tolerance, bool snapRightEdge) const;

    Project project_;
    QVector<Project> undo_, redo_;
    QString path_, recoveryPath_, selectionId_, status_;
    QStringList recentProjectPaths_;
    bool recoveryAvailable_ = false;
    bool dirty_ = false;
    int position_ = 0;
    int revision_ = 0;
    bool hasFrame_ = false;
    std::shared_ptr<Images> images_;
    std::unique_ptr<Engine> preview_;
    std::unique_ptr<Mlt::Consumer> player_;
    std::unique_ptr<Mlt::Event> playbackEvent_;
    std::atomic_bool framePending_ = false;
    int playbackDirection_ = 0;
    unsigned playbackSession_ = 0;
    bool exporting_ = false;
    bool captionBusy_ = false;
    quint64 projectRevision_ = 0;
    QString speechModel_;
    int progress_ = 0;
    std::atomic_bool cancel_ = false;
    std::jthread worker_;
};

}
