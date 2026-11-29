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
#include <set>

namespace cutkind {
namespace {

std::unique_ptr<Mlt::Profile> makeProfile(bool vertical, bool preview)
{
    auto profile = std::make_unique<Mlt::Profile>("atsc_1080p_30");
    profile->set_width(vertical ? 1080 : 1920);
    profile->set_height(vertical ? 1920 : 1080);
    if (preview) {
        profile->set_width(profile->width() / 3);
        profile->set_height(profile->height() / 3);
    }
    profile->set_frame_rate(fps, 1);
    profile->set_sample_aspect(1, 1);
    profile->set_display_aspect(vertical ? 9 : 16, vertical ? 16 : 9);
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
                      std::optional<CaptionStyle> captionStyle)
{
    const int width = profile.width();
    const int height = profile.height();
    QImage image(width, height, QImage::Format_ARGB32_Premultiplied);
    image.fill(Qt::transparent);
    QPainter painter(&image);
    painter.setRenderHint(QPainter::Antialiasing);
    painter.setRenderHint(QPainter::TextAntialiasing);
    QFont font;
    const bool punch = captionStyle == CaptionStyle::Punch;
    font.setPixelSize(width / (captionStyle ? (width < height ? 19 : 34) : (width < height ? 16 : 25)));
    font.setWeight(punch ? QFont::Bold : QFont::DemiBold);
    painter.setFont(font);
    const int flags = Qt::AlignHCenter | Qt::TextWordWrap
        | (captionStyle ? 0 : Qt::TextDontClip);
    const int side = width / 10;
    const QRect textArea(side, 0, width - 2 * side, height / 3);
    const auto measured = painter.boundingRect(textArea, flags, text);
    const int padding = font.pixelSize() / 2;
    const int bottom = captionStyle ? 86 : 85;
    const int y = std::max(height / 10, height * bottom / 100 - measured.height());
    const int panelWidth = std::min(textArea.width() + padding, measured.width() + 2 * padding);
    painter.setPen(Qt::NoPen);
    painter.setBrush(punch ? QColor("#f0b4ca") : QColor(18, 17, 24, 218));
    painter.drawRoundedRect(QRect((width - panelWidth) / 2, y - padding / 2, panelWidth,
                                   measured.height() + padding), padding / 2, padding / 2);
    painter.setPen(punch ? QColor("#221629") : QColor(Qt::white));
    painter.drawText(QRect(side, y, textArea.width(), height - y), flags, text);
    painter.end();
    return image.save(path) ? path : QString{};
}

void fatalError(mlt_properties, void *context, mlt_event_data)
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

void applyEffects(Mlt::Producer &source, Mlt::Profile &profile, const Clip &clip,
                  Kind kind, const QString &path)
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
    if (kind != Kind::Audio && (effects.fill || !effects.framing.isEmpty() || (fading && !opaqueFade))) {
        Mlt::Filter transform(profile, "qtblend");
        transform.set_in_and_out(clip.in, clip.in + fade.last);
        double fill = 1.0;
        if (effects.fill && kind != Kind::Title) {
            const double media = sourceAspect(source, profile, kind, path);
            const double canvas = double(profile.width()) / profile.height();
            fill = std::max(media / canvas, canvas / media);
        }
        auto markers = fading && !opaqueFade ? fade.markers() : std::set<int>{0, fade.last};
        for (const auto &key : effects.framing) {
            if (key.frame >= clip.in && key.frame <= clip.in + fade.last)
                markers.insert(key.frame - clip.in);
        }
        for (const int frame : markers) {
            const auto key = effects.framingAt(clip.in + frame);
            const double zoom = fill * key.zoom / 100.0;
            const double width = profile.width() * zoom;
            const double height = profile.height() * zoom;
            const mlt_rect rectangle{(profile.width() - width) / 2 + profile.width() * key.x / 100.0,
                                     (profile.height() - height) / 2 + profile.height() * key.y / 100.0,
                                     width, height, opaqueFade ? 1.0 : fade.at(frame)};
            transform.anim_set("rect", rectangle, frame, clip.frames);
        }
        source.attach(transform);
    }
    if (kind != Kind::Audio && opaqueFade) {
        Mlt::Filter brightness(profile, "brightness");
        brightness.set_in_and_out(clip.in, clip.in + fade.last);
        for (const int frame : fade.markers())
            brightness.anim_set("level", fade.at(frame), frame, clip.frames);
        source.attach(brightness);
    }
    const bool audio = kind == Kind::Audio || kind == Kind::Video;
    const bool audioFade = fading && (effects.fadeAudio || kind == Kind::Audio);
    if (audio && (clip.volume != 100 || audioFade)) {
        Mlt::Filter volume(profile, "volume");
        if (!audioFade) {
            const double decibels = clip.volume == 0 ? -120.0 : 20.0 * std::log10(clip.volume / 100.0);
            volume.set("level", decibels);
        } else {
            volume.set_in_and_out(clip.in, clip.in + fade.last);
            auto markers = fade.markers();
            for (int step = 1; step < 10; ++step) {
                markers.insert(fade.in * step / 10);
                markers.insert(fade.last - fade.out * step / 10);
            }
            for (const int frame : markers) {
                const double gain = fade.at(frame) * clip.volume / 100.0;
                volume.anim_set("level", 20.0 * std::log10(std::max(gain, 0.000001)), frame, clip.frames);
            }
        }
        source.attach(volume);
    }
}

}

bool startEngine(QString &error)
{
    if (!mlt_factory_init(nullptr)) {
        error = QStringLiteral("MLT could not load its module directory.");
        return false;
    }
    const auto profile = makeProfile(true, true);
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
    const auto supported = QStringList{"mov", "mp4", "m4v", "mkv", "webm", "avi", "mpg", "mpeg",
                                       "mts", "m2ts", "wav", "mp3", "m4a", "aac", "flac", "ogg", "aiff"};
    if (QStringList{"jpg", "jpeg", "png", "webp", "bmp", "tiff", "tif"}.contains(
            QFileInfo(path).suffix().toLower())) {
        QImageReader reader(path);
        if (reader.canRead())
            return Asset{absolute, Kind::Image, maxFrames};
        return std::nullopt;
    }
    if (!supported.contains(QFileInfo(path).suffix().toLower()))
        return std::nullopt;

    auto profile = makeProfile(true, true);
    Mlt::Producer source(*profile, "avformat", QFile::encodeName(path).constData());
    if (!source.is_valid() || source.get_length() < 1)
        return std::nullopt;
    const bool video = source.get_int("video_index") >= 0;
    const bool audio = source.get_int("audio_index") >= 0;
    if (!video && !audio)
        return std::nullopt;
    return Asset{absolute, video ? Kind::Video : Kind::Audio, std::min(maxFrames, source.get_length())};
}

Engine::Engine(const Project &project, bool preview)
    : profile_(makeProfile(project.vertical, preview)),
      tractor_(std::make_unique<Mlt::Tractor>(*profile_)), duration_(project.duration())
{
    Mlt::Playlist background(*profile_);
    Mlt::Producer black(*profile_, "loader-nogl", "color:black");
    black.set("length", std::max(1, duration_));
    black.set_in_and_out(0, std::max(0, duration_ - 1));
    background.append(black);
    tractor_->set_track(background, 0);

    constexpr int captionLayer = int(Track::Titles) + 1;
    const int topLayer = project.showCaptions && !project.captions.isEmpty() ? captionLayer : int(Track::Titles);
    for (int layer = int(Track::Audio); layer <= topLayer; ++layer) {
        Mlt::Playlist playlist(*profile_);
        if (layer == int(Track::Audio))
            playlist.set("hide", 1);
        if (layer >= int(Track::Titles))
            playlist.set("hide", 2);
        QVector<Clip> clips;
        if (layer == captionLayer) {
            for (const auto &cue : project.captions) {
                if (cue.start < duration_) {
                    clips.append({cue.id, -1, Track::Titles, cue.start, 0,
                                  std::min(duration_ - cue.start, cue.frames), 100, cue.text});
                }
            }
        } else {
            for (const auto &clip : project.clips) {
                if (int(clip.track) == layer)
                    clips.append(clip);
            }
        }
        std::ranges::sort(clips, {}, &Clip::start);
        int cursor = 0;
        for (const auto &clip : clips) {
            if (clip.start > cursor)
                playlist.blank(clip.start - cursor - 1);
            cursor = clip.end();

            const auto kind = clip.asset < 0 ? Kind::Title : project.assets.at(clip.asset).kind;
            QString path;
            if (kind == Kind::Title) {
                if (!titles_)
                    titles_ = std::make_unique<QTemporaryDir>();
                if (titles_->isValid())
                    path = renderOverlay(clip.text, *profile_, titles_->filePath(newId() + ".png"),
                                         layer == captionLayer ? std::optional(project.captionStyle) : std::nullopt);
            } else {
                path = project.assets.at(clip.asset).path;
                if (!localFile(path)) {
                    if (error_.isEmpty())
                        error_ = QStringLiteral("Relink missing media: %1").arg(QFileInfo(path).fileName());
                    playlist.blank(clip.frames - 1);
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
                playlist.blank(clip.frames - 1);
                continue;
            }
            if (still) {
                source.set("length", clip.in + clip.frames);
                source.set_in_and_out(0, clip.in + clip.frames - 1);
            }
            if (layer == captionLayer && project.captionStyle == CaptionStyle::Punch && clip.frames >= 6) {
                Mlt::Filter enter(*profile_, "brightness");
                enter.set("alpha", "0=0.3;4=1");
                enter.set_in_and_out(0, clip.frames - 1);
                source.attach(enter);
            }
            applyEffects(source, *profile_, clip, kind, path);
            playlist.append(source, clip.in, clip.in + clip.frames - 1);
        }
        const int index = layer + 1;
        tractor_->set_track(playlist, index);
        if (clips.isEmpty())
            continue;
        if (layer < int(Track::Titles)) {
            Mlt::Transition mix(*profile_, "mix");
            mix.set("always_active", 1);
            mix.set("sum", 1);
            mix.set("start", 1.0);
            mix.set("accepts_blanks", 1);
            tractor_->plant_transition(mix, 0, index);
        }
        if (layer != int(Track::Audio)) {
            Mlt::Transition blend(*profile_, "qtblend");
            blend.set("always_active", 1);
            tractor_->plant_transition(blend, 0, index);
        }
    }
    tractor_->refresh();
    tractor_->set_in_and_out(0, std::max(0, duration_ - 1));
}

Engine::~Engine() = default;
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

bool Engine::exportMp4(const QString &file, const std::atomic_bool &cancel,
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

    std::atomic_bool failed = false;
    Mlt::Consumer output(*profile_, "avformat", QFile::encodeName(file).constData());
    if (!output.is_valid()) {
        error = QStringLiteral("The FFmpeg encoder could not be created.");
        return false;
    }
    const std::unique_ptr<Mlt::Event> event(output.listen("consumer-fatal-error", &failed, fatalError));
    if (audioOnly) {
        output.set("f", "wav");
        output.set("vn", 1);
        output.set("acodec", "pcm_s16le");
        output.set("ar", 16000);
        output.set("channels", 1);
    } else {
        output.set("f", "mp4");
        output.set("vcodec", "libx264");
        output.set("preset", "veryfast");
        output.set("crf", 19);
        output.set("pix_fmt", "yuv420p");
        output.set("acodec", "aac");
        output.set("ar", 48000);
        output.set("channels", 2);
        output.set("ab", "192k");
        output.set("movflags", "+faststart");
    }
    output.set("real_time", -1);
    output.set("terminate_on_pause", 1);
    tractor_->seek(0);
    tractor_->set_speed(1);
    if (output.connect(*tractor_) != 0 || output.start() != 0) {
        error = QStringLiteral("The FFmpeg encoder could not start.");
        return false;
    }

    int previous = -1;
    while (!output.is_stopped() && !cancel && !failed) {
        const int percent = std::clamp(output.position() * 100 / duration_, 0, 99);
        if (percent > previous) {
            progress(percent);
            previous = percent;
        }
        QThread::msleep(30);
    }
    output.stop();
    if (cancel) {
        error = QStringLiteral("Export canceled.");
        return false;
    }
    if (failed || output.position() < duration_ - 1 || QFileInfo(file).size() <= 0) {
        error = audioOnly ? QStringLiteral("FFmpeg could not finish the timeline audio mix.")
                          : QStringLiteral("FFmpeg could not finish the MP4.");
        return false;
    }
    progress(100);
    return true;
}

}
