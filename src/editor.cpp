// SPDX-License-Identifier: GPL-3.0-or-later
#include "editor.h"
#include <Mlt.h>
#include <QCryptographicHash>
#include <QDir>
#include <QFileInfo>
#include <QSettings>
#include <QTemporaryFile>
#include <algorithm>
#include <cstdio>

namespace cutkind {
namespace {

constexpr int recentProjectLimit = 10;

QString mediaLabel(Kind kind)
{
    switch (kind) {
    case Kind::Audio: return QStringLiteral("Audio");
    case Kind::Image: return QStringLiteral("Image");
    case Kind::Title: return QStringLiteral("Title");
    default: return QStringLiteral("Video");
    }
}

QString thumbnailKey(const QString &path)
{
    return QString::fromLatin1(QCryptographicHash::hash(path.toUtf8(), QCryptographicHash::Sha256).toHex());
}

QString localDestination(const QUrl &url, const QString &extension)
{
    auto path = url.toLocalFile();
    if (!path.isEmpty() && !path.endsWith(extension, Qt::CaseInsensitive))
        path += extension;
    return path;
}

}

Editor::Editor(QString recoveryPath, std::shared_ptr<Images> images)
    : recoveryPath_(std::move(recoveryPath)), recoveryAvailable_(QFileInfo::exists(recoveryPath_)),
      images_(std::move(images))
{
    const QSettings settings(settingsPath(), QSettings::IniFormat);
    recentProjectPaths_ = settings.value("recentProjects").toStringList().mid(0, recentProjectLimit);
}

Editor::~Editor()
{
    stopPlayback();
    cancel_ = true;
    if (worker_.joinable())
        worker_.join();
}

QString Editor::projectName() const
{
    return path_.isEmpty() ? QStringLiteral("Untitled project") : QFileInfo(path_).completeBaseName();
}

QUrl Editor::projectUrl() const { return path_.isEmpty() ? QUrl{} : QUrl::fromLocalFile(path_); }

QVariantList Editor::recentProjects() const
{
    QVariantList projects;
    for (const auto &path : recentProjectPaths_) {
        projects.append(QVariantMap{{"name", QFileInfo(path).completeBaseName()},
                                    {"url", QUrl::fromLocalFile(path)}});
    }
    return projects;
}

QString Editor::settingsPath() const
{
    return QFileInfo(recoveryPath_).absoluteDir().filePath("settings.ini");
}

void Editor::setRecentProjectPaths(QStringList paths)
{
    if (paths == recentProjectPaths_)
        return;
    recentProjectPaths_ = std::move(paths);
    QSettings settings(settingsPath(), QSettings::IniFormat);
    settings.setValue("recentProjects", recentProjectPaths_);
    emit recentProjectsChanged();
}

void Editor::rememberProject(const QString &path)
{
    auto paths = recentProjectPaths_;
    const auto absolutePath = QDir::cleanPath(QFileInfo(path).absoluteFilePath());
    paths.removeAll(absolutePath);
    paths.prepend(absolutePath);
    setRecentProjectPaths(paths.mid(0, recentProjectLimit));
}

void Editor::clearRecentProjects()
{
    setRecentProjectPaths({});
}

QVariantList Editor::media() const
{
    QVariantList result;
    for (const auto &asset : project_.assets) {
        const auto label = mediaLabel(asset.kind);
        const bool missing = !QFileInfo(asset.path).isReadable();
        const auto key = thumbnailKey(asset.path);
        const QMutexLocker lock(&images_->mutex);
        result.append(QVariantMap{{"name", QFileInfo(asset.path).fileName()}, {"kind", label},
                                  {"frames", asset.frames}, {"missing", missing},
                                  {"thumbnail", !missing && images_->thumbnails.contains(key)
                                   ? QStringLiteral("image://cutkind/") + key : QString{}}});
    }
    return result;
}

QVariantMap Editor::describe(const Clip &clip) const
{
    const Asset *asset = clip.asset >= 0 ? &project_.assets.at(clip.asset) : nullptr;
    const auto key = asset ? thumbnailKey(asset->path) : QString{};
    const QMutexLocker lock(&images_->mutex);
    const bool missing = asset && !QFileInfo(asset->path).isReadable();
    const auto &adjustments = clip.effects.imageAdjustments;
    return {{"id", clip.id}, {"name", asset ? QFileInfo(asset->path).fileName() : clip.text},
            {"kind", mediaLabel(asset ? asset->kind : Kind::Title)}, {"track", int(clip.track)},
            {"start", clip.start}, {"in", clip.in}, {"frames", clip.frames},
            {"text", clip.text}, {"volume", clip.volume}, {"limit", project_.sourceLimit(clip)},
            {"speed", clip.effects.speed}, {"fadeIn", clip.effects.fadeIn},
            {"fadeOut", clip.effects.fadeOut}, {"fadeAudio", clip.effects.fadeAudio},
            {"transition", int(clip.effects.transition)}, {"fill", clip.effects.fill},
            {"brightness", adjustments.brightness}, {"contrast", adjustments.contrast},
            {"saturation", adjustments.saturation},
            {"missing", missing}, {"thumbnail", !missing && images_->thumbnails.contains(key)
                ? QStringLiteral("image://cutkind/") + key : QString{}}};
}

QVariantList Editor::clips() const
{
    QVariantList result;
    for (const auto &clip : project_.clips)
        result.append(describe(clip));
    return result;
}

const Clip *Editor::findClip(const QString &id) const
{
    const auto it = std::ranges::find(project_.clips, id, &Clip::id);
    return it == project_.clips.end() ? nullptr : &*it;
}

QVariantMap Editor::selection() const
{
    const auto clip = findClip(selectionId_);
    return clip ? describe(*clip) : QVariantMap{};
}

void Editor::select(const QString &id)
{
    selectionId_ = id;
    emit selectionChanged();
}

void Editor::setStatus(const QString &status)
{
    status_ = status;
    emit statusChanged();
}

void Editor::setImage(QImage image)
{
    hasFrame_ = !image.isNull();
    {
        const QMutexLocker lock(&images_->mutex);
        images_->frame = std::move(image);
    }
    ++revision_;
    emit frameChanged();
}

void Editor::seek(int frame)
{
    stopPlayback();
    position_ = std::clamp(frame, 0, std::max(0, duration() - 1));
    if (preview_)
        setImage(preview_->seek(position_));
    emit positionChanged();
}

void Editor::refresh()
{
    ++projectRevision_;
    stopPlayback();
    preview_ = duration() ? std::make_unique<Engine>(project_, true) : nullptr;
    if (preview_ && !preview_->error().isEmpty())
        setStatus(preview_->error());
    if (!findClip(selectionId_))
        selectionId_.clear();
    if (!preview_)
        setImage({});
    emit changed();
    emit selectionChanged();
    seek(position_);
}

void Editor::commit(Project project)
{
    undo_.append(project_);
    if (undo_.size() > 60)
        undo_.removeFirst();
    redo_.clear();
    project_ = std::move(project);
    dirty_ = true;
    setStatus({});
    autosave();
    refresh();
}

void Editor::makeThumbnail(const Asset &asset)
{
    if (asset.kind == Kind::Audio || !QFileInfo(asset.path).isReadable())
        return;
    const auto key = thumbnailKey(asset.path);
    {
        const QMutexLocker lock(&images_->mutex);
        if (images_->thumbnails.contains(key))
            return;
    }
    Project sample;
    sample.vertical = false;
    sample.assets.append(asset);
    sample.clips.append({newId(), 0, Track::Video, 0, 0, std::min(asset.frames, fps)});
    Engine source(sample, true);
    const auto thumbnail = source.seek(sample.duration() / 4).scaledToWidth(160, Qt::SmoothTransformation);
    if (!thumbnail.isNull()) {
        const QMutexLocker lock(&images_->mutex);
        images_->thumbnails.insert(key, thumbnail);
    }
}

void Editor::importMedia(const QList<QUrl> &urls)
{
    Project next = project_;
    QStringList errors;
    for (const auto &url : urls) {
        QString error;
        const auto asset = inspectMedia(url.toLocalFile(), error);
        if (!asset) {
            errors.append(error);
        } else if (std::ranges::find(next.assets, asset->path, &Asset::path) == next.assets.end()) {
            makeThumbnail(*asset);
            next.assets.append(*asset);
        }
    }
    if (next.assets.size() != project_.assets.size())
        commit(std::move(next));
    if (!errors.isEmpty())
        setStatus(errors.join(QStringLiteral(" · ")));
}

void Editor::appendAsset(int index)
{
    if (index < 0 || index >= project_.assets.size())
        return;
    const auto track = project_.assets.at(index).kind == Kind::Audio ? Track::Audio : Track::Video;
    int start = 0;
    for (const auto &clip : project_.clips) {
        if (clip.track == track)
            start = std::max(start, clip.end());
    }
    insertAssetClip(*assetClip(index, start, int(track)),
                    QStringLiteral("This clip would exceed the timeline limit."));
}

std::optional<Clip> Editor::assetClip(int index, int frame, int track) const
{
    if (index < 0 || index >= project_.assets.size() || track < int(Track::Audio) || track > int(Track::Titles))
        return std::nullopt;
    const auto &asset = project_.assets.at(index);
    return Clip{{}, index, Track(track), std::clamp(frame, 0, maxFrames), 0,
                asset.kind == Kind::Image ? fps * 3 : asset.frames};
}

QVariantMap Editor::assetPlacement(int index, int frame, int track, int snapFrames) const
{
    if (auto clip = assetClip(index, frame, track)) {
        clip->start = snap(clip->start, *clip, std::clamp(snapFrames, 0, fps), true);
        return {{"start", clip->start}, {"frames", clip->frames}, {"track", track},
                {"valid", project_.canPlace(*clip)}};
    }
    return {};
}

bool Editor::placeAsset(int index, int frame, int track)
{
    const auto clip = assetClip(index, frame, track);
    return clip && insertAssetClip(*clip, QStringLiteral(
        "This clip overlaps another clip, exceeds its media, or cannot use that track."));
}

bool Editor::insertAssetClip(Clip clip, const QString &placementError)
{
    if (!QFileInfo(project_.assets.at(clip.asset).path).isReadable()) {
        setStatus(QStringLiteral("Relink this media before adding it."));
        return false;
    }
    if (!project_.canPlace(clip)) {
        setStatus(placementError);
        return false;
    }

    Project next = project_;
    clip.id = newId();
    next.clips.append(clip);
    selectionId_ = clip.id;
    position_ = clip.start;
    commit(std::move(next));
    return true;
}

void Editor::addTitle()
{
    Project next = project_;
    const Clip clip{newId(), -1, Track::Titles, position_, 0, fps * 3, 100, QStringLiteral("Your title")};
    if (!next.canPlace(clip)) {
        setStatus(QStringLiteral("Move the playhead to a free three-second area on the title track."));
        return;
    }
    next.clips.append(clip);
    selectionId_ = clip.id;
    commit(std::move(next));
}

bool Editor::replaceClip(const Clip &clip)
{
    if (!project_.canPlace(clip)) {
        setStatus(QStringLiteral("Clip overlaps another clip, exceeds its media, or cannot use that track."));
        return false;
    }
    auto next = project_;
    const auto it = std::ranges::find(next.clips, clip.id, &Clip::id);
    if (it == next.clips.end() || *it == clip)
        return false;
    *it = clip;
    selectionId_ = clip.id;
    commit(std::move(next));
    return true;
}

void Editor::editSelection(int start, int in, int frames, int track, int volume, const QString &text)
{
    const auto selected = findClip(selectionId_);
    if (!selected || track < int(Track::Audio) || track > int(Track::Titles))
        return;
    auto clip = *selected;
    clip.track = Track(track);
    clip.start = start;
    clip.in = in;
    clip.frames = frames;
    clip.volume = volume;
    if (clip.asset < 0)
        clip.text = text;
    replaceClip(clip);
}

int Editor::snap(int frame, const Clip &clip, int tolerance, bool checkEnd) const
{
    int result = frame;
    int best = tolerance + 1;
    const auto consider = [&](int boundary) {
        for (const int offset : {0, checkEnd ? clip.frames : 0}) {
            const int candidate = boundary - offset;
            const int distance = std::abs(frame - candidate);
            if (candidate >= 0 && distance < best) {
                best = distance;
                result = candidate;
            }
        }
    };
    consider(0);
    consider(position_);
    for (const auto &other : project_.clips) {
        if (other.id != clip.id) {
            consider(other.start);
            consider(other.end());
        }
    }
    return result;
}

void Editor::moveClip(const QString &id, int start, int track, int snapFrames)
{
    const auto existing = findClip(id);
    if (!existing || track < int(Track::Audio) || track > int(Track::Titles))
        return;
    auto clip = *existing;
    clip.track = Track(track);
    clip.start = snap(std::clamp(start, 0, maxFrames), clip, std::clamp(snapFrames, 0, fps), true);
    replaceClip(clip);
}

void Editor::trimClip(const QString &id, int delta, bool leading, int snapFrames)
{
    const auto existing = findClip(id);
    if (!existing)
        return;
    auto clip = *existing;
    const auto edge = leading ? clip.start : clip.end();
    const auto end = snap(std::clamp(edge + std::clamp(delta, -maxFrames, maxFrames), 0, maxFrames),
                          clip, std::clamp(snapFrames, 0, fps), false);
    const auto shift = end - edge;
    if (leading) {
        clip.start += shift;
        clip.in += shift;
        clip.frames -= shift;
    } else {
        clip.frames += shift;
    }
    replaceClip(clip);
}

void Editor::split()
{
    const auto original = findClip(selectionId_);
    if (!original || position_ <= original->start || position_ >= original->end()) {
        setStatus(QStringLiteral("Place the playhead inside the selected clip to split it."));
        return;
    }
    auto next = project_;
    auto left = std::ranges::find(next.clips, selectionId_, &Clip::id);
    auto right = *original;
    right.id = newId();
    const int cut = position_ - original->start;
    right.in += cut;
    right.start += cut;
    right.frames -= cut;
    left->frames = cut;
    left->effects.fadeOut = 0;
    right.effects.fadeIn = 0;
    next.clips.append(right);
    selectionId_ = right.id;
    commit(std::move(next));
}

void Editor::remove()
{
    if (!findClip(selectionId_))
        return;
    auto next = project_;
    next.clips.removeIf([&](const Clip &clip) { return clip.id == selectionId_; });
    commit(std::move(next));
}

void Editor::rippleDelete()
{
    const auto selected = findClip(selectionId_);
    if (!selected)
        return;
    const auto clip = *selected;
    auto next = project_;
    next.clips.removeIf([&](const Clip &item) { return item.id == clip.id; });
    for (auto &item : next.clips) {
        if (item.track == clip.track && item.start >= clip.end())
            item.start -= clip.frames;
    }
    position_ = clip.start;
    commit(std::move(next));
}

void Editor::duplicateClip()
{
    const auto selected = findClip(selectionId_);
    if (!selected)
        return;
    auto copy = *selected;
    copy.id = newId();
    copy.start = selected->end();
    auto next = project_;
    for (auto &item : next.clips) {
        if (item.track == copy.track && item.start >= copy.start) {
            if (item.end() + copy.frames > maxFrames) {
                setStatus(QStringLiteral("The duplicate would exceed the timeline limit."));
                return;
            }
            item.start += copy.frames;
        }
    }
    if (!next.canPlace(copy)) {
        setStatus(QStringLiteral("The duplicate would exceed the timeline limit."));
        return;
    }
    next.clips.append(copy);
    selectionId_ = copy.id;
    position_ = copy.start;
    commit(std::move(next));
}

void Editor::trimToPlayhead(bool leading)
{
    const auto clip = findClip(selectionId_);
    if (!clip || position_ <= clip->start || position_ >= clip->end())
        return;
    trimClip(clip->id, position_ - (leading ? clip->start : clip->end()), leading, 0);
}

void Editor::setClipSpeed(int speed)
{
    const auto selected = findClip(selectionId_);
    if (!selected || selected->asset < 0 || project_.assets.at(selected->asset).kind == Kind::Image
        || speed < 25 || speed > 400 || speed == selected->effects.speed)
        return;
    auto clip = *selected;
    const auto retime = [previous = clip.effects.speed, speed](int frame) {
        return frame * previous / speed;
    };
    clip.effects.speed = speed;
    const int limit = project_.sourceLimit(clip);
    clip.in = std::min(retime(selected->in), limit - 1);
    clip.frames = std::clamp(retime(selected->in + selected->frames) - clip.in, 1, limit - clip.in);
    QVector<FramingKey> keys;
    for (auto key : clip.effects.framing) {
        key.frame = std::min(retime(key.frame), maxFrames - 1);
        if (!keys.isEmpty() && keys.last().frame == key.frame)
            keys.last() = key;
        else
            keys.append(key);
    }
    clip.effects.framing = std::move(keys);
    auto next = project_;
    const int shift = clip.frames - selected->frames;
    for (auto &item : next.clips) {
        if (item.id == clip.id) {
            item = clip;
        } else if (item.track == clip.track && item.start >= selected->end()) {
            if (item.end() + shift > maxFrames) {
                setStatus(QStringLiteral("This speed would exceed the timeline limit."));
                return;
            }
            item.start += shift;
        }
    }
    if (!next.canPlace(clip)) {
        setStatus(QStringLiteral("This speed would exceed the timeline limit."));
        return;
    }
    if (position_ >= clip.start && position_ < selected->end())
        position_ = clip.start + std::min(retime(position_ - clip.start), clip.frames - 1);
    commit(std::move(next));
}

void Editor::setClipFades(int fadeIn, int fadeOut, int transition, bool fadeAudio)
{
    const auto selected = findClip(selectionId_);
    if (!selected || transition < 0 || transition > int(Transition::FadeThroughBlack))
        return;
    auto clip = *selected;
    clip.effects.fadeIn = std::clamp(fadeIn, 0, clip.frames - 1);
    clip.effects.fadeOut = std::clamp(fadeOut, 0, clip.frames - 1);
    clip.effects.transition = Transition(transition);
    clip.effects.fadeAudio = fadeAudio;
    replaceClip(clip);
}

void Editor::setClipImageAdjustments(int brightness, int contrast, int saturation)
{
    const auto selected = findClip(selectionId_);
    const ImageAdjustments adjustments{brightness, contrast, saturation};
    if (!selected || selected->asset < 0 || selected->track == Track::Audio || !adjustments.isValid())
        return;

    auto clip = *selected;
    clip.effects.imageAdjustments = adjustments;
    replaceClip(clip);
}

QVariantMap Editor::framingAtPlayhead() const
{
    const auto clip = findClip(selectionId_);
    if (!clip || clip->track == Track::Audio)
        return {};
    const int frame = clip->in + position_ - clip->start;
    const auto &keys = clip->effects.framing;
    const int end = clip->in + clip->frames;
    const bool inside = frame >= clip->in && frame < end;
    const bool keyed = inside && std::ranges::binary_search(keys, frame, {}, &FramingKey::frame);
    const auto key = clip->effects.framingAt(std::clamp(frame, clip->in, end - 1));
    return {{"x", key.x}, {"y", key.y}, {"zoom", key.zoom}, {"inside", inside}, {"keyed", keyed},
            {"previous", std::ranges::any_of(keys, [&](const auto &item) {
                return item.frame >= clip->in && item.frame < frame && item.frame < end;
            })}, {"next", std::ranges::any_of(keys, [&](const auto &item) {
                return item.frame >= clip->in && item.frame > frame && item.frame < end;
            })}};
}

void Editor::setClipFraming(bool fill, int x, int y, int zoom, bool keyframe)
{
    const auto selected = findClip(selectionId_);
    if (!selected || selected->track == Track::Audio
        || (keyframe && (position_ < selected->start || position_ >= selected->end())))
        return;
    auto clip = *selected;
    auto &keys = clip.effects.framing;
    clip.effects.fill = fill;
    if (!keyframe) {
        keys = {{0, x, y, zoom}};
    } else {
        const int frame = clip.in + position_ - clip.start;
        if (keys.isEmpty() && frame != clip.in)
            keys.append({clip.in});
        const auto entry = std::ranges::lower_bound(keys, frame, {}, &FramingKey::frame);
        const FramingKey key{frame, x, y, zoom};
        if (entry != keys.end() && entry->frame == frame)
            *entry = key;
        else
            keys.insert(entry, key);
    }
    replaceClip(clip);
}

void Editor::removeFramingKey()
{
    const auto selected = findClip(selectionId_);
    if (!selected || position_ < selected->start || position_ >= selected->end())
        return;
    auto clip = *selected;
    const int frame = clip.in + position_ - clip.start;
    if (clip.effects.framing.removeIf([frame](const auto &key) { return key.frame == frame; }))
        replaceClip(clip);
}

void Editor::seekFramingKey(bool forward)
{
    const auto clip = findClip(selectionId_);
    if (!clip)
        return;
    int target = forward ? clip->end() : clip->start - 1;
    for (const auto &key : clip->effects.framing) {
        const int frame = clip->start + key.frame - clip->in;
        if (frame >= clip->start && frame < clip->end()) {
            if (forward && frame > position_)
                target = std::min(target, frame);
            else if (!forward && frame < position_)
                target = std::max(target, frame);
        }
    }
    if (target >= clip->start && target < clip->end())
        seek(target);
}

void Editor::undo()
{
    if (undo_.isEmpty())
        return;
    redo_.append(project_);
    project_ = undo_.takeLast();
    dirty_ = true;
    autosave();
    refresh();
}

void Editor::redo()
{
    if (redo_.isEmpty())
        return;
    undo_.append(project_);
    project_ = redo_.takeLast();
    dirty_ = true;
    autosave();
    refresh();
}

void Editor::setVertical(bool vertical)
{
    if (project_.vertical == vertical)
        return;
    auto next = project_;
    next.vertical = vertical;
    commit(std::move(next));
}

void Editor::newProject()
{
    project_ = {};
    path_.clear();
    position_ = 0;
    dirty_ = false;
    undo_.clear();
    redo_.clear();
    selectionId_.clear();
    discardRecovery();
    setStatus({});
    refresh();
}

bool Editor::saveProject(const QUrl &url)
{
    const auto path = localDestination(url, QStringLiteral(".cutkind"));
    QString error;
    if (path.isEmpty() || !project_.save(path, error)) {
        setStatus(QStringLiteral("Save failed. %1").arg(error));
        return false;
    }
    path_ = path;
    dirty_ = false;
    rememberProject(path_);
    discardRecovery();
    setStatus(QStringLiteral("Saved %1").arg(QFileInfo(path).fileName()));
    emit changed();
    return true;
}

bool Editor::openProject(const QUrl &url)
{
    Project loaded;
    QString error;
    if (!Project::load(url.toLocalFile(), loaded, error)) {
        setStatus(error);
        return false;
    }
    newProject();
    path_ = url.toLocalFile();
    project_ = std::move(loaded);
    for (const auto &asset : project_.assets)
        makeThumbnail(asset);
    rememberProject(path_);
    refresh();
    return true;
}

void Editor::relink(int index, const QUrl &url)
{
    if (index < 0 || index >= project_.assets.size())
        return;
    QString error;
    const auto asset = inspectMedia(url.toLocalFile(), error);
    if (!asset || asset->kind != project_.assets.at(index).kind) {
        setStatus(asset ? QStringLiteral("Select media of the same type.") : error);
        return;
    }
    auto next = project_;
    next.assets[index] = *asset;
    for (const auto &clip : next.clips) {
        if (clip.asset == index && next.sourceLimit(clip) < clip.in + clip.frames) {
            setStatus(QStringLiteral("This media is too short for the existing trim."));
            return;
        }
    }
    makeThumbnail(*asset);
    commit(std::move(next));
}

void Editor::autosave()
{
    QString error;
    if (!project_.save(recoveryPath_, error, path_))
        setStatus(QStringLiteral("Autosave failed. %1").arg(error));
}

void Editor::recover()
{
    Project recovered;
    QString error;
    QString original;
    if (!Project::load(recoveryPath_, recovered, error, &original)) {
        discardRecovery();
        setStatus(QStringLiteral("Recovery could not be loaded. %1").arg(error));
        return;
    }
    project_ = std::move(recovered);
    path_ = QDir::isAbsolutePath(original) ? original : QString{};
    dirty_ = true;
    recoveryAvailable_ = false;
    for (const auto &asset : project_.assets)
        makeThumbnail(asset);
    setStatus(QStringLiteral("Recovered unsaved edits."));
    refresh();
}

void Editor::discardRecovery()
{
    if (QFileInfo::exists(recoveryPath_) && !QFile::remove(recoveryPath_)) {
        setStatus(QStringLiteral("The recovery file could not be cleared."));
        return;
    }
    recoveryAvailable_ = false;
    emit changed();
}

void Editor::togglePlayback()
{
    togglePlayback(playing() ? 0 : 1);
}

void Editor::togglePlayback(int direction)
{
    direction = std::clamp(direction, -1, 1);
    if (direction == playbackDirection_)
        return;
    stopPlayback();
    if (!direction || !preview_ || !duration() || (direction < 0 && position_ == 0))
        return;
    if (direction > 0 && position_ == duration() - 1)
        seek(0);
    player_ = std::make_unique<Mlt::Consumer>(preview_->profile(), "sdl2_audio");
    const auto listener = [](mlt_properties, void *context, mlt_event_data data) {
        auto &editor = *static_cast<Editor *>(context);
        if (editor.framePending_.exchange(true))
            return;
        const auto frame = mlt_event_data_to_frame(data);
        const int pos = mlt_frame_get_position(frame);
        const auto session = editor.playbackSession_;
        QMetaObject::invokeMethod(&editor, [&editor, session, pos, image = Engine::imageFromFrame(frame)] {
            if (session != editor.playbackSession_)
                return;
            editor.framePending_ = false;
            editor.position_ = std::clamp(pos, 0, editor.duration() - 1);
            editor.setImage(image);
            emit editor.positionChanged();
            const int end = editor.playbackDirection_ < 0 ? 0 : editor.duration() - 1;
            if (editor.position_ == end)
                editor.stopPlayback();
        }, Qt::QueuedConnection);
    };
    if (player_->is_valid()) {
        player_->set("real_time", 1);
        player_->set("volume", 1.0);
        player_->set("rescale", "bilinear");
        playbackEvent_.reset(player_->listen("consumer-frame-show", this, listener));
        auto &tractor = preview_->tractor();
        tractor.seek(position_);
        tractor.set_speed(direction);
        if (player_->connect(tractor) == 0 && player_->start() == 0) {
            playbackDirection_ = direction;
            emit playingChanged();
            return;
        }
    }
    stopPlayback();
    setStatus(QStringLiteral("Audio playback could not start."));
}

void Editor::stopPlayback()
{
    if (player_)
        player_->stop();
    playbackEvent_.reset();
    player_.reset();
    ++playbackSession_;
    framePending_ = false;
    if (playing()) {
        playbackDirection_ = 0;
        emit playingChanged();
    }
}

void Editor::exportVideo(const QUrl &url)
{
    if (exporting_ || captionBusy_ || !duration())
        return;
    const auto file = localDestination(url, QStringLiteral(".mp4"));
    if (file.isEmpty())
        return;
    const auto existing = QFileInfo(file).canonicalFilePath();
    for (const auto &asset : project_.assets) {
        if (!existing.isEmpty() && QFileInfo(asset.path).canonicalFilePath() == existing) {
            setStatus(QStringLiteral("Choose a destination outside your source media."));
            return;
        }
    }

    cancel_ = false;
    exporting_ = true;
    progress_ = 0;
    emit exportChanged();
    setStatus(QStringLiteral("Exporting %1…").arg(QFileInfo(file).fileName()));
    worker_ = std::jthread([this, snapshot = project_, file] {
        QString error;
        QTemporaryFile temporary(QFileInfo(file).absoluteDir().filePath(".cutkind-XXXXXX.mp4"));
        if (!temporary.open()) {
            error = temporary.errorString();
        } else {
            const auto staging = temporary.fileName();
            temporary.close();
            Engine renderer(snapshot, false);
            const auto progress = [this](int percent) {
                QMetaObject::invokeMethod(this, [this, percent] {
                    progress_ = percent;
                    emit exportChanged();
                }, Qt::QueuedConnection);
            };
            const bool completed = renderer.exportMp4(staging, cancel_, progress, error);
            if (completed && cancel_)
                error = QStringLiteral("Export canceled.");
            else if (completed && std::rename(QFile::encodeName(staging).constData(),
                                               QFile::encodeName(file).constData()) != 0)
                error = QStringLiteral("Could not write to the selected destination.");
        }
        QMetaObject::invokeMethod(this, [this, error, file] {
            exporting_ = false;
            setStatus(error.isEmpty() ? QStringLiteral("Exported %1").arg(QFileInfo(file).fileName()) : error);
            emit exportChanged();
        }, Qt::QueuedConnection);
    });
}

void Editor::cancelExport()
{
    if (exporting_)
        cancel_ = true;
}

}
