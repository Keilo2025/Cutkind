// SPDX-License-Identifier: GPL-3.0-or-later
#include "engine.h"

#include <Mlt.h>
#include <QFile>
#include <QFileInfo>
#include <QImageReader>
#include <QPainter>
#include <QTemporaryDir>
#include <QThread>
#include <algorithm>
#include <cmath>
#include <numeric>
#include <set>

namespace cutkind {

const VideoFormat *VideoExport::format() const
{
    for (const auto &format : videoFormats) {
        if (extension == format.extension)
            return &format;
    }
    return nullptr;
}

QSize VideoExport::frameSize(bool vertical) const
{
    if (resolution == 0) {
        // All our encoders use 4:2:0, which needs even chroma-aligned dimensions.
        const auto valid = [](int pixels) { return pixels >= 16 && pixels <= 4096 && pixels % 2 == 0; };
        if (!valid(customSize.width()) || !valid(customSize.height()))
            return {};
        return customSize;
    }
    if (std::ranges::find(videoResolutions, resolution) == std::end(videoResolutions))
        return {};
    const int longEdge = resolution * 16 / 9;
    return vertical ? QSize(resolution, longEdge) : QSize(longEdge, resolution);
}

qint64 VideoExport::estimatedBytes(bool vertical, int frames, double coverage) const
{
    const auto size = frameSize(vertical);
    const auto *codec = format();
    if (size.isEmpty() || !codec || frames <= 0)
        return 0;

    // Constant-quality video has no fixed bitrate. Approximate typical 30 fps
    // footage at 1080p and scale sublinearly with pixel count for other sizes.
    // Reserve a small video budget even for stills, text and gaps.
    const double pixels = double(size.width()) * size.height() * (0.05 + 0.95 * coverage);
    const double baseKbps = codec->vp9 ? (compact ? 1500 : 3000) : (compact ? 2200 : 4500);
    const double videoKbps = baseKbps * std::pow(pixels / (1920 * 1080), 0.8);
    const double seconds = double(frames) / fps;
    // Allow for the container header and per-packet overhead.
    return 2048 + qRound64(seconds * (videoKbps + audioKbps()) * 1000 / 8 * 1.01);
}

// Use the same chain for playback, export and mixer analysis. A horizontal
// segment in time_map repeats one picture and returns silent audio samples.
bool applyTiming(Mlt::Producer &source, Mlt::Profile &profile, const Timing &timing)
{
    if (!timing.active())
        return true;
    Mlt::Chain chain(profile);
    Mlt::Link link("timeremap");
    if (!chain.is_valid() || !link.is_valid())
        return false;
    chain.set_source(source);
    const auto points = timing.points();
    const int length = points.last().output;
    chain.set("length", length);
    chain.set_in_and_out(0, length - 1);
    link.set("length", length + 1);
    link.set_in_and_out(0, length);
    for (const auto &point : points) {
        // MLT floors the time in native frames. Avoid falling one frame
        // behind when a frame boundary rounds down through double seconds.
        const double seconds = (timing.first + point.source + 1e-7) / fps;
        if (link.anim_set("time_map", seconds, point.output, length + 1))
            return false;
    }
    if (chain.attach(link))
        return false;
    source = Mlt::Producer(chain);
    return true;
}

namespace {

constexpr int previewResolution = 360;
const auto previewSize = VideoExport{.resolution = previewResolution}.frameSize(true);

std::unique_ptr<Mlt::Profile> makeProfile(QSize size)
{
    auto profile = std::make_unique<Mlt::Profile>("atsc_1080p_30");
    const int divisor = std::gcd(size.width(), size.height());
    profile->set_width(size.width());
    profile->set_height(size.height());
    profile->set_frame_rate(fps, 1);
    profile->set_sample_aspect(1, 1);
    profile->set_display_aspect(size.width() / divisor, size.height() / divisor);
    profile->set_progressive(1);
    profile->set_colorspace(709);
    profile->set_explicit(1);
    return profile;
}

bool localFile(const QString &path)
{
    const QFileInfo info(path);
    return info.isAbsolute() && info.isFile() && info.isReadable();
}

QString renderOverlay(const QString &text, const Mlt::Profile &profile, const QString &path,
                      const Project *captionProject, const Clip &clip)
{
    const int width = profile.width();
    const int height = profile.height();
    QImage image(width, height, QImage::Format_ARGB32_Premultiplied);
    image.fill(Qt::transparent);
    QPainter painter(&image);
    painter.setRenderHint(QPainter::Antialiasing);
    painter.setRenderHint(QPainter::TextAntialiasing);
    QFont font;
    const auto &format = captionProject ? captionProject->captionFormat : clip.titleFormat;
    const bool styled = captionProject || clip.titleStyle != "Original";
    const bool punch = captionProject && captionProject->captionStyle == CaptionStyle::Punch;
    const bool custom = format != CaptionFormat{};
    if (format.font == "Serif")
        font.setFamily("Georgia");
    if (format.font == "Mono")
        font.setFamily("Menlo");
    const int base = styled ? std::min(width / (width < height ? 19 : 34), height / 19)
                                    : std::min(width / (width < height ? 16 : 25), height / 14);
    font.setPixelSize(std::max(1, qRound(base * format.size / 100.)));
    font.setWeight(punch || format.font != "System" ? QFont::Bold : QFont::DemiBold);
    const int flags = Qt::AlignHCenter | (custom ? Qt::TextWrapAnywhere | Qt::TextWordWrap : Qt::TextWordWrap)
        | (styled ? 0 : Qt::TextDontClip);
    const int side = width / 10;
    const QRect textArea(side, 0, width - 2 * side, height / 3);
    QRect measured;
    for (;;) {
        painter.setFont(font);
        measured = painter.boundingRect(textArea, flags, text);
        if (!custom || measured.height() <= height * .72 || font.pixelSize() == 1)
            break;
        font.setPixelSize(std::max(1, font.pixelSize() * 9 / 10));
    }
    const int padding = font.pixelSize() / 2;
    const int bottom = styled ? 86 : 85;
    const int y = format.position == "Top" ? height * 14 / 100
                : format.position == "Middle" ? (height - measured.height()) / 2
                : std::max(height / 10, height * bottom / 100 - measured.height());
    const int margin = std::max(0, (textArea.width() - measured.width()) / 2);
    const int shift = format.alignment == "Left" ? -margin : format.alignment == "Right" ? margin : 0;
    if (format.background) {
        const int panelWidth = std::min(textArea.width() + padding, measured.width() + 2 * padding);
        painter.setPen(Qt::NoPen);
        painter.setBrush(!format.backgroundColor.isEmpty() ? QColor(format.backgroundColor)
                         : punch ? QColor("#f0b4ca") : QColor(18, 17, 24, 218));
        painter.drawRoundedRect(QRect((width - panelWidth) / 2 + shift, y - padding / 2, panelWidth,
                                       measured.height() + padding), padding / 2, padding / 2);
    }
    painter.setPen(!format.textColor.isEmpty() ? QColor(format.textColor)
                   : punch ? QColor("#221629") : QColor(Qt::white));
    painter.drawText(QRect(side + shift, y, textArea.width(), height - y), flags, text);
    painter.end();
    return image.save(path) ? path : QString{};
}

void markEvent(mlt_properties, void *context, mlt_event_data)
{
    static_cast<std::atomic_bool *>(context)->store(true);
}

struct FadeEnvelope {
    int last;
    int in;
    int out;

    double at(int frame) const
    {
        return std::min({1.0, in ? double(frame) / in : 1.0,
                          out ? double(last - frame) / out : 1.0});
    }

    std::set<int> markers() const
    {
        if (in + out <= last)
            return {0, in, last - out, last};
        const double peak = double(last) * in / (in + out);
        return {0, int(std::floor(peak)), int(std::ceil(peak)), last};
    }
};

double sourceAspect(Mlt::Producer &source, const Mlt::Profile &profile, Kind kind, const QString &path)
{
    if (kind == Kind::Image) {
        const auto size = QImageReader(path).size();
        if (!size.isEmpty())
            return double(size.width()) / size.height();
    }
    auto width = source.get_int("meta.media.width");
    auto height = source.get_int("meta.media.height");
    auto aspect = source.get_double("aspect_ratio");
    if (!width || !height || !aspect) {
        const std::unique_ptr<Mlt::Frame> frame(source.get_frame());
        if (frame && frame->is_valid()) {
            width = frame->get_int("meta.media.width");
            height = frame->get_int("meta.media.height");
            aspect = frame->get_double("aspect_ratio");
        }
        source.seek(0);
    }
    return width > 0 && height > 0 ? double(width) / height * (aspect > 0 ? aspect : 1.0)
                                   : double(profile.width()) / profile.height();
}

mlt_rect framingRect(const Mlt::Profile &profile, double fill, const FramingKey &key, double opacity)
{
    const double zoom = fill * key.zoom / 100.0;
    const double width = profile.width() * zoom;
    const double height = profile.height() * zoom;
    return {(profile.width() - width) / 2 + profile.width() * key.x / 100.0,
            (profile.height() - height) / 2 + profile.height() * key.y / 100.0,
            width, height, opacity};
}

std::shared_ptr<Mlt::Filter> applyEffects(Mlt::Producer &source, Mlt::Profile &profile,
                                          const Clip &clip, Kind kind, double fill)
{
    const auto &effects = clip.effects;
    const auto &adjustments = effects.imageAdjustments;
    if ((kind == Kind::Image || kind == Kind::Video) && adjustments != ImageAdjustments{}) {
        Mlt::Filter color(profile, "avfilter.eq");
        color.set("av.brightness", adjustments.brightness / 200.0);
        color.set("av.contrast", 1.0 + adjustments.contrast / 100.0);
        color.set("av.saturation", 1.0 + adjustments.saturation / 100.0);
        source.attach(color);
    }
    const FadeEnvelope fade{clip.frames - 1, std::min(effects.fadeIn, clip.frames - 1),
                           std::min(effects.fadeOut, clip.frames - 1)};
    const bool fading = fade.in || fade.out;
    const bool opaqueFade = fading && effects.transition == Transition::FadeThroughBlack;
    const bool dissolve = fading && effects.transition == Transition::Dissolve;
    std::shared_ptr<Mlt::Filter> transform;
    if (kind != Kind::Audio && (effects.fill || !effects.framing.isEmpty() || dissolve)) {
        transform = std::make_shared<Mlt::Filter>(profile, "qtblend");
        transform->set_in_and_out(clip.in, clip.in + fade.last);
        auto markers = dissolve ? fade.markers() : std::set<int>{0, fade.last};
        for (const auto &key : effects.framing) {
            if (key.frame >= clip.in && key.frame <= clip.in + fade.last)
                markers.insert(key.frame - clip.in);
        }
        for (const int frame : markers) {
            const auto key = effects.framingAt(clip.in + frame);
            const auto rectangle = framingRect(profile, fill, key, dissolve ? fade.at(frame) : 1.0);
            transform->anim_set("rect", rectangle, frame, clip.frames);
        }
        source.attach(*transform);
    }
    if (kind != Kind::Audio && opaqueFade) {
        Mlt::Filter brightness(profile, "brightness");
        brightness.set_in_and_out(clip.in, clip.in + fade.last);
        for (const int frame : fade.markers())
            brightness.anim_set("level", fade.at(frame), frame, clip.frames);
        source.attach(brightness);
    }
    if (clip.supportsAudio(kind) && clip.volume != 100) {
        Mlt::Filter volume(profile, "volume");
        volume.set("level", clip.volume == 0 ? -120.0 : 20.0 * std::log10(clip.volume / 100.0));
        source.attach(volume);
    }
    return transform;
}

bool mixClips(Mlt::Playlist &playlist, Mlt::Profile &profile, const Clip &clip, bool video)
{
    const int frames = clip.crossfade;
    // MLT replaces the tail and head of the last two cuts with one shared segment.
    const int left = playlist.count() - 2;
    Mlt::Transition audio(profile, "mix");
    if (!audio.is_valid())
        return false;
    // MLT ramps from the previous weight to frame / frames during each audio block.
    // Reach full gain by the end of the final block so the cut does not click.
    if (!video && clip.mixStyle != "dissolve") {
        // Both producers have already applied their own transition envelopes.
        audio.set("sum", 1);
        audio.set("start", 1.0);
    } else {
        audio.set("start", 0.0);
        audio.set("end", double(frames) / (frames - 1));
    }
    audio.set("accepts_blanks", 1);
    if (playlist.mix(left, frames, &audio) != 0)
        return false;
    if (!video)
        return true;
    if (clip.mixStyle != "dissolve" || clip.easing != Easing::Linear)
        return addVideoTransition(playlist, profile, left + 1, clip.mixStyle, clip.easing);
    Mlt::Transition dissolve(profile, "luma");
    if (!dissolve.is_valid())
        return false;
    dissolve.set("alpha_over", 1);
    dissolve.set("fix_background_alpha", 1);
    return playlist.mix_add(left + 1, &dissolve) == 0;
}

}

bool startEngine(QString &error)
{
    if (!mlt_factory_init(nullptr)) {
        error = QStringLiteral("MLT could not load its module directory.");
        return false;
    }
    registerEffectServices();
    const auto profile = makeProfile(previewSize);
    Mlt::Consumer encoder(*profile, "avformat");
    Mlt::Consumer playback(*profile, "sdl2_audio");
    Mlt::Transition blend(*profile, "qtblend");
    Mlt::Filter volume(*profile, "volume");
    if (!encoder.is_valid() || !playback.is_valid() || !blend.is_valid() || !volume.is_valid()) {
        error = QStringLiteral("Cutkind needs MLT’s FFmpeg, SDL 2, Qt 6 and Normalize modules.");
        return false;
    }
    Mlt::Filter color(*profile, "avfilter.eq");
    if (!color.is_valid()) {
        error = QStringLiteral("Cutkind needs the eq filter in MLT’s FFmpeg module.");
        return false;
    }
    return true;
}

std::optional<Asset> inspectMedia(const QString &path, QString &error)
{
    error = QStringLiteral("Cannot read media: %1").arg(QFileInfo(path).fileName());
    if (!localFile(path))
        return std::nullopt;
    const auto absolute = QFileInfo(path).absoluteFilePath();
    const auto suffix = QFileInfo(path).suffix().toLower();
    const bool audioFile = QStringList{"wav", "mp3", "m4a", "aac", "flac", "aiff"}.contains(suffix);
    if (QStringList{"jpg", "jpeg", "png", "webp", "bmp", "tiff", "tif"}.contains(suffix)) {
        QImageReader reader(path);
        if (reader.canRead())
            return Asset{absolute, Kind::Image, maxFrames};
        return std::nullopt;
    }
    if (!audioFile && !QStringList{"mov", "mp4", "m4v", "mkv", "webm", "avi", "mpg", "mpeg",
                                   "mts", "m2ts", "ogg"}.contains(suffix))
        return std::nullopt;

    auto profile = makeProfile(previewSize);
    Mlt::Producer source(*profile, "avformat", QFile::encodeName(path).constData());
    if (!source.is_valid() || source.get_length() < 1)
        return std::nullopt;
    const bool audio = source.get_int("audio_index") >= 0;
    // MLT can report embedded album artwork as an audio file's video stream.
    const bool video = source.get_int("video_index") >= 0 && !(audioFile && audio);
    if (!video && !audio)
        return std::nullopt;
    return Asset{absolute, video ? Kind::Video : Kind::Audio,
                 std::min(maxFrames, source.get_length()), video && audio};
}

Engine::Engine(const Project &project, bool preview)
    : Engine(project, preview ? VideoExport{.resolution = previewResolution} : VideoExport{})
{}

Engine::Engine(const Project &project, const VideoExport &video)
    : video_(video), duration_(project.duration())
{
    const auto size = video_.frameSize(project.vertical);
    // Build the whole graph at the output size, including titles, transforms and effects.
    profile_ = makeProfile(size.isEmpty() ? previewSize : size);
    tractor_ = std::make_unique<Mlt::Tractor>(*profile_);
    if (!video_.format() || size.isEmpty()) {
        error_ = QStringLiteral("Choose a supported video format and resolution.");
        duration_ = 0;
        return;
    }
    Mlt::Playlist background(*profile_);
    Mlt::Producer black(*profile_, "loader-nogl", "color:black");
    black.set("length", std::max(1, duration_));
    black.set_in_and_out(0, std::max(0, duration_ - 1));
    background.append(black);
    tractor_->set_track(background, 0);

    const auto curves = mixCurves(project, *profile_, error_);
    if (!error_.isEmpty())
        return;
    auto rows = project.tracks();
    const int captionLayer = rows.size();
    const int graphicsLayer = captionLayer + 1;
    QVector<QVector<Clip>> layers(rows.size() + 2);
    for (const auto &clip : project.clips) {
        // Keep the full edit duration, but omit hidden tracks from every output.
        if (!project.trackVisible(clip.track))
            continue;
        layers[clip.track].append(clip);
        // Avoid switching color conversions at the edges of an RGBA transition.
        rgba_ |= (clip.mixStyle != "dissolve" && project.clipKind(clip) != Kind::Audio)
            || clip.easing != Easing::Linear || clip.effects.blend != "normal"
            || clip.effects.grade != Grade{} || clip.effects.transition > Transition::FadeThroughBlack
            || std::ranges::any_of(clip.effects.stack, [](const Effect &effect) {
                const auto *spec = effectSpec(effect.id);
                return effect.enabled && spec && !spec->audioService;
            });
    }
    if (!project.graphics.isEmpty()) {
        rows.prepend({graphicsLayer, Kind::Title, 1});
        for (const auto &graphic : project.graphics) {
            if (graphic.start < duration_)
                layers[graphicsLayer].append({newId(), -1, Track::Titles, graphic.start, 0,
                                              std::min(duration_ - graphic.start, graphic.frames)});
        }
        rgba_ = true;
    }
    if (project.showCaptions && !project.captions.isEmpty()) {
        rows.prepend({captionLayer, Kind::Title, 1});
        for (const auto &cue : project.captions) {
            if (cue.start < duration_) {
                layers[captionLayer].append({cue.id, -1, Track::Titles, cue.start, 0,
                                             std::min(duration_ - cue.start, cue.frames), 100, cue.text});
            }
        }
    }
    int index = 0;
    for (auto row = rows.crbegin(); row != rows.crend(); ++row) {
        const int layer = row->id;
        // The title row is present even with no titles. By this point all
        // picture transitions are in the field, but no text has been drawn.
        if (layer == Track::Titles && !project.rhythm.adjustments.isEmpty()) {
            rgba_ = true;
            if (!plantAdjustments(*tractor_, *profile_, project.rhythm.adjustments, duration_)) {
                error_ = QStringLiteral("Could not render the adjustment layers.");
                return;
            }
        }
        auto &clips = layers[layer];
        if (clips.isEmpty())
            continue;
        Mlt::Playlist playlist(*profile_);
        if (row->kind == Kind::Audio)
            playlist.set("hide", 1);
        if (row->kind == Kind::Title)
            playlist.set("hide", 2);
        std::ranges::sort(clips, {}, &Clip::start);
        int cursor = 0;
        for (qsizetype i = 0; i < clips.size(); ++i) {
            const auto &clip = clips.at(i);
            if (clip.start > cursor)
                playlist.blank(clip.start - cursor - 1);
            cursor = clip.end();

            if (layer == graphicsLayer) {
                Mlt::Producer source(*profile_, "loader-nogl", "color:0x00000000");
                source.set("length", clip.frames);
                source.set_in_and_out(0, clip.frames - 1);
                if (!source.is_valid() || !attachGraphic(source, *profile_, project.graphics.at(i))) {
                    error_ = QStringLiteral("Could not render motion graphics.");
                    return;
                }
                playlist.append(source, 0, clip.frames - 1);
                continue;
            }
            const auto kind = project.clipKind(clip);
            QString path;
            if (kind == Kind::Title) {
                if (!titles_)
                    titles_ = std::make_unique<QTemporaryDir>();
                if (titles_->isValid())
                    path = renderOverlay(clip.text, *profile_, titles_->filePath(newId() + ".png"),
                                         layer == captionLayer ? &project : nullptr, clip);
            } else {
                path = project.assets.at(clip.asset).path;
                if (!localFile(path)) {
                    if (error_.isEmpty())
                        error_ = QStringLiteral("Relink missing media: %1").arg(QFileInfo(path).fileName());
                    playlist.blank(clip.frames - clip.crossfade - 1);
                    continue;
                }
            }

            const bool still = kind == Kind::Title || kind == Kind::Image;
            auto resource = QByteArray(still ? "qimage:" : "avformat:") + QFile::encodeName(path);
            const bool retimed = clip.effects.speed != 100;
            if (retimed)
                resource.prepend("timewarp:" + QByteArray::number(clip.effects.speed / 100.0) + ':');
            Mlt::Producer source(*profile_, "loader-nogl", resource.constData());
            if (path.isEmpty() || !source.is_valid()) {
                if (error_.isEmpty())
                    error_ = kind == Kind::Title ? QStringLiteral("An overlay could not be rendered.")
                                                 : QStringLiteral("Could not decode %1.").arg(QFileInfo(path).fileName());
                playlist.blank(clip.frames - clip.crossfade - 1);
                continue;
            }
            if (kind == Kind::Video) {
                // Cache only metadata already on the producer. Changing export settings
                // must not seek or decode media. Zero means full frame or unknown.
                double aspect = 0;
                if (!clip.effects.fill && clip.effects.framing.isEmpty()) {
                    const auto prefix = "meta.media." + QByteArray::number(source.get_int("video_index")) + ".codec.";
                    const int w = source.get_int((prefix + "width").constData());
                    const int h = source.get_int((prefix + "height").constData());
                    const double sar = source.get_double((prefix + "sample_aspect_ratio").constData());
                    if (w > 0 && h > 0) {
                        aspect = double(w) / h * (sar > 0 ? sar : 1.);
                        if (source.get_int((prefix + "rotate").constData()) % 180)
                            aspect = 1. / aspect;
                    }
                }
                framesByAspect_[aspect] += clip.frames - clip.crossfade;
            }
            // Disable the other stream on the producer itself, including timewarped cuts.
            if (clip.stream == ClipStream::VideoOnly) {
                source.set("audio_index", -1);
                source.set("astream", -1);
            } else if (clip.stream == ClipStream::AudioOnly) {
                source.set("video_index", -1);
                source.set("vstream", -1);
            }
            if (still) {
                // qimage caches scaled YUV pixels without the conversion's color-space tag.
                // Keep both sides of a dissolve in the profile space on repeat seeks.
                if (kind == Kind::Image)
                    source.set("set.colorspace", profile_->colorspace());
                source.set("length", clip.in + clip.frames);
                source.set_in_and_out(0, clip.in + clip.frames - 1);
            }
            if (!applyTiming(source, *profile_, clip.timing)) {
                error_ = QStringLiteral("This clip needs the MLT time remap service.");
                return;
            }
            if (layer == captionLayer) {
                const auto &animation = project.rhythm.animation;
                const auto alpha = [&](int frame) {
                    return captionAlpha(animation, project.captionStyle, frame, clip.frames);
                };
                if (alpha(0) < 1.) {
                    Mlt::Filter enter(*profile_, "brightness");
                    enter.set_in_and_out(0, clip.frames - 1);
                    const int ramp = animation == "Fade" ? std::min(6, (clip.frames - 1) / 2) : 4;
                    for (int frame : {0, ramp, clip.frames - 1 - ramp, clip.frames - 1})
                        enter.anim_set("alpha", alpha(frame), frame, clip.frames);
                    source.attach(enter);
                }
            }
            const bool framed = (kind == Kind::Video || kind == Kind::Image)
                && (clip.effects.fill || !clip.effects.framing.isEmpty());
            const double canvas = double(profile_->width()) / profile_->height();
            const double ratio = framed ? sourceAspect(source, *profile_, kind, path) / canvas : 1.;
            const double fill = clip.effects.fill ? std::max(ratio, 1. / ratio) : 1.;
            auto transform = applyEffects(source, *profile_, clip, kind, fill);
            if (framed)
                transforms_.insert(clip.id, {std::move(transform), ratio, fill});
            if (!attachStack(source, *profile_, clip, error_))
                return;
            const auto *next = i + 1 < clips.size() ? &clips.at(i + 1) : nullptr;
            if (clip.supportsAudio(kind)
                && !attachAudioFades(source, *profile_, clip, kind == Kind::Audio, next, curves.value(clip.id))) {
                error_ = QStringLiteral("Could not apply the sound fades.");
                return;
            }
            if (clip.effects.blend != "normal") {
                const auto *spec = blendSpec(clip.effects.blend);
                Mlt::Filter mode(*profile_, "qtblend_mode");
                if (!spec || !mode.is_valid() || mode.set("mode", spec->mode) || source.attach(mode)) {
                    error_ = QStringLiteral("Could not set the clip blend mode. Check the MLT Qt module.");
                    return;
                }
            }
            // A missing predecessor is already represented by a blank through its end.
            const bool missingPrevious = clip.crossfade && playlist.is_blank(playlist.count() - 1);
            const int skip = missingPrevious ? clip.crossfade : 0;
            playlist.append(source, clip.in + skip, clip.in + clip.frames - 1);
            if (clip.crossfade && !missingPrevious
                && !mixClips(playlist, *profile_, clip, row->kind == Kind::Video)) {
                error_ = QStringLiteral("Could not create the crossfade between clips.");
                return;
            }
        }
        tractor_->set_track(playlist, ++index);
        if (row->kind != Kind::Title) {
            Mlt::Transition mix(*profile_, "mix");
            mix.set("always_active", 1);
            mix.set("sum", 1);
            mix.set("start", 1.0);
            mix.set("accepts_blanks", 1);
            tractor_->plant_transition(mix, 0, index);
        }
        if (row->kind != Kind::Audio) {
            Mlt::Transition blend(*profile_, "qtblend");
            blend.set("always_active", 1);
            tractor_->plant_transition(blend, 0, index);
        }
    }
    tractor_->refresh();
    tractor_->set_in_and_out(0, std::max(0, duration_ - 1));
}

Engine::~Engine() = default;
double Engine::videoCoverage(QSize output) const
{
    if (!duration_ || output.isEmpty())
        return 0;
    const double canvas = double(output.width()) / output.height();
    double frames = 0;
    for (auto it = framesByAspect_.cbegin(); it != framesByAspect_.cend(); ++it) {
        const double aspect = it.key();
        frames += it.value() * (aspect > 0 ? std::min(canvas / aspect, aspect / canvas) : 1.);
    }
    return std::min(frames / duration_, 1.);
}

Mlt::Tractor &Engine::tractor() const { return *tractor_; }
Mlt::Profile &Engine::profile() const { return *profile_; }

QImage Engine::imageFromFrame(void *handle)
{
    if (!handle)
        return {};
    auto frame = static_cast<mlt_frame>(handle);
    mlt_image_format format = mlt_image_rgba;
    int width = 0;
    int height = 0;
    uint8_t *data = nullptr;
    if (mlt_frame_get_image(frame, &data, &format, &width, &height, 0) != 0
        || !data || format != mlt_image_rgba || width <= 0 || height <= 0)
        return {};
    return QImage(data, width, height, width * 4, QImage::Format_RGBA8888).copy();
}

QImage Engine::seek(int position)
{
    if (!duration_)
        return {};
    tractor_->seek(std::clamp(position, 0, duration_ - 1));
    const std::unique_ptr<Mlt::Frame> frame(tractor_->get_frame());
    if (!frame || !frame->is_valid())
        return {};
    frame->set("consumer.rescale", "bilinear");
    frame->set("consumer.width", profile_->width());
    frame->set("consumer.height", profile_->height());
    frame->set("consumer.aspect_ratio", 1.0);
    auto raw = frame->get_frame();
    mlt_image_format format = mlt_image_rgba;
    auto width = profile_->width();
    auto height = profile_->height();
    uint8_t *pixels = nullptr;
    if (mlt_frame_get_image(raw, &pixels, &format, &width, &height, 0) != 0
        || format != mlt_image_rgba || !pixels)
        return {};
    return QImage(pixels, width, height, width * 4, QImage::Format_RGBA8888).copy();
}

QPoint Engine::panLimits(const QString &id, int zoom) const
{
    const auto entry = transforms_.constFind(id);
    if (entry == transforms_.cend())
        return {};
    // Only the picture outside the crop can be pulled into the canvas.
    const auto limit = [scale = entry->fill * zoom](double fitted) {
        const double excess = scale * std::min(1., fitted) - 100.;
        return int(std::clamp(std::floor(excess / 2 + 1e-6), 0., double(maxFramingOffset)));
    };
    return {limit(entry->relativeAspect), limit(1. / entry->relativeAspect)};
}

QImage Engine::previewFraming(const Clip &clip, int position, const FramingKey &key)
{
    const auto entry = transforms_.constFind(clip.id);
    if (entry == transforms_.cend())
        return {};
    // Temporarily override only this producer while rendering a paused frame.
    // Other layers, transitions and captions stay in the normal composite.
    auto &filter = *entry->filter;
    const auto alpha = filter.anim_get_rect("rect", position - clip.start, clip.frames).o;
    const QByteArray animation(filter.get("rect"));
    filter.set("rect", framingRect(*profile_, entry->fill, key, alpha));
    auto image = seek(position);
    filter.set("rect", animation.constData());
    return image;
}

bool Engine::exportVideo(const QString &file, const std::atomic_bool &cancel,
                         const std::function<void(int)> &progress, QString &error)
{
    return render(file, false, cancel, progress, error);
}

bool Engine::exportSpeechWav(const QString &file, const std::atomic_bool &cancel, QString &error)
{
    return render(file, true, cancel, [](int) {}, error);
}

bool Engine::render(const QString &file, bool audioOnly, const std::atomic_bool &cancel,
                    const std::function<void(int)> &progress, QString &error)
{
    error = error_;
    if (!error.isEmpty())
        return false;
    if (!duration_) {
        error = QStringLiteral("Add a clip before exporting.");
        return false;
    }

    std::atomic_bool failed = false, ended = false;
    Mlt::Consumer output(*profile_, "avformat", QFile::encodeName(file).constData());
    if (!output.is_valid()) {
        error = QStringLiteral("The FFmpeg encoder could not be created.");
        return false;
    }
    const std::unique_ptr<Mlt::Event> event(output.listen("consumer-fatal-error", &failed, markEvent));
    const std::unique_ptr<Mlt::Event> stopped(output.listen("consumer-stopped", &ended, markEvent));
    const auto &format = *video_.format();
    std::unique_ptr<Mlt::Event> opusTiming;
    if (audioOnly) {
        output.set("f", "wav");
        output.set("vn", 1);
        output.set("acodec", "pcm_s16le");
        output.set("ar", 16000);
        output.set("channels", 1);
    } else {
        output.set("f", format.muxer);
        if (format.vp9) {
            output.set("vcodec", "libvpx-vp9");
            output.set("acodec", "libopus");
            output.set("vb", 0);
            output.set("crf", video_.compact ? 36 : 28);
            output.set("speed", 4);
            output.set("row-mt", 1);
            // At start MLT forwards its frame-drop threshold (µs) as an Opus packet
            // duration (ms). Offline exports never drop frames, so use 20 ms for Opus.
            opusTiming.reset(output.listen("property-changed", &output,
                [](mlt_properties props, void *, mlt_event_data data) {
                    if (qstrcmp(mlt_event_data_to_string(data), "frame_duration") == 0
                        && mlt_properties_get_int(props, "frame_duration") > 120)
                        mlt_properties_set_int(props, "frame_duration", 20);
                }));
        } else {
            output.set("vcodec", "libx264");
            output.set("acodec", "aac");
            output.set("preset", "veryfast");
            output.set("crf", video_.compact ? 26 : 19);
        }
        output.set("pix_fmt", "yuv420p");
        if (rgba_)
            output.set("mlt_image_format", "rgba");
        output.set("ar", 48000);
        output.set("channels", 2);
        output.set("ab", video_.audioKbps() * 1000);
        if (format.fastStart)
            output.set("movflags", "+faststart");
    }
    output.set("real_time", -1);
    output.set("terminate_on_pause", 1);
    if (output.connect(*tractor_) != 0) {
        error = QStringLiteral("Could not connect the timeline to the encoder.");
        return false;
    }

    int previous = -1;
    for (int attempt = 0; attempt < 2; ++attempt) {
        tractor_->seek(0);
        tractor_->set_speed(1);
        ended = false;
        if (output.start() != 0) {
            error = QStringLiteral("The FFmpeg encoder could not start.");
            return false;
        }
        while (!ended && !output.is_stopped() && !cancel && !failed) {
            const int percent = std::clamp(output.position() * 100 / duration_, 0, 99);
            if (percent > previous) {
                progress(percent);
                previous = percent;
            }
            QThread::msleep(30);
        }
        // MLT avformat sets "running" after starting its thread. On a busy
        // system a short render can exit before that flag is set. Join the
        // thread and retry only this race if it produced no frames.
        const bool missedStart = ended && !output.is_stopped() && output.position() <= 0;
        output.stop();
        if (!missedStart || cancel || failed)
            break;
    }
    if (cancel) {
        error = QStringLiteral("Export canceled.");
        return false;
    }
    if (failed || output.position() < duration_ - 1 || QFileInfo(file).size() <= 0) {
        error = audioOnly ? QStringLiteral("FFmpeg could not finish the timeline audio mix.")
                          : QStringLiteral("FFmpeg could not finish the %1 video.").arg(format.name);
        return false;
    }
    if (!audioOnly) {
        // MLT can drop a stream when FFmpeg lacks its encoder. Never publish a partial file.
        Mlt::Producer check(*profile_, "avformat", QFile::encodeName(file).constData());
        if (!check.is_valid() || check.get_int("video_index") < 0 || check.get_int("audio_index") < 0) {
            error = QStringLiteral("Incomplete %1 video. Check that FFmpeg supports %2.")
                        .arg(format.name, format.vp9 ? "VP9 and Opus" : "H.264 and AAC");
            return false;
        }
    }
    progress(100);
    return true;
}

}
