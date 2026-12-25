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
#include <variant>

namespace Mlt { class Consumer; class Event; }

namespace cutkind {

struct Images {
    QMutex mutex;
    QImage frame;
    QImage graphic;
    QImage graded, scope;
    QHash<QString, QImage> thumbnails;
};

class Editor : public QObject {
    Q_OBJECT
    Q_PROPERTY(QVariantList media READ media NOTIFY changed)
    Q_PROPERTY(QVariantList tracks READ tracks NOTIFY changed)
    Q_PROPERTY(QVariantList clips READ clips NOTIFY changed)
    Q_PROPERTY(QVariantList captions READ captions NOTIFY changed)
    Q_PROPERTY(QVariantList markers READ markers NOTIFY changed)
    Q_PROPERTY(QVariantList adjustments READ adjustments NOTIFY changed)
    Q_PROPERTY(QString captionAnimation READ captionAnimation NOTIFY changed)
    Q_PROPERTY(int captionStyle READ captionStyle NOTIFY changed)
    Q_PROPERTY(QVariantMap captionFormat READ captionFormat NOTIFY changed)
    Q_PROPERTY(bool captionsVisible READ captionsVisible NOTIFY changed)
    Q_PROPERTY(bool captionBusy READ captionBusy NOTIFY captionJobChanged)
    Q_PROPERTY(bool whisperAvailable READ whisperAvailable NOTIFY captionJobChanged)
    Q_PROPERTY(QString speechModelName READ speechModelName NOTIFY captionJobChanged)
    Q_PROPERTY(QVariantMap selection READ selection NOTIFY selectionChanged)
    Q_PROPERTY(int maxClipVolume READ maxClipVolume CONSTANT)
    Q_PROPERTY(int crossfadeLimit READ crossfadeLimit NOTIFY selectionChanged)
    Q_PROPERTY(QVariantList effectLibrary READ effectLibrary CONSTANT)
    Q_PROPERTY(QVariantList audioTransitions READ audioTransitions CONSTANT)
    Q_PROPERTY(QVariantList transitionLibrary READ transitionLibrary CONSTANT)
    Q_PROPERTY(QVariantList blendModes READ blendModes CONSTANT)
    Q_PROPERTY(QStringList fadeNames READ fadeNames CONSTANT)
    Q_PROPERTY(int duration READ duration NOTIFY changed)
    Q_PROPERTY(int position READ position NOTIFY positionChanged)
    Q_PROPERTY(bool hasFrame READ hasFrame NOTIFY frameChanged)
    Q_PROPERTY(int frameRevision READ frameRevision NOTIFY frameChanged)
    Q_PROPERTY(int gestureZoom READ gestureZoom NOTIFY frameChanged)
    Q_PROPERTY(bool vertical READ vertical NOTIFY changed)
    Q_PROPERTY(bool canUndo READ canUndo NOTIFY changed)
    Q_PROPERTY(bool canRedo READ canRedo NOTIFY changed)
    Q_PROPERTY(bool canPaste READ canPaste NOTIFY clipboardChanged)
    Q_PROPERTY(bool dirty READ dirty NOTIFY changed)
    Q_PROPERTY(bool playing READ playing NOTIFY playingChanged)
    Q_PROPERTY(bool exporting READ exporting NOTIFY exportChanged)
    Q_PROPERTY(QVariantList exportFormats READ exportFormats CONSTANT)
    Q_PROPERTY(QVariantList exportSizes READ exportSizes CONSTANT)
    Q_PROPERTY(int progress READ progress NOTIFY exportChanged)
    Q_PROPERTY(bool recoveryAvailable READ recoveryAvailable NOTIFY changed)
    Q_PROPERTY(QString projectName READ projectName NOTIFY changed)
    Q_PROPERTY(QUrl projectUrl READ projectUrl NOTIFY changed)
    Q_PROPERTY(QVariantList recentProjects READ recentProjects NOTIFY recentProjectsChanged)
    Q_PROPERTY(QString status READ status NOTIFY statusChanged)
    Q_PROPERTY(QString statusFile READ statusFile NOTIFY statusChanged)
public:
    Editor(QString recoveryPath, std::shared_ptr<Images> images);
    ~Editor() override;

    QVariantList media() const;
    QVariantList tracks() const;
    QVariantList clips() const;
    QVariantList captions() const;
    QVariantList markers() const;
    QVariantList adjustments() const;
    QString captionAnimation() const { return project_.rhythm.animation; }
    int captionStyle() const { return int(project_.captionStyle); }
    QVariantMap captionFormat() const { return project_.captionFormat.serialize().toVariantMap(); }
    bool captionsVisible() const { return project_.showCaptions; }
    bool captionBusy() const { return captionBusy_; }
    bool whisperAvailable() const;
    QString speechModelName() const;
    QVariantMap selection() const;
    int maxClipVolume() const { return Clip::maxVolume; }
    int crossfadeLimit() const;
    QVariantList effectLibrary() const;
    QVariantList transitionLibrary() const;
    QVariantList audioTransitions() const;
    QVariantList blendModes() const;
    QStringList fadeNames() const;
    int duration() const { return project_.duration(); }
    int position() const { return position_; }
    bool hasFrame() const { return hasFrame_; }
    int frameRevision() const { return revision_; }
    int gestureZoom() const { return gesture_ && gesture_->current != gesture_->start ? gesture_->current.zoom : 0; }
    bool vertical() const { return project_.vertical; }
    bool canUndo() const { return !undo_.isEmpty(); }
    bool canRedo() const { return !redo_.isEmpty(); }
    bool canPaste() const;
    bool dirty() const { return dirty_; }
    bool playing() const { return playbackDirection_ != 0; }
    bool exporting() const { return exporting_; }
    QVariantList exportFormats() const;
    QVariantList exportSizes() const;
    int progress() const { return progress_; }
    bool recoveryAvailable() const { return recoveryAvailable_; }
    QString projectName() const;
    QUrl projectUrl() const;
    QVariantList recentProjects() const;
    QString status() const { return status_; }
    QString statusFile() const { return statusFile_; }

    Q_INVOKABLE void importMedia(const QList<QUrl> &urls);
    Q_INVOKABLE void removeAsset(int index);
    Q_INVOKABLE bool copySelection(int assetIndex, const QString &captionId);
    Q_INVOKABLE void paste();
    Q_INVOKABLE void appendAsset(int index);
    Q_INVOKABLE QVariantMap assetPlacement(int index, int frame, int track, int snapFrames) const;
    Q_INVOKABLE bool placeAsset(int index, int frame, int track);
    Q_INVOKABLE QVariantMap previewVideoDrop(const QUrl &url, int frame, int track, int snapFrames);
    Q_INVOKABLE bool placeVideoDrop(int frame, int track);
    Q_INVOKABLE void clearVideoDrop() { videoDrop_.reset(); }
    Q_INVOKABLE bool addVideoTrack() { return addTrack(Kind::Video); }
    Q_INVOKABLE bool addAudioTrack() { return addTrack(Kind::Audio); }
    Q_INVOKABLE QVariantMap mixer() const;
    Q_INVOKABLE bool applyMixer(const QVariantMap &settings);
    Q_INVOKABLE void setTrackVisible(int id, bool visible);
    Q_INVOKABLE void addTitle();
    Q_INVOKABLE QVariantMap graphicAtPlayhead() const;
    Q_INVOKABLE QVariantMap graphicPose(const QVariantMap &value, int local) const;
    Q_INVOKABLE QString graphicPreview(const QVariantMap &value, int local) const;
    Q_INVOKABLE bool editGraphic(int original, const QVariantMap &value, int local);
    Q_INVOKABLE void select(const QString &id);
    Q_INVOKABLE void seek(int frame);
    Q_INVOKABLE void togglePlayback();
    Q_INVOKABLE void togglePlayback(int direction);
    Q_INVOKABLE void split();
    Q_INVOKABLE void extractAudio();
    Q_INVOKABLE void remove();
    Q_INVOKABLE void rippleDelete();
    Q_INVOKABLE void duplicateClip();
    Q_INVOKABLE void trimToPlayhead(bool leading);
    Q_INVOKABLE void setClipSpeed(int speed);
    Q_INVOKABLE int sourceOffset(int position) const;
    Q_INVOKABLE void setSpeedKey(int frame, int speed);
    Q_INVOKABLE void setFreeze(int frame, int frames);
    Q_INVOKABLE void resetTiming();
    Q_INVOKABLE void toggleMarker();
    Q_INVOKABLE void addBeats(int bpm);
    Q_INVOKABLE void clearMarkers();
    Q_INVOKABLE void seekMarker();
    Q_INVOKABLE void splitAtMarker();
    Q_INVOKABLE void setTitleStyle(const QString &style);
    Q_INVOKABLE void setCaptionAnimation(const QString &name);
    Q_INVOKABLE void setAdjustment(int index, int start, int end, const QString &id, int amount);
    Q_INVOKABLE void removeAdjustment(int index);
    Q_INVOKABLE void setCrossfade(int frames);
    Q_INVOKABLE void setClipTransition(int frames, const QString &style, int easing);
    Q_INVOKABLE void addEffect(const QString &id);
    Q_INVOKABLE void setBlendMode(const QString &id);
    Q_INVOKABLE void updateEffect(int index, int amount, bool enabled);
    Q_INVOKABLE void toggleEffectKey(int index);
    Q_INVOKABLE QVariantMap effectAtFrame(int index, int position) const;
    Q_INVOKABLE void moveEffect(int index, int destination);
    Q_INVOKABLE void removeEffect(int index);
    Q_INVOKABLE void setClipFades(int fadeIn, int fadeOut, int transition, bool fadeAudio);
    Q_INVOKABLE void setClipImageAdjustments(int brightness, int contrast, int saturation);
    Q_INVOKABLE QVariantMap beginGrade();
    Q_INVOKABLE QString loadCube(const QUrl &url);
    Q_INVOKABLE bool updateGrade(const QVariantMap &values, bool waveform, bool save);
    Q_INVOKABLE QVariantMap framingAtPlayhead() const;
    Q_INVOKABLE void setClipFill(bool fill);
    Q_INVOKABLE void setClipZoom(int zoom);
    Q_INVOKABLE QPoint clipPanLimits(int zoom) const;
    Q_INVOKABLE void beginClipGesture();
    Q_INVOKABLE void updateClipPan(double dx, double dy);
    Q_INVOKABLE void updateClipPinch(double scale, double x, double y);
    Q_INVOKABLE void finishClipGesture(bool apply);
    Q_INVOKABLE void setClipFraming(bool fill, int x, int y, int zoom, bool keyframe);
    Q_INVOKABLE void removeFramingKey();
    Q_INVOKABLE void seekFramingKey(bool forward);
    Q_INVOKABLE void editSelection(int start, int in, int frames, int track, int volume,
                                   const QString &text, int audioIn = -1, int audioOut = -1);
    Q_INVOKABLE void setClipVolume(const QString &id, int volume);
    Q_INVOKABLE void moveClip(const QString &id, int start, int track, int snapFrames);
    Q_INVOKABLE void trimClip(const QString &id, int delta, bool leading, int snapFrames);
    Q_INVOKABLE void undo();
    Q_INVOKABLE void redo();
    Q_INVOKABLE void setVertical(bool vertical);
    Q_INVOKABLE void newProject();
    Q_INVOKABLE bool saveProject(const QUrl &url);
    Q_INVOKABLE void showInFinder();
    Q_INVOKABLE bool openProject(const QUrl &url);
    Q_INVOKABLE void clearRecentProjects();
    Q_INVOKABLE void relink(int index, const QUrl &url);
    Q_INVOKABLE void recover();
    Q_INVOKABLE void discardRecovery();
    Q_INVOKABLE QVariantMap exportSummary(const QString &extension, int resolution, bool compact,
                                           const QSize &customSize) const;
    Q_INVOKABLE QString exportFileName(const QString &name, const QString &extension) const;
    Q_INVOKABLE void exportVideo(const QUrl &folder, const QString &name,
                                 const QString &extension = QStringLiteral("mp4"),
                                 int resolution = 1080, bool compact = false,
                                 const QSize &customSize = QSize(), bool replace = false);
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
    Q_INVOKABLE void setCaptionFormat(const QVariantMap &fields);
    Q_INVOKABLE void setCaptionsVisible(bool visible);

signals:
    void clipboardChanged();
    void changed();
    void frameChanged();
    void positionChanged();
    void selectionChanged();
    void timelineItemPasted(const QString &captionId);
    void playingChanged();
    void exportChanged();
    void videoExported(const QUrl &file, const QString &fileName);
    void exportReplacementRequested(const QUrl &folder, const QString &fileName);
    void statusChanged();
    void captionJobChanged();
    void recentProjectsChanged();

private:
    bool addTrack(Kind kind);
    QVariantMap placementFor(const Project &project, int index, int frame, int track, int snapFrames) const;
    bool placeMedia(Project next, int index, int frame, int track);
    bool insertClip(Project next, Clip clip, bool fromMedia, const QString &placementError);
    bool appendAudio(Project &next, const Clip &video);
    const Clip *matchingAudio(const Clip &video) const;
    void commit(Project project);
    Timing timingFor(const Clip &clip) const;
    void retimeSelection(const Clip &clip, const Timing &timing);
    bool replaceClip(Clip clip);
    void adjustFraming(const Clip &selected, FramingKey key);
    void previewFraming(const Clip &clip, const FramingKey &key);
    void deleteSelection(bool ripple);
    bool replaceCaptions(QVector<Caption> captions, bool show);
    void refresh();
    void autosave();
    void rememberProject(const QString &path);
    void setRecentProjectPaths(QStringList paths);
    QString settingsPath() const;
    void setStatus(const QString &status, const QString &file = {});
    void reportSavedFile(const QString &path, bool exported = false);
    void setImage(QImage image);
    void stopPlayback();
    void makeThumbnail(const Asset &asset);
    void prepareLoadedMedia();
    const Clip *findClip(const QString &id) const;
    QVariantMap describe(const Clip &clip) const;
    int snap(int frame, const Clip &clip, int tolerance, bool snapRightEdge) const;

    struct CopiedClip {
        Clip clip;
        QString sourcePath;
        bool fromMedia = false;
    };
    std::variant<CopiedClip, Caption> copied_;
    QByteArray clipboardId_;
    struct VideoDrop {
        QUrl url;
        Project project;
        int index = -1;
    };
    std::optional<VideoDrop> videoDrop_;
    Project project_;
    QVector<Project> undo_, redo_;
    QString path_, recoveryPath_, selectionId_, status_, statusFile_;
    QStringList recentProjectPaths_;
    bool recoveryAvailable_ = false;
    bool dirty_ = false;
    int position_ = 0;
    int revision_ = 0;
    bool hasFrame_ = false;
    QString gradingId_;
    QImage gradeSource_;
    ColorCube gradingLut_;
    std::shared_ptr<Images> images_;
    std::unique_ptr<Engine> preview_;
    struct ClipGesture {
        FramingKey start, current;
        QPoint limits;
        std::unique_ptr<Engine> firstZoom;
    };
    std::optional<ClipGesture> gesture_;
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
