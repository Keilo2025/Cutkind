// SPDX-License-Identifier: GPL-3.0-or-later
#include "editor.h"
#include <algorithm>

namespace cutkind {

Timing Editor::timingFor(const Clip &clip) const
{
    if (clip.timing.active())
        return clip.timing;
    // Existing constant-speed clips store their trim in the timewarped producer.
    const int speed = clip.effects.speed;
    const int limit = project_.assets.at(clip.asset).frames;
    const int first = std::min(clip.in * speed / 100, limit - 1);
    const int end = std::clamp((clip.in + clip.frames) * speed / 100, first + 1, limit);
    Timing timing{first, end - first};
    if (speed != 100)
        timing.keys.insert(0, speed);
    return timing;
}

int Editor::sourceOffset(int position) const
{
    const auto clip = findClip(selectionId_);
    if (!clip || project_.clipKind(*clip) != Kind::Video)
        return 0;
    const int offset = std::clamp(position, clip->start, clip->end() - 1) - clip->start;
    if (clip->timing.active())
        return clip->timing.sourceAt(clip->in + offset);
    return std::min(timingFor(*clip).length - 1, offset * clip->effects.speed / 100);
}

void Editor::setSpeedKey(int frame, int speed)
{
    const auto clip = findClip(selectionId_);
    if (!clip || project_.clipKind(*clip) != Kind::Video)
        return;
    auto timing = timingFor(*clip);
    if (frame < 0 || frame > timing.length || (speed && (speed < 25 || speed > 400)))
        return;
    if (speed)
        timing.keys.insert(frame, speed);
    else if (!timing.keys.remove(frame))
        return;
    retimeSelection(*clip, timing);
}

void Editor::setFreeze(int frame, int frames)
{
    const auto clip = findClip(selectionId_);
    if (!clip || project_.clipKind(*clip) != Kind::Video)
        return;
    auto timing = timingFor(*clip);
    if (frames < 0 || frames > 300 || (frames && (frame < 0 || frame >= timing.length)))
        return;
    timing.freezeAt = frames ? frame : -1;
    timing.freezeFrames = frames;
    retimeSelection(*clip, timing);
}

void Editor::resetTiming()
{
    const auto clip = findClip(selectionId_);
    if (clip && clip->timing.active())
        retimeSelection(*clip, {});
    else if (clip && clip->effects.speed != 100)
        setClipSpeed(100);
}

void Editor::retimeSelection(const Clip &clip, const Timing &timing)
{
    const auto old = timingFor(clip);
    if (timing == clip.timing)
        return;
    if (timing.active() && !timing.valid(project_.assets.at(clip.asset).frames)) {
        setStatus(tr("Keep at most 64 speed keys and a duration of 12 hours or less."));
        return;
    }
    // Convert output boundaries back through the old curve, then through the
    // new curve. A split in a hold can cover just one original picture.
    const auto fromOld = [&](int frame) {
        if (clip.timing.active())
            return old.sourceAt(frame);
        return std::clamp(frame * clip.effects.speed / 100 - old.first, 0, old.length);
    };
    const auto output = [&](int source) {
        return timing.active() ? timing.outputAt(source) : old.first + source;
    };
    const int first = clip.timing.active() ? fromOld(clip.in) : 0;
    const int end = clip.timing.active() ? fromOld(clip.in + clip.frames) : old.length;
    const int in = std::min(output(first), output(old.length) - 1);
    const int frames = std::max(1, output(end) - in);
    const int shift = frames - clip.frames;
    auto next = project_;
    const auto *sound = matchingAudio(clip);
    // Mac imports split picture and sound automatically. Only the exact,
    // still-aligned companion follows the ramp. Moved/trimmed audio is independent.
    if (sound && (sound->start != clip.start || sound->frames != clip.frames))
        sound = nullptr;
    for (auto &item : next.clips) {
        if (item.id == clip.id || (sound && item.id == sound->id)) {
            item.timing = timing.active() ? timing : Timing{};
            item.effects.speed = 100;
            item.in = in;
            item.frames = frames;
            QVector<FramingKey> framing;
            for (auto key : item.effects.framing) {
                key.frame = std::min(maxFrames - 1, output(fromOld(key.frame)));
                if (!framing.isEmpty() && framing.last().frame == key.frame)
                    framing.last() = key;
                else
                    framing.append(key);
            }
            item.effects.framing = std::move(framing);
            for (auto &effect : item.effects.stack) {
                QMap<int, int> keys;
                for (auto it = effect.keys.cbegin(); it != effect.keys.cend(); ++it)
                    keys.insert(std::min(maxFrames - 1, output(fromOld(it.key()))), it.value());
                effect.keys = std::move(keys);
            }
        } else if ((item.track == clip.track || (sound && item.track == sound->track)) && item.start > clip.start) {
            item.start += shift;
        }
    }
    for (const auto &item : std::as_const(next.clips)) {
        if ((item.track == clip.track || (sound && item.track == sound->track)) && !next.canPlace(item)) {
            setStatus(tr("Shorten the transition or adjust the speed to fit this track."));
            return;
        }
    }
    if (position_ >= clip.start && position_ < clip.end())
        position_ = clip.start + std::clamp(output(sourceOffset(position_)) - in, 0, frames - 1);
    commit(std::move(next));
}

QVariantList Editor::markers() const
{
    QVariantList result;
    const int limit = duration();
    for (int frame : project_.rhythm.markers) {
        if (frame >= limit)
            break;
        result.append(frame);
    }
    return result;
}

void Editor::toggleMarker()
{
    if (position_ < 0 || position_ >= duration())
        return;
    auto next = project_;
    auto &beats = next.rhythm.markers;
    auto it = std::ranges::lower_bound(beats, position_);
    if (it != beats.end() && *it == position_)
        beats.erase(it);
    else if (beats.size() < 10000)
        beats.insert(it, position_);
    else {
        setStatus(tr("Remove a marker before adding another. The limit is 10,000."));
        return;
    }
    commit(std::move(next));
}

void Editor::addBeats(int bpm)
{
    auto next = project_;
    if (!next.rhythm.addBeats(position_, duration(), bpm)) {
        setStatus(tr("Use 30 to 300 BPM and at most 10,000 markers."));
        return;
    }
    if (next.rhythm.markers != project_.rhythm.markers)
        commit(std::move(next));
}

void Editor::clearMarkers()
{
    if (project_.rhythm.markers.isEmpty())
        return;
    auto next = project_;
    next.rhythm.markers.clear();
    commit(std::move(next));
}

void Editor::seekMarker()
{
    const int frame = project_.rhythm.nearest(position_, 0, duration());
    if (frame >= 0)
        seek(frame);
}

void Editor::splitAtMarker()
{
    const auto clip = findClip(selectionId_);
    if (!clip)
        return;
    const int frame = project_.rhythm.nearest(position_, clip->start + clip->crossfade + 1,
                                               clip->end() - project_.outgoingCrossfade(*clip));
    if (frame < 0) {
        setStatus(tr("Place a marker inside the selected clip, outside a transition."));
        return;
    }
    seek(frame);
    split();
}

void Editor::setCaptionAnimation(const QString &name)
{
    if (!validAnimation(name) || project_.rhythm.animation == name)
        return;
    auto next = project_;
    next.rhythm.animation = name;
    commit(std::move(next));
}

void Editor::setTitleStyle(const QString &style)
{
    const auto selected = findClip(selectionId_);
    if (!selected || project_.clipKind(*selected) != Kind::Title)
        return;
    auto clip = *selected;
    if (!titlePreset(style, clip.titleFormat, project_.captionFormat))
        return;
    clip.titleStyle = style;
    replaceClip(std::move(clip));
}

QVariantList Editor::adjustments() const
{
    QVariantList result;
    for (const auto &layer : project_.rhythm.adjustments)
        result.append(layer.json().toVariantMap());
    return result;
}

void Editor::setAdjustment(int index, int start, int end, const QString &id, int amount)
{
    Adjustment layer{start, end, id, amount};
    auto next = project_;
    auto &layers = next.rhythm.adjustments;
    if (!layer.valid() || end > duration() || index < -1 || index >= layers.size())
        return;
    if (index == -1) {
        if (layers.size() >= 64)
            return;
        layers.append(layer);
    } else {
        if (layers.at(index) == layer)
            return;
        layers[index] = layer;
    }
    commit(std::move(next));
}

void Editor::removeAdjustment(int index)
{
    if (index < 0 || index >= project_.rhythm.adjustments.size())
        return;
    auto next = project_;
    next.rhythm.adjustments.removeAt(index);
    commit(std::move(next));
}

}
