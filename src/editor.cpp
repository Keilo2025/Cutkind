// SPDX-License-Identifier: GPL-3.0-or-later
#include "editor.h"
#include <Mlt.h>
#include <QClipboard>
#include <QCryptographicHash>
#include <QDateTime>
#include <QDir>
#include <QFileInfo>
#include <QGuiApplication>
#include <QLocale>
#include <QMimeData>
#include <QProcess>
#include <QSettings>
#include <QSet>
#include <QTemporaryFile>
#include <algorithm>
#include <cmath>
#include <cstdio>
#include <numeric>
#include <utility>
#ifdef Q_OS_MACOS
#include <sys/stat.h>
#include <sys/xattr.h>
#endif

namespace cutkind {
namespace {

constexpr int recentProjectLimit = 10;
const auto clipboardFormat = QStringLiteral("application/x-cutkind-item");

// The playhead can be inside a clip, even at the last frame of the project.
// Look for a gap without moving existing edits or changing their order.
template<typename Item>
int firstGap(QVector<Item> items, int start, int frames)
{
    std::ranges::sort(items, {}, &Item::start);
    for (const auto &item : items) {
        if (item.start >= start + frames)
            break;
        start = std::max(start, item.end());
    }
    return start;
}

QString mediaLabel(Kind kind)
{
    switch (kind) {
    case Kind::Audio: return QStringLiteral("Audio");
    case Kind::Image: return QStringLiteral("Image");
    case Kind::Title: return QStringLiteral("Title");
    default: return QStringLiteral("Video");
    }
}

QVariantMap describeEffect(const EffectSpec &spec)
{
    const QString id = spec.id;
    const auto unit = id == "hue" || id == "rotate" ? "°"
        : id == "bass" || id == "treble" || id == "gate" || id == "presence" ? " dB"
        : id == "highpass" || id == "lowpass" || id == "frequencyShift" ? " Hz"
        : id == "compress" ? ":1" : id == "crusher" ? " bit" : "%";
    return {{"id", id}, {"name", spec.name}, {"group", spec.group}, {"unit", unit},
            {"minimum", spec.minimum}, {"maximum", spec.maximum},
            {"initial", spec.initial}, {"audio", spec.audioService != nullptr}};
}

QString thumbnailKey(const QString &path)
{
    return QString::fromLatin1(QCryptographicHash::hash(path.toUtf8(), QCryptographicHash::Sha256).toHex());
}

// A file drop can reuse a source already in Media. Stage it without touching the
// live project so a cancelled drag or rejected placement leaves no import behind.
std::pair<int, bool> stageAsset(Project &project, const Asset &asset)
{
    const auto &assets = std::as_const(project.assets);
    const auto existing = std::ranges::find(assets, asset.path, &Asset::path);
    const int index = int(existing - assets.begin());
    if (existing == assets.end()) {
        project.assets.append(asset);
        return {index, true};
    }
    if (asset.hasEmbeddedAudio && existing->kind == Kind::Video && !existing->hasEmbeddedAudio) {
        project.assets[index].hasEmbeddedAudio = true;
        return {index, true};
    }
    return {index, false};
}

std::optional<Clip> assetClip(const Project &project, int index, int frame, int track)
{
    if (index < 0 || index >= project.assets.size() || !project.hasTrack(track))
        return std::nullopt;
    const auto &asset = project.assets.at(index);
    Clip clip{{}, index, track, std::clamp(frame, 0, maxFrames), 0,
              asset.kind == Kind::Image ? fps * 3 : asset.frames};
    if (asset.hasEmbeddedAudio)
        clip.stream = project.trackKind(track) == Kind::Audio ? ClipStream::AudioOnly : ClipStream::VideoOnly;
    return clip;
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
    connect(QGuiApplication::clipboard(), &QClipboard::dataChanged, this, &Editor::clipboardChanged);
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
    QSet<int> used;
    for (const auto &clip : project_.clips)
        used.insert(clip.asset);
    for (const auto &asset : project_.assets) {
        const auto label = mediaLabel(asset.kind);
        const bool missing = !QFileInfo(asset.path).isReadable();
        const auto key = thumbnailKey(asset.path);
        const QMutexLocker lock(&images_->mutex);
        result.append(QVariantMap{{"name", QFileInfo(asset.path).fileName()}, {"kind", label},
                                  {"inUse", used.contains(result.size())},
                                  {"hasEmbeddedAudio", asset.hasEmbeddedAudio},
                                  {"frames", asset.frames}, {"missing", missing},
                                  {"thumbnail", !missing && images_->thumbnails.contains(key)
                                   ? QStringLiteral("image://cutkind/") + key : QString{}}});
    }
    return result;
}

QVariantList Editor::tracks() const
{
    QVariantList result;
    for (const auto &track : project_.tracks()) {
        result.append(QVariantMap{{"id", track.id}, {"kind", mediaLabel(track.kind)},
                                  {"number", track.number}, {"visible", project_.trackVisible(track.id)}});
    }
    return result;
}

QVariantMap Editor::describe(const Clip &clip) const
{
    const Asset *asset = clip.asset >= 0 ? &project_.assets.at(clip.asset) : nullptr;
    const auto kind = project_.clipKind(clip);
    const auto key = asset && kind != Kind::Audio ? thumbnailKey(asset->path) : QString{};
    const QMutexLocker lock(&images_->mutex);
    const bool missing = asset && !QFileInfo(asset->path).isReadable();
    const auto &adjustments = clip.effects.imageAdjustments;
    return {{"id", clip.id}, {"name", asset ? QFileInfo(asset->path).fileName() : clip.text},
            {"kind", mediaLabel(kind)}, {"supportsAudio", clip.supportsAudio(kind)}, {"track", clip.track},
            {"start", clip.start}, {"in", clip.in}, {"frames", clip.frames},
            {"crossfade", clip.crossfade},
            {"mixStyle", clip.mixStyle}, {"easing", int(clip.easing)},
            {"mixName", clip.crossfade ? tr(transitionSpec(clip.mixStyle, kind == Kind::Audio)->name) : QString{}},
            {"effectCount", clip.effects.stack.size()},
            {"blend", clip.effects.blend},
            {"text", clip.text}, {"volume", clip.volume}, {"limit", project_.sourceLimit(clip)},
            {"speed", clip.effects.speed}, {"fadeIn", clip.effects.fadeIn},
            {"audioIn", std::min(clip.frames, clip.effects.audioIn(kind == Kind::Audio))},
            {"audioOut", std::min(clip.frames, clip.effects.audioOut(kind == Kind::Audio))},
            {"fadeOut", clip.effects.fadeOut}, {"fadeAudio", clip.effects.fadeAudio},
            {"transition", int(clip.effects.transition)}, {"fill", clip.effects.fill},
            {"brightness", adjustments.brightness}, {"contrast", adjustments.contrast},
            {"saturation", adjustments.saturation}, {"graded", clip.effects.grade != Grade{}},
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
    if (!clip)
        return {};
    auto result = describe(*clip);
    result.insert("titleStyle", clip->titleStyle);
    result.insert("hasTiming", clip->timing.active());
    if (project_.clipKind(*clip) == Kind::Video) {
        const auto timing = timingFor(*clip);
        result.insert("speedKeys", timing.json()["keys"].toVariant());
        result.insert("sourceLength", timing.length);
        result.insert("freezeAt", timing.freezeAt);
        result.insert("freezeFrames", timing.freezeFrames);
    }
    result.insert("trackVisible", project_.trackVisible(clip->track));
    if (project_.clipKind(*clip) == Kind::Video && project_.assets.at(clip->asset).hasEmbeddedAudio) {
        result.insert("hasEmbeddedAudio", true);
        if (const auto sound = matchingAudio(*clip))
            result.insert("matchingAudio", sound->id);
    }
    if (clip->asset >= 0 && !project_.crossfadeLimit(*clip)) {
        for (const auto &next : project_.clips) {
            if (next.track == clip->track && next.start > clip->start
                && next.start + next.crossfade == clip->end() && project_.crossfadeLimit(next)) {
                result.insert("nextTransition", next.id);
                break;
            }
        }
    }
    QVariantList stack;
    for (const auto &effect : clip->effects.stack) {
        auto entry = describeEffect(*effectSpec(effect.id));
        entry.insert("amount", effect.amount);
        entry.insert("enabled", effect.enabled);
        entry.insert("keyCount", effect.keys.size());
        stack.append(entry);
    }
    result.insert("stack", stack);
    result.insert("outgoingCrossfade", project_.outgoingCrossfade(*clip));
    result.insert("canAddEffect", stack.size() < maxEffects);
    if (project_.trackKind(clip->track) == Kind::Video) {
        for (const auto &previous : project_.clips) {
            if (previous.track == clip->track && previous.end() == clip->start + clip->crossfade) {
                result.insert("previousThumbnail", describe(previous).value("thumbnail"));
                break;
            }
        }
    }
    return result;
}

QVariantList Editor::effectLibrary() const
{
    QVariantList library;
    for (const auto &spec : effectCatalog())
        library.append(describeEffect(spec));
    return library;
}

QVariantList Editor::transitionLibrary() const
{
    QVariantList library;
    for (const auto &spec : transitionCatalog())
        library.append(QVariantMap{{"id", spec.id}, {"name", tr(spec.name)}, {"group", spec.group}});
    return library;
}

QVariantList Editor::audioTransitions() const
{
    QVariantList library;
    for (const auto &spec : audioTransitionCatalog())
        library.append(QVariantMap{{"id", spec.id}, {"name", tr(spec.name)}});
    return library;
}

QVariantList Editor::blendModes() const
{
    QVariantList modes;
    for (const auto &spec : blendCatalog())
        modes.append(QVariantMap{{"id", spec.id}, {"name", tr(spec.name)}});
    return modes;
}

QStringList Editor::fadeNames() const
{
    QStringList names{tr("Dissolve"), tr("Fade through black"), tr("Fade through white")};
    for (int i = names.size(); i < int(Transition::Count); ++i)
        names.append(tr(transitionSpec(fadeStyle(Transition(i)))->name));
    return names;
}

int Editor::crossfadeLimit() const
{
    const auto clip = findClip(selectionId_);
    return clip ? project_.crossfadeLimit(*clip) : 0;
}

void Editor::select(const QString &id)
{
    finishClipGesture(false);
    selectionId_ = id;
    emit selectionChanged();
}

void Editor::setStatus(const QString &status, const QString &file)
{
    status_ = status;
    statusFile_ = file;
    emit statusChanged();
}

void Editor::reportSavedFile(const QString &path, bool exported)
{
    const QFileInfo info(path);
#ifdef Q_OS_MACOS
    // Finder Recents uses the last-used date. Atomic replacement creates a new
    // inode, so record it on the finished file only, never on recovery saves.
    if (QGuiApplication::platformName() == "cocoa") {
        const auto name = QFile::encodeName(path);
        struct stat attributes{};
        if (::lstat(name.constData(), &attributes) == 0 && S_ISREG(attributes.st_mode)) {
            // Optional metadata. A volume without extended attributes still saved the file.
            ::setxattr(name.constData(), "com.apple.lastuseddate#PS", &attributes.st_mtimespec,
                       sizeof(attributes.st_mtimespec), 0, XATTR_NOFOLLOW);
        }
    }
#endif
    auto message = (exported ? tr("Exported %1") : tr("Saved %1")).arg(info.fileName());
    const auto modified = info.lastModified();
    if (modified.isValid())
        message += QStringLiteral("  ·  ") + QLocale().toString(modified, "d MMM yyyy, HH:mm:ss");
    setStatus(message, info.absoluteFilePath());
}

void Editor::showInFinder()
{
#ifdef Q_OS_MACOS
    if (!statusFile_.isEmpty() && (!QFileInfo(statusFile_).isFile()
        || !QProcess::startDetached(QStringLiteral("/usr/bin/open"), {"-R", statusFile_})))
        setStatus(tr("Could not reveal %1 in Finder.").arg(statusFile_));
#endif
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
    gesture_.reset();
    stopPlayback();
    position_ = std::clamp(frame, 0, std::max(0, duration() - 1));
    if (preview_)
        setImage(preview_->seek(position_));
    emit positionChanged();
}

void Editor::refresh()
{
    clearVideoDrop();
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

void Editor::prepareLoadedMedia()
{
    for (auto &asset : project_.assets) {
        // Older projects lack stream metadata. Only future placements use the
        // detected audio. Existing clips retain their original stream setting.
        if (asset.kind == Kind::Video && !asset.hasEmbeddedAudio) {
            QString error;
            if (const auto media = inspectMedia(asset.path, error))
                asset.hasEmbeddedAudio = media->hasEmbeddedAudio;
        }
        makeThumbnail(asset);
    }
}

void Editor::importMedia(const QList<QUrl> &urls)
{
    Project next = project_;
    QStringList errors;
    bool mediaChanged = false;
    for (const auto &url : urls) {
        QString error;
        const auto asset = inspectMedia(url.toLocalFile(), error);
        if (!asset) {
            errors.append(error);
            continue;
        }
        const auto [index, changed] = stageAsset(next, *asset);
        if (changed) {
            makeThumbnail(next.assets.at(index));
            mediaChanged = true;
        }
    }
    if (mediaChanged)
        commit(std::move(next));
    if (!errors.isEmpty())
        setStatus(errors.join(QStringLiteral(" · ")));
}

void Editor::removeAsset(int index)
{
    if (index < 0 || index >= project_.assets.size())
        return;
    if (std::ranges::find(project_.clips, index, &Clip::asset) != project_.clips.end()) {
        setStatus(QStringLiteral("Remove the clips that use this media from the timeline first."));
        return;
    }
    auto next = project_;
    next.assets.removeAt(index);
    for (auto &clip : next.clips) {
        if (clip.asset > index)
            --clip.asset;
    }
    commit(std::move(next));
}

bool Editor::copySelection(int assetIndex, const QString &captionId)
{
    auto data = std::make_unique<QMimeData>();
    if (assetIndex >= 0) {
        if (assetIndex >= project_.assets.size())
            return false;
        const auto &asset = project_.assets.at(assetIndex);
        const auto track = asset.kind == Kind::Audio ? Track::Audio : Track::Video;
        copied_ = CopiedClip{*assetClip(project_, assetIndex, 0, track), asset.path, true};
        data->setUrls({QUrl::fromLocalFile(asset.path)});
    } else if (!captionId.isEmpty()) {
        const auto &cues = project_.captions;
        const auto cue = std::ranges::find(cues, captionId, &Caption::id);
        if (cue == cues.end())
            return false;
        copied_ = *cue;
        data->setText(cue->text);
    } else if (const auto clip = findClip(selectionId_)) {
        copied_ = CopiedClip{*clip, clip->asset < 0 ? QString{} : project_.assets.at(clip->asset).path};
        if (clip->asset < 0)
            data->setText(clip->text);
    } else {
        return false;
    }
    // Keep the snapshot local. A subsequent copy in any app supersedes it.
    clipboardId_ = newId().toUtf8();
    data->setData(clipboardFormat, clipboardId_);
    QGuiApplication::clipboard()->setMimeData(data.release());
    // Only allow Cut to remove the original after the clipboard accepted the snapshot.
    const auto saved = QGuiApplication::clipboard()->mimeData();
    return saved && saved->data(clipboardFormat) == clipboardId_;
}

bool Editor::canPaste() const
{
    const auto data = QGuiApplication::clipboard()->mimeData();
    if (!data)
        return false;
    if (!clipboardId_.isEmpty() && data->data(clipboardFormat) == clipboardId_)
        return true;
    return data->hasUrls() && std::ranges::any_of(data->urls(), &QUrl::isLocalFile);
}

void Editor::paste()
{
    const auto data = QGuiApplication::clipboard()->mimeData();
    if (!data)
        return;
    if (clipboardId_.isEmpty() || data->data(clipboardFormat) != clipboardId_) {
        auto urls = data->urls();
        urls.removeIf([](const QUrl &url) { return !url.isLocalFile(); });
        if (!urls.isEmpty())
            importMedia(urls);
        return;
    }

    if (const auto cue = std::get_if<Caption>(&copied_)) {
        auto copy = *cue;
        copy.id = newId();
        copy.start = firstGap(project_.captions, position_, copy.frames);
        if (copy.end() > duration()) {
            setStatus(QStringLiteral("There is no room for this caption before the timeline ends."));
            return;
        }
        auto cues = project_.captions;
        cues.append(copy);
        if (replaceCaptions(std::move(cues), project_.showCaptions))
            emit timelineItemPasted(copy.id);
        return;
    }

    const auto &snapshot = std::get<CopiedClip>(copied_);
    auto clip = snapshot.clip;
    auto next = project_;
    // Media indices change on removal, undo, and project switches.
    if (clip.asset >= 0) {
        const auto &path = snapshot.sourcePath;
        const auto asset = std::ranges::find(next.assets, path, &Asset::path);
        clip.asset = int(asset - next.assets.begin());
        const bool needsAudio = clip.stream == ClipStream::AudioOnly
            || (snapshot.fromMedia && clip.stream == ClipStream::VideoOnly);
        if (asset == next.assets.end() || (needsAudio && !asset->hasEmbeddedAudio)) {
            QString error;
            const auto imported = inspectMedia(path, error);
            if (!imported) {
                setStatus(error);
                return;
            }
            if (needsAudio && (!imported->hasEmbeddedAudio
                               || (asset != next.assets.end() && asset->kind != Kind::Video))) {
                setStatus(tr("This video no longer has an audio track."));
                return;
            }
            if (asset == next.assets.end()) {
                next.assets.append(*imported);
                makeThumbnail(*imported);
            } else {
                asset->hasEmbeddedAudio = true;
            }
        }
        if (snapshot.fromMedia && next.assets.at(clip.asset).hasEmbeddedAudio)
            clip.stream = ClipStream::VideoOnly;
        const bool audio = next.clipKind(clip) == Kind::Audio;
        if (!next.hasTrack(clip.track) || next.trackKind(clip.track) != (audio ? Kind::Audio : Kind::Video))
            clip.track = audio ? Track::Audio : Track::Video;
    }
    auto track = project_.clips;
    track.removeIf([&](const Clip &item) { return item.track != clip.track; });
    clip.clearTransition();
    clip.start = firstGap(std::move(track), position_, clip.frames);
    if (insertClip(std::move(next), clip, snapshot.fromMedia, QStringLiteral(
            "This clip cannot fit on the timeline or exceeds its source media.")))
        emit timelineItemPasted({});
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
    insertClip(project_, *assetClip(project_, index, start, track), true,
               QStringLiteral("This clip would exceed the timeline limit."));
}

QVariantMap Editor::previewVideoDrop(const QUrl &url, int frame, int track, int snapFrames)
{
    if (!url.isLocalFile() || !project_.hasTrack(track) || project_.trackKind(track) == Kind::Title)
        return {};
    // Probe once per drag, including files that should stay bin-only.
    if (!videoDrop_ || videoDrop_->url != url) {
        videoDrop_ = VideoDrop{url, project_};
        QString error;
        const auto asset = inspectMedia(url.toLocalFile(), error);
        if (asset && asset->kind == Kind::Video)
            videoDrop_->index = stageAsset(videoDrop_->project, *asset).first;
    }
    const auto &drop = *videoDrop_;
    auto placement = placementFor(drop.project, drop.index, frame, track, snapFrames);
    if (!placement.isEmpty())
        placement.insert("name", url.fileName());
    return placement;
}

bool Editor::placeVideoDrop(int frame, int track)
{
    if (!videoDrop_ || videoDrop_->index < 0)
        return false;
    auto drop = std::move(*videoDrop_);
    clearVideoDrop();
    makeThumbnail(drop.project.assets.at(drop.index));
    return placeMedia(std::move(drop.project), drop.index, frame, track);
}

QVariantMap Editor::assetPlacement(int index, int frame, int track, int snapFrames) const
{
    return placementFor(project_, index, frame, track, snapFrames);
}

QVariantMap Editor::placementFor(const Project &project, int index, int frame, int track, int snapFrames) const
{
    if (auto clip = assetClip(project, index, frame, track)) {
        clip->start = snap(clip->start, *clip, std::clamp(snapFrames, 0, fps), true);
        const bool pair = clip->stream == ClipStream::VideoOnly;
        const int audioTrack = pair ? project.availableAudioTrack(clip->start, clip->frames) : -1;
        return {{"start", clip->start}, {"frames", clip->frames}, {"track", track},
                {"audioTrack", audioTrack}, {"valid", project.canPlace(*clip) && (!pair || audioTrack >= 0)}};
    }
    return {};
}

bool Editor::placeAsset(int index, int frame, int track)
{
    return placeMedia(project_, index, frame, track);
}

bool Editor::placeMedia(Project next, int index, int frame, int track)
{
    const auto clip = assetClip(next, index, frame, track);
    return clip && insertClip(std::move(next), *clip, true, QStringLiteral(
        "This clip overlaps another clip, exceeds its media, or cannot use that track."));
}

bool Editor::insertClip(Project next, Clip clip, bool fromMedia, const QString &placementError)
{
    if (clip.asset >= 0 && !QFileInfo(next.assets.at(clip.asset).path).isReadable()) {
        setStatus(QStringLiteral("Relink this media before adding it."));
        return false;
    }
    clip.id = newId();
    if (!next.canPlace(clip)) {
        setStatus(placementError);
        return false;
    }
    next.clips.append(clip);
    // Pasting a timeline selection should only reproduce the selected stream.
    if (fromMedia && clip.stream == ClipStream::VideoOnly && !appendAudio(next, clip))
        return false;
    selectionId_ = clip.id;
    position_ = clip.start;
    commit(std::move(next));
    return true;
}

// A video split or trim can leave one longer sound clip (or several shorter
// ones). Match overlapping source time, not just the filename or clip length.
const Clip *Editor::matchingAudio(const Clip &video) const
{
    if (video.stream == ClipStream::VideoOnly) {
        for (const auto &sound : project_.clips) {
            if (sound.stream == ClipStream::AudioOnly && sound.asset == video.asset
                && sound.timing == video.timing && sound.effects.speed == video.effects.speed
                && sound.in - sound.start == video.in - video.start
                && sound.start < video.end() && video.start < sound.end())
                return &sound;
        }
    }
    return nullptr;
}

bool Editor::appendAudio(Project &next, const Clip &video)
{
    const int track = next.availableAudioTrack(video.start, video.frames);
    if (track < 0 || (!next.hasTrack(track) && !next.addTrack(Kind::Audio))) {
        setStatus(tr("No audio track is free here and this project has reached the track limit."));
        return false;
    }
    Clip audio{newId(), video.asset, track, video.start, video.in, video.frames, video.volume};
    audio.stream = ClipStream::AudioOnly;
    audio.effects.speed = video.effects.speed;
    audio.timing = video.timing;
    audio.effects.fadeIn = video.effects.audioIn(false);
    audio.effects.fadeOut = video.effects.audioOut(false);
    for (const auto &effect : video.effects.stack) {
        if (effectSpec(effect.id)->audioService)
            audio.effects.stack.append(effect);
    }
    if (!next.canPlace(audio)) {
        setStatus(tr("The sound cannot be placed on this audio track."));
        return false;
    }
    next.clips.append(audio);
    return true;
}

void Editor::extractAudio()
{
    const auto video = findClip(selectionId_);
    if (!video || project_.clipKind(*video) != Kind::Video || !project_.assets.at(video->asset).hasEmbeddedAudio)
        return;
    if (const auto sound = matchingAudio(*video)) {
        select(sound->id);
        return;
    }
    if (!QFileInfo(project_.assets.at(video->asset).path).isReadable()) {
        setStatus(tr("Relink this video before extracting audio."));
        return;
    }
    auto next = project_;
    if (!appendAudio(next, *video))
        return;
    auto picture = std::ranges::find(next.clips, selectionId_, &Clip::id);
    picture->stream = ClipStream::VideoOnly;
    picture->effects.fadeAudio = false;
    picture->effects.soundIn = picture->effects.soundOut = 0;
    picture->effects.stack.removeIf([](const Effect &effect) { return effectSpec(effect.id)->audioService; });
    selectionId_ = next.clips.last().id;
    commit(std::move(next));
}

bool Editor::addTrack(Kind kind)
{
    auto next = project_;
    if (!next.addTrack(kind)) {
        setStatus(QStringLiteral("This project has reached the limit of %1 tracks.").arg(maxTracks));
        return false;
    }
    commit(std::move(next));
    return true;
}

QVariantMap Editor::mixer() const
{
    auto data = project_.mixer.json().toVariantMap();
    auto routes = data.value("tracks").toMap();
    for (const auto &clip : project_.clips) {
        const QString id = QString::number(clip.track);
        if (clip.supportsAudio(project_.clipKind(clip)) && !routes.contains(id))
            routes.insert(id, TrackMix{}.json().toVariantMap());
    }
    data.insert("tracks", routes);
    return data;
}

bool Editor::applyMixer(const QVariantMap &settings)
{
    auto next = project_;
    if (!next.mixer.read(QJsonObject::fromVariantMap(settings), next)) {
        setStatus(tr("Check the mixer values and keyframe positions."));
        return false;
    }
    if (next.mixer != project_.mixer)
        commit(std::move(next));
    return true;
}

void Editor::setTrackVisible(int id, bool visible)
{
    auto next = project_;
    if (next.setTrackVisible(id, visible))
        commit(std::move(next));
}

QVariantMap Editor::graphicAtPlayhead() const
{
    Graphic item;
    item.start = position_;
    int limit = duration();
    for (const auto &graphic : project_.graphics) {
        if (graphic.end() <= position_)
            continue;
        if (graphic.start <= position_)
            return graphic.json().toVariantMap();
        limit = graphic.start;
        break;
    }
    item.frames = std::min(item.frames, limit - position_);
    return item.json().toVariantMap();
}

QVariantMap Editor::graphicPose(const QVariantMap &value, int local) const
{
    Graphic item;
    auto data = QJsonObject::fromVariantMap(value);
    data["text"] = "Preview";
    return item.read(data) ? item.at(local).json().toVariantMap() : QVariantMap{};
}

QString Editor::graphicPreview(const QVariantMap &value, int local) const
{
    auto data = QJsonObject::fromVariantMap(value);
    if (data["text"].toString().trimmed().isEmpty())
        data["text"] = data["style"].toString();
    Graphic item;
    if (!item.read(data))
        return {};
    auto image = item.render(vertical() ? QSize(360, 640) : QSize(640, 360), local);
    const QMutexLocker lock(&images_->mutex);
    images_->graphic = std::move(image);
    return "image://cutkind/graphic/" + newId();
}

bool Editor::editGraphic(int original, const QVariantMap &value, int local)
{
    Project next = project_;
    int limit = duration();
    if (original >= 0) {
        const auto entry = std::ranges::find(next.graphics, original, &Graphic::start);
        if (entry == next.graphics.end())
            return false;
        limit = std::max(limit, entry->end());
        next.graphics.erase(entry);
    }
    if (!value.isEmpty()) {
        Graphic item;
        if (!item.read(QJsonObject::fromVariantMap(value)) || item.end() > limit
            || std::ranges::any_of(next.graphics, [&](const Graphic &other) {
                return other.start < item.end() && item.start < other.end();
            }))
            return false;
        position_ = item.start + std::clamp(local, 0, item.frames - 1);
        next.graphics.insert(std::ranges::lower_bound(next.graphics, item.start, {}, &Graphic::start), item);
    }
    if (next.graphics != project_.graphics)
        commit(std::move(next));
    else
        seek(position_);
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

bool Editor::replaceClip(Clip clip)
{
    const auto original = findClip(clip.id);
    if (!original || *original == clip)
        return false;
    if (clip.track != original->track || clip.start != original->start)
        clip.clearTransition();
    if (!project_.canPlace(clip)) {
        setStatus(QStringLiteral("Clip overlaps another clip, exceeds its media, or cannot use that track."));
        return false;
    }
    auto next = project_;
    for (auto &item : next.clips) {
        if (item.id == clip.id)
            item = clip;
        else if (item.track == original->track && item.crossfade && item.start + item.crossfade == original->end()
                 && (clip.track != original->track || clip.end() != original->end()))
            item.clearTransition();
    }
    selectionId_ = clip.id;
    commit(std::move(next));
    return true;
}

void Editor::editSelection(int start, int in, int frames, int track, int volume, const QString &text,
                           int audioIn, int audioOut)
{
    const auto selected = findClip(selectionId_);
    if (!selected || !project_.hasTrack(track))
        return;
    auto clip = *selected;
    clip.track = track;
    clip.start = start;
    clip.in = in;
    clip.frames = frames;
    clip.volume = volume;
    const auto kind = project_.clipKind(*selected);
    const bool audioOnly = kind == Kind::Audio;
    auto &effects = clip.effects;
    if (clip.supportsAudio(kind) && audioIn >= 0 && audioOut >= 0
        && (audioIn != std::min(selected->frames, effects.audioIn(audioOnly))
            || audioOut != std::min(selected->frames, effects.audioOut(audioOnly)))) {
        if (audioOnly) {
            effects.fadeIn = std::min(audioIn, frames);
            effects.fadeOut = std::min(audioOut, frames);
        } else {
            effects.fadeAudio = false;
            effects.soundIn = std::min(audioIn, frames);
            effects.soundOut = std::min(audioOut, frames);
        }
    }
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
    const int limit = duration();
    for (int marker : project_.rhythm.markers) {
        if (marker >= limit)
            break;
        consider(marker);
    }
    for (const auto &other : project_.clips) {
        if (other.id != clip.id) {
            consider(other.start);
            consider(other.end());
        }
    }
    return result;
}

void Editor::setClipVolume(const QString &id, int volume)
{
    const auto existing = findClip(id);
    if (!existing || !existing->supportsAudio(project_.clipKind(*existing)))
        return;
    auto clip = *existing;
    clip.volume = std::clamp(volume, 0, Clip::maxVolume);
    replaceClip(clip);
}

void Editor::moveClip(const QString &id, int start, int track, int snapFrames)
{
    const auto existing = findClip(id);
    if (!existing || !project_.hasTrack(track))
        return;
    auto clip = *existing;
    clip.track = track;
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
    if (cut <= original->crossfade || cut >= original->frames - project_.outgoingCrossfade(*original)) {
        setStatus(QStringLiteral("Split outside the crossfade or shorten it first."));
        return;
    }
    right.clearTransition();
    right.in += cut;
    right.start += cut;
    right.frames -= cut;
    left->frames = cut;
    left->effects.fadeOut = 0;
    right.effects.fadeIn = 0;
    left->effects.soundOut = 0;
    right.effects.soundIn = 0;
    next.clips.append(right);
    selectionId_ = right.id;
    commit(std::move(next));
}

void Editor::remove()
{
    deleteSelection(false);
}

void Editor::rippleDelete()
{
    deleteSelection(true);
}

void Editor::deleteSelection(bool ripple)
{
    const auto selected = findClip(selectionId_);
    if (!selected)
        return;
    const auto clip = *selected;
    auto next = project_;
    next.clips.removeIf([&](const Clip &item) { return item.id == clip.id; });
    const int removed = clip.frames - clip.crossfade - project_.outgoingCrossfade(clip);
    for (auto &item : next.clips) {
        if (item.track != clip.track || item.start <= clip.start)
            continue;
        if (item.start < clip.end())
            item.clearTransition();
        if (ripple)
            item.start -= removed;
    }
    if (ripple)
        position_ = clip.start + clip.crossfade;
    commit(std::move(next));
}

void Editor::duplicateClip()
{
    const auto selected = findClip(selectionId_);
    if (!selected)
        return;
    auto copy = *selected;
    copy.id = newId();
    copy.clearTransition();
    copy.start = selected->end();
    auto next = project_;
    for (auto &item : next.clips) {
        if (item.track == copy.track && item.start > selected->start) {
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
        || selected->timing.active() || speed < 25 || speed > 400 || speed == selected->effects.speed)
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
    for (auto &effect : clip.effects.stack) {
        QMap<int, int> retimed;
        for (auto it = effect.keys.cbegin(); it != effect.keys.cend(); ++it)
            retimed.insert(std::min(retime(it.key()), maxFrames - 1), it.value());
        effect.keys = std::move(retimed);
    }
    auto next = project_;
    const int shift = clip.frames - selected->frames;
    for (auto &item : next.clips) {
        if (item.id == clip.id) {
            item = clip;
        } else if (item.track == clip.track && item.start > selected->start) {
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

void Editor::setCrossfade(int frames)
{
    const auto selected = findClip(selectionId_);
    if (selected)
        setClipTransition(frames, selected->mixStyle, int(selected->easing));
}

void Editor::setClipTransition(int frames, const QString &style, int easing)
{
    const auto selected = findClip(selectionId_);
    const bool audio = selected && project_.trackKind(selected->track) == Kind::Audio;
    if (!selected || !transitionSpec(style, audio) || easing < 0 || easing > int(Easing::EaseOut)
        || (audio && easing != 0)
        || (frames == selected->crossfade && (!frames || (selected->mixStyle == style
                                                          && int(selected->easing) == easing))))
        return;
    if (frames != 0 && (frames < 2 || frames > project_.crossfadeLimit(*selected))) {
        setStatus(QStringLiteral("The crossfade needs two adjacent clips with enough free frames."));
        return;
    }

    // Move the incoming clip and the rest of its track together. Preserve all source trims.
    const int shift = selected->crossfade - frames;
    auto next = project_;
    for (auto &clip : next.clips) {
        if (clip.track != selected->track || clip.start < selected->start)
            continue;
        if (clip.end() + shift > maxFrames) {
            setStatus(QStringLiteral("Changing this crossfade would exceed the timeline limit."));
            return;
        }
        clip.start += shift;
        if (clip.id == selectionId_) {
            if (frames) {
                clip.crossfade = frames;
                clip.mixStyle = style;
                clip.easing = Easing(easing);
            } else {
                clip.clearTransition();
            }
        }
    }
    position_ = selected->start + shift + frames / 2;
    commit(std::move(next));
}

void Editor::setBlendMode(const QString &id)
{
    const auto selected = findClip(selectionId_);
    if (!selected || !blendSpec(id) || project_.trackKind(selected->track) == Kind::Audio)
        return;
    auto clip = *selected;
    clip.effects.blend = id;
    replaceClip(clip);
}

void Editor::addEffect(const QString &id)
{
    const auto selected = findClip(selectionId_);
    const auto *spec = effectSpec(id);
    if (!selected || !spec)
        return;
    auto clip = *selected;
    clip.effects.stack.append({id, spec->initial});
    if (!project_.canPlace(clip)) {
        setStatus(tr("Choose an effect supported by this clip. Each clip can have up to %1 effects.").arg(maxEffects));
        return;
    }
    if (position_ < clip.start || position_ >= clip.end())
        position_ = clip.start + clip.frames / 2;
    replaceClip(clip);
}

void Editor::updateEffect(int index, int amount, bool enabled)
{
    const auto selected = findClip(selectionId_);
    if (!selected || index < 0 || index >= selected->effects.stack.size())
        return;
    auto clip = *selected;
    auto &effect = clip.effects.stack[index];
    const auto *spec = effectSpec(effect.id);
    if (amount < spec->minimum || amount > spec->maximum)
        return;
    if (effect.keys.isEmpty()) {
        effect.amount = amount;
    } else if (enabled == effect.enabled) {
        if (position_ < clip.start || position_ >= clip.end())
            return;
        effect.keys.insert(clip.in + position_ - clip.start, amount);
    }
    effect.enabled = enabled;
    replaceClip(clip);
}

void Editor::toggleEffectKey(int index)
{
    const auto selected = findClip(selectionId_);
    if (!selected || index < 0 || index >= selected->effects.stack.size()
        || position_ < selected->start || position_ >= selected->end())
        return;
    auto clip = *selected;
    auto &effect = clip.effects.stack[index];
    const auto *spec = effectSpec(effect.id);
    if (spec->audioService || spec->minimum == spec->maximum)
        return;
    const int frame = clip.in + position_ - clip.start;
    const int value = effect.amountAt(frame);
    if (!effect.keys.remove(frame))
        effect.keys.insert(frame, value);
    if (effect.keys.isEmpty())
        effect.amount = value;
    replaceClip(clip);
}

QVariantMap Editor::effectAtFrame(int index, int position) const
{
    const auto clip = findClip(selectionId_);
    if (!clip || index < 0 || index >= clip->effects.stack.size())
        return {};
    const auto &effect = clip->effects.stack.at(index);
    const int frame = clip->in + std::clamp(position, 0, maxFrames) - clip->start;
    const int end = clip->in + clip->frames;
    auto left = effect.keys.lowerBound(std::min(frame, end));
    const auto right = effect.keys.upperBound(std::max(frame, clip->in - 1));
    const auto timeline = [&](int key) { return key >= clip->in && key < end ? clip->start + key - clip->in : -1; };
    return {{"amount", effect.amountAt(std::clamp(frame, clip->in, end - 1))},
            {"keyed", effect.keys.contains(frame)},
            {"previous", left != effect.keys.cbegin() ? timeline(std::prev(left).key()) : -1},
            {"next", right != effect.keys.cend() ? timeline(right.key()) : -1}};
}

void Editor::moveEffect(int index, int destination)
{
    const auto selected = findClip(selectionId_);
    if (!selected || index < 0 || index >= selected->effects.stack.size()
        || destination < 0 || destination >= selected->effects.stack.size())
        return;
    auto clip = *selected;
    clip.effects.stack.move(index, destination);
    replaceClip(clip);
}

void Editor::removeEffect(int index)
{
    const auto selected = findClip(selectionId_);
    if (!selected || index < 0 || index >= selected->effects.stack.size())
        return;
    auto clip = *selected;
    clip.effects.stack.removeAt(index);
    replaceClip(clip);
}

void Editor::setClipFades(int fadeIn, int fadeOut, int transition, bool fadeAudio)
{
    const auto selected = findClip(selectionId_);
    if (!selected || transition < 0 || transition >= int(Transition::Count))
        return;
    auto clip = *selected;
    const int limit = project_.clipKind(clip) == Kind::Audio ? clip.frames : clip.frames - 1;
    clip.effects.fadeIn = std::clamp(fadeIn, 0, limit);
    clip.effects.fadeOut = std::clamp(fadeOut, 0, limit);
    clip.effects.transition = Transition(transition);
    clip.effects.fadeAudio = fadeAudio;
    if (fadeAudio)
        clip.effects.soundIn = clip.effects.soundOut = 0;
    replaceClip(clip);
}

QVariantMap Editor::beginGrade()
{
    const auto selected = findClip(selectionId_);
    if (!selected || selected->asset < 0 || project_.trackKind(selected->track) != Kind::Video)
        return {};
    stopPlayback();
    gradingId_ = selectionId_;
    const auto &grade = selected->effects.grade;
    gradingLut_ = grade.lut;
    // Sample this picture alone, before the grade, captions and transitions.
    Project sample;
    sample.vertical = project_.vertical;
    sample.assets = project_.assets;
    auto clip = *selected;
    clip.start = 0;
    clip.track = Track::Video;
    clip.clearTransition();
    clip.effects.fadeIn = clip.effects.fadeOut = 0;
    clip.effects.grade = {};
    sample.clips = {clip};
    Engine preview(sample, true);
    gradeSource_ = preview.error().isEmpty()
        ? preview.seek(std::clamp(position_ - selected->start, 0, clip.frames - 1)) : QImage{};
    auto values = grade.settings().toVariantMap();
    values.insert("name", gradingLut_.name);
    return values;
}

QString Editor::loadCube(const QUrl &url)
{
    if (url.isEmpty()) {
        gradingLut_ = {};
        return {};
    }
    QFile file(url.toLocalFile());
    constexpr int limit = 16 * 1024 * 1024;
    if (!file.open(QIODevice::ReadOnly) || file.size() > limit) return {};
    const auto cube = ColorCube::parse(file.read(limit + 1), QFileInfo(file).fileName());
    if (!cube) return {};
    gradingLut_ = *cube;
    return cube->name;
}

bool Editor::updateGrade(const QVariantMap &values, bool waveform, bool save)
{
    const auto selected = findClip(gradingId_);
    Grade grade;
    grade.lut = gradingLut_;
    if (!selected || gradingId_ != selectionId_ || !grade.setSettings(QJsonObject::fromVariantMap(values)))
        return false;
    if (save) {
        auto clip = *selected;
        clip.effects.grade = grade;
        return clip == *selected || replaceClip(clip);
    }
    if (gradeSource_.isNull()) return false;
    auto image = gradeSource_;
    grade.apply(image);
    auto scope = gradeScope(image, waveform);
    QMutexLocker lock(&images_->mutex);
    images_->graded = image;
    images_->scope = scope;
    return true;
}

void Editor::setClipImageAdjustments(int brightness, int contrast, int saturation)
{
    const auto selected = findClip(selectionId_);
    const ImageAdjustments adjustments{brightness, contrast, saturation};
    if (!selected || selected->asset < 0 || project_.trackKind(selected->track) != Kind::Video
        || !adjustments.isValid())
        return;

    auto clip = *selected;
    clip.effects.imageAdjustments = adjustments;
    replaceClip(clip);
}

QVariantMap Editor::framingAtPlayhead() const
{
    const auto clip = findClip(selectionId_);
    if (!clip || project_.trackKind(clip->track) == Kind::Audio)
        return {};
    const int frame = clip->in + position_ - clip->start;
    const auto &keys = clip->effects.framing;
    const int end = clip->in + clip->frames;
    const bool inside = frame >= clip->in && frame < end;
    const bool keyed = inside && std::ranges::binary_search(keys, frame, {}, &FramingKey::frame);
    const auto key = clip->effects.framingAt(std::clamp(frame, clip->in, end - 1));
    return {{"x", key.x}, {"y", key.y}, {"zoom", key.zoom}, {"inside", inside}, {"keyed", keyed},
            {"animated", keys.size() > 1},
            {"previous", std::ranges::any_of(keys, [&](const auto &item) {
                return item.frame >= clip->in && item.frame < frame && item.frame < end;
            })}, {"next", std::ranges::any_of(keys, [&](const auto &item) {
                return item.frame >= clip->in && item.frame > frame && item.frame < end;
            })}};
}

void Editor::setClipFill(bool fill)
{
    const auto selected = findClip(selectionId_);
    if (!selected || project_.trackKind(selected->track) != Kind::Video)
        return;
    auto clip = *selected;
    clip.effects.fill = fill;
    replaceClip(clip);
}

void Editor::setClipZoom(int zoom)
{
    const auto selected = findClip(selectionId_);
    if (!selected || project_.trackKind(selected->track) != Kind::Video || zoom < 25 || zoom > 400)
        return;

    auto key = selected->effects.framingAt(selected->in + position_ - selected->start);
    if (key.zoom != zoom) {
        // Keep a crop inside the picture when zooming back out. Leave deliberately
        // off-canvas inspector positions alone.
        if (preview_ && zoom < key.zoom) {
            const auto before = clipPanLimits(key.zoom);
            const auto after = clipPanLimits(zoom);
            if (std::abs(key.x) <= before.x())
                key.x = std::clamp(key.x, -after.x(), after.x());
            if (std::abs(key.y) <= before.y())
                key.y = std::clamp(key.y, -after.y(), after.y());
        }
        key.zoom = zoom;
        adjustFraming(*selected, key);
    }
}

void Editor::adjustFraming(const Clip &selected, FramingKey key)
{
    if (selected.effects.framing.size() > 1) {
        setClipFraming(selected.effects.fill, key.x, key.y, key.zoom, true);
        return;
    }
    // A single framing key holds for the entire clip. Keep its original time.
    auto clip = selected;
    auto &keys = clip.effects.framing;
    key.frame = keys.isEmpty() ? 0 : keys.first().frame;
    if (key == FramingKey{})
        keys.clear();
    else
        keys = {key};
    replaceClip(clip);
}

QPoint Editor::clipPanLimits(int zoom) const
{
    return preview_ ? preview_->panLimits(selectionId_, zoom) : QPoint{};
}

void Editor::beginClipGesture()
{
    const auto clip = findClip(selectionId_);
    if (gesture_ || !preview_ || !clip || !project_.trackVisible(clip->track)
        || project_.trackKind(clip->track) != Kind::Video
        || position_ < clip->start || position_ >= clip->end())
        return;
    const auto key = clip->effects.framingAt(clip->in + position_ - clip->start);
    stopPlayback();
    gesture_ = ClipGesture{key, key, clipPanLimits(key.zoom), nullptr};
}

void Editor::updateClipPan(double dx, double dy)
{
    if (!gesture_ || !std::isfinite(dx) || !std::isfinite(dy))
        return;
    const auto clip = findClip(selectionId_);
    if (!clip)
        return;
    // Preserve existing manual offsets beyond the crop, but don't expose more empty space.
    const auto offset = [](int start, int limit, double delta) {
        return qRound(std::clamp(start + delta, double(std::min(start, -limit)),
                                double(std::max(start, limit))));
    };
    auto key = gesture_->start;
    key.x = offset(key.x, gesture_->limits.x(), dx);
    key.y = offset(key.y, gesture_->limits.y(), dy);
    previewFraming(*clip, key);
}

void Editor::updateClipPinch(double scale, double x, double y)
{
    if (!gesture_ || !std::isfinite(scale) || scale <= 0 || !std::isfinite(x) || !std::isfinite(y))
        return;
    const auto clip = findClip(selectionId_);
    if (!clip)
        return;
    auto key = gesture_->start;
    key.zoom = qRound(std::clamp(key.zoom * scale, 25., 400.));
    if (key.zoom == gesture_->current.zoom)
        return;

    // Unedited Fit clips have no transform in the playback graph. Prepare one
    // once for this gesture, without changing the project or rebuilding per tick.
    if (!clip->effects.fill && clip->effects.framing.isEmpty() && !gesture_->firstZoom) {
        auto draft = project_;
        auto selected = std::ranges::find(draft.clips, clip->id, &Clip::id);
        selected->effects.framing.append(FramingKey{});
        gesture_->firstZoom = std::make_unique<Engine>(draft, true);
    }
    const auto &engine = gesture_->firstZoom ? gesture_->firstZoom : preview_;
    const auto limits = engine->panLimits(clip->id, key.zoom);
    // Keep the point under the cursor stationary, up to the edge of the source.
    const double factor = double(key.zoom) / gesture_->start.zoom;
    const auto offset = [factor](int start, double anchor, int before, int after) {
        if (std::abs(start) > before)
            return start; // Preserve intentional off-canvas inspector positioning.
        return qRound(std::clamp(anchor + (start - anchor) * factor, -double(after), double(after)));
    };
    key.x = offset(key.x, x, gesture_->limits.x(), limits.x());
    key.y = offset(key.y, y, gesture_->limits.y(), limits.y());
    previewFraming(*clip, key);
}

void Editor::previewFraming(const Clip &clip, const FramingKey &key)
{
    if (key == gesture_->current)
        return;
    const auto &engine = gesture_->firstZoom ? gesture_->firstZoom : preview_;
    auto image = key == gesture_->start ? preview_->seek(position_)
                                        : engine->previewFraming(clip, position_, key);
    if (!image.isNull()) {
        gesture_->current = key;
        setImage(std::move(image));
    }
}

void Editor::finishClipGesture(bool apply)
{
    if (!gesture_)
        return;
    const auto key = gesture_->current;
    const bool changed = key != gesture_->start;
    gesture_.reset();
    if (!changed)
        return;
    const auto revision = projectRevision_;
    if (const auto clip = findClip(selectionId_); apply && clip)
        adjustFraming(*clip, key);
    if (revision == projectRevision_ && preview_)
        setImage(preview_->seek(position_));
}

void Editor::setClipFraming(bool fill, int x, int y, int zoom, bool keyframe)
{
    const auto selected = findClip(selectionId_);
    if (!selected || project_.trackKind(selected->track) == Kind::Audio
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
    setStatus({});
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
    setStatus({});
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
    reportSavedFile(path);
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
    prepareLoadedMedia();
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
        if (clip.asset == index && clip.stream == ClipStream::AudioOnly && !asset->hasEmbeddedAudio) {
            setStatus(tr("Select a video with sound. The timeline uses its audio separately."));
            return;
        }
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
    prepareLoadedMedia();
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
    finishClipGesture(false);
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

QVariantList Editor::exportFormats() const
{
    QVariantList formats;
    for (const auto &format : videoFormats) {
        formats.append(QVariantMap{{"extension", format.extension}, {"name", format.name},
                                   {"codecs", format.vp9 ? "VP9 / Opus" : "H.264 / AAC"}});
    }
    return formats;
}

QVariantList Editor::exportSizes() const
{
    QVariantList sizes;
    for (int resolution : videoResolutions)
        sizes.append(VideoExport{.resolution = resolution}.frameSize(false));
    return sizes;
}

QVariantMap Editor::exportSummary(const QString &extension, int resolution, bool compact,
                                  const QSize &customSize) const
{
    const VideoExport video{extension.toLower(), resolution, compact, customSize};
    const auto size = video.frameSize(vertical());
    const auto bytes = video.estimatedBytes(vertical(), duration(), preview_ ? preview_->videoCoverage(size) : 1.);
    if (!bytes)
        return {};
    const int divisor = std::gcd(size.width(), size.height());
    return {{"estimate", QLocale().formattedDataSize(bytes, 1, QLocale::DataSizeSIFormat)},
            {"aspect", QStringLiteral("%1:%2").arg(size.width() / divisor).arg(size.height() / divisor)}};
}

QString Editor::exportFileName(const QString &name, const QString &extension) const
{
    const auto base = name.trimmed();
    if (base.isEmpty() || base.startsWith('.') || base.endsWith('.') || base.contains('/')
        || base.contains('\\') || base.contains(':') || base.contains(QChar::Null))
        return {};

    // Allow dotted names like "Cut.v2" and a pasted filename with its extension.
    const auto suffix = QFileInfo(base).suffix().toLower();
    if (VideoExport{suffix}.format())
        return suffix == extension ? base : QString{};
    return base + "." + extension;
}

void Editor::exportVideo(const QUrl &folder, const QString &name, const QString &extension,
                         int resolution, bool compact, const QSize &customSize, bool replace)
{
    if (exporting_ || captionBusy_ || !duration())
        return;
    const VideoExport video{extension.toLower(), resolution, compact, customSize};
    const auto size = video.frameSize(project_.vertical);
    if (!video.format() || size.isEmpty()) {
        setStatus(QStringLiteral("Choose a supported video format and resolution."));
        return;
    }
    const auto directory = folder.toLocalFile();
    if (!QDir::isAbsolutePath(directory) || !QFileInfo(directory).isDir()) {
        setStatus(tr("Choose an existing export folder."));
        return;
    }
    const auto fileName = exportFileName(name, video.extension);
    if (fileName.isEmpty()) {
        setStatus(tr("Choose a valid file name for .%1 video.").arg(video.extension));
        return;
    }
    const auto file = QDir(directory).filePath(fileName);
    const QFileInfo destination(file);
    if (destination.exists() || destination.isSymLink()) {
        if (!destination.isFile() || destination.isSymLink()) {
            setStatus(tr("Choose a different file name or folder."));
            return;
        }
        const auto existing = destination.canonicalFilePath();
        for (const auto &asset : project_.assets) {
            if (QFileInfo(asset.path).canonicalFilePath() == existing) {
                setStatus(tr("Choose a file name or folder that won't overwrite your source media."));
                return;
            }
        }
        if (!replace) {
            emit exportReplacementRequested(folder, fileName);
            return;
        }
    }

    cancel_ = false;
    exporting_ = true;
    progress_ = 0;
    emit exportChanged();
    setStatus(QStringLiteral("Exporting %1 at %2 × %3…")
                  .arg(QFileInfo(file).fileName()).arg(size.width()).arg(size.height()));
    worker_ = std::jthread([this, snapshot = project_, file, video, replace] {
        QString error;
        QTemporaryFile temporary(QFileInfo(file).absoluteDir().filePath(".cutkind-XXXXXX." + video.extension));
        if (!temporary.open()) {
            error = temporary.errorString();
        } else {
            const auto staging = temporary.fileName();
            temporary.close();
            Engine renderer(snapshot, video);
            const auto progress = [this](int percent) {
                if (percent == 100)
                    return; // The render is complete, but the file still needs to be published.
                QMetaObject::invokeMethod(this, [this, percent] {
                    progress_ = percent;
                    emit exportChanged();
                }, Qt::QueuedConnection);
            };
            if (!renderer.exportVideo(staging, cancel_, progress, error)) {
                if (error.isEmpty())
                    error = tr("Could not finish exporting the video.");
            } else if (cancel_) {
                error = QStringLiteral("Export canceled.");
            } else if (!replace) {
                // Do not overwrite a file that appeared while we were rendering.
                if (temporary.rename(file))
                    temporary.setAutoRemove(false);
                else
                    error = tr("Could not save %1. %2").arg(file, temporary.errorString());
            } else if (std::rename(QFile::encodeName(staging).constData(),
                                   QFile::encodeName(file).constData()) != 0) {
                error = tr("Could not replace %1.").arg(file);
            }
        }
        QMetaObject::invokeMethod(this, [this, error, file] {
            exporting_ = false;
            if (error.isEmpty()) {
                progress_ = 100;
                reportSavedFile(file, true);
                emit videoExported(QUrl::fromLocalFile(file), QFileInfo(file).fileName());
            } else {
                setStatus(error);
            }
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
