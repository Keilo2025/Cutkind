// SPDX-License-Identifier: GPL-3.0-or-later
#include "effects.h"
#include "project.h"

#include <Mlt.h>
#include <QImage>
#include <algorithm>
#include <cmath>
#include <cstring>
#include <numbers>

namespace cutkind {
namespace {

constexpr auto fadeService = "cutkind.audioFade";
constexpr auto graphicService = "cutkind.graphic";
constexpr auto stackService = "cutkind.stack";
constexpr auto transitionService = "cutkind.transition";

// Wrap decoder data read-only. QImage detaches on the first write, preserving
// cached still images and frame buffers used by other consumers.
QImage readFrame(mlt_frame frame, int width, int height)
{
    mlt_image_format format = mlt_image_rgba;
    uint8_t *data = nullptr;
    if (mlt_frame_get_image(frame, &data, &format, &width, &height, 0)
        || !data || format != mlt_image_rgba)
        return {};
    return QImage(static_cast<const uchar *>(data), width, height, width * 4, QImage::Format_RGBA8888);
}

int writeFrame(mlt_frame frame, const QImage &result, uint8_t **data, mlt_image_format *format,
               int *width, int *height)
{
    if (result.isNull())
        return 1;
    *width = result.width();
    *height = result.height();
    *format = mlt_image_rgba;
    const int bytes = *width * *height * 4;
    auto output = static_cast<uint8_t *>(mlt_pool_alloc(bytes));
    if (!output)
        return 1;
    std::memcpy(output, result.constBits(), bytes);
    *data = output;
    mlt_frame_set_alpha(frame, nullptr, 0, nullptr);
    return mlt_frame_set_image(frame, output, bytes, mlt_pool_release);
}

int graphicImage(mlt_frame frame, uint8_t **data, mlt_image_format *format, int *w, int *h, int)
{
    const int local = mlt_frame_pop_service_int(frame);
    auto filter = static_cast<mlt_filter>(mlt_frame_pop_service(frame));
    const auto *graphic = static_cast<const Graphic *>(
        mlt_properties_get_data(MLT_FILTER_PROPERTIES(filter), "graphic", nullptr));
    const auto profile = mlt_service_profile(MLT_FILTER_SERVICE(filter));
    return writeFrame(frame, graphic->render({profile->width, profile->height}, local),
                      data, format, w, h);
}

int filterImage(mlt_frame frame, uint8_t **data, mlt_image_format *format, int *w, int *h, int)
{
    auto filter = static_cast<mlt_filter>(mlt_frame_pop_service(frame));
    const auto properties = MLT_FILTER_PROPERTIES(filter);
    const auto *stack = static_cast<const QVector<Effect> *>(
        mlt_properties_get_data(properties, "stack", nullptr));
    const int position = mlt_filter_get_position(filter, frame);
    const int length = mlt_filter_get_length(filter);
    auto image = readFrame(frame, *w, *h);
    const int sourceFrame = position + mlt_filter_get_in(filter);
    if (const auto *layers = static_cast<const QVector<Adjustment> *>(
            mlt_properties_get_data(properties, "adjustments", nullptr))) {
        for (const auto &layer : *layers)
            if (position >= layer.start && position < layer.end)
                applyVisual(image, {layer.id, layer.amount}, position, length);
    } else {
        for (const auto &effect : *stack)
            applyVisual(image, {effect.id, effect.amountAt(sourceFrame)}, position, length);
    }
    if (const auto *grade = static_cast<const Grade *>(mlt_properties_get_data(properties, "grade", nullptr)))
        grade->apply(image);
    const int in = mlt_properties_get_int(properties, "fadeIn");
    const int out = mlt_properties_get_int(properties, "fadeOut");
    if (position < in || length - 1 - position < out) {
        const double t = std::min(in ? double(position) / in : 1.,
                                  out ? double(length - 1 - position) / out : 1.);
        const auto style = QString::fromLatin1(mlt_properties_get(properties, "fadeStyle"));
        QImage base(image.size(), image.format());
        base.fill(style == "white" ? Qt::white : Qt::transparent);
        image = compositeTransition(base, image, style == "white" ? QStringLiteral("dissolve") : style, t);
    }
    return writeFrame(frame, image, data, format, w, h);
}

int mixImage(mlt_frame frame, uint8_t **data, mlt_image_format *format, int *w, int *h, int)
{
    const auto other = mlt_frame_pop_frame(frame);
    const int position = mlt_frame_pop_service_int(frame);
    auto transition = static_cast<mlt_transition>(mlt_frame_pop_service(frame));
    const auto properties = MLT_TRANSITION_PROPERTIES(transition);
    const auto style = QString::fromLatin1(mlt_properties_get(properties, "style"));
    const auto easing = Easing(mlt_properties_get_int(properties, "easing"));
    double t = std::clamp(double(position) / std::max(1, int(mlt_transition_get_length(transition)) - 1), 0., 1.);
    switch (easing) {
    case Easing::Smooth: t = t * t * (3 - 2 * t); break;
    case Easing::EaseIn: t *= t; break;
    case Easing::EaseOut: t *= 2 - t; break;
    case Easing::Linear: break;
    }
    const auto a = readFrame(frame, *w, *h);
    auto b = readFrame(other, *w, *h);
    if (a.isNull() || b.isNull())
        return 1;
    if (b.size() != a.size())
        b = b.scaled(a.size(), Qt::IgnoreAspectRatio, Qt::SmoothTransformation);
    return writeFrame(frame, compositeTransition(a, b, style, t), data, format, w, h);
}

// Each clip owns its own gain, including the shared part of a playlist mix.
// Derive it from source position so seeking never depends on a previous block.
struct SoundRamp {
    int frames = 0;
    QString style;

    double at(double position) const
    {
        if (position >= frames || !frames)
            return 1;
        const double t = std::max(0., position / frames);
        if (style == "equalPower")
            return std::sin(t * std::numbers::pi / 2);
        if (style == "smooth")
            return t * t * (3 - 2 * t);
        return std::max(0., 2 * t - 1);
    }
};

struct SoundEnvelope {
    int length, fadeIn, fadeOut;
    SoundRamp incoming, outgoing;
    QVector<float> curve;
};

int fadeSound(mlt_frame frame, void **buffer, mlt_audio_format *format, int *frequency,
              int *channels, int *samples)
{
    const auto filter = static_cast<mlt_filter>(mlt_frame_pop_audio(frame));
    const auto &fade = *static_cast<const SoundEnvelope *>(
        mlt_properties_get_data(MLT_FILTER_PROPERTIES(filter), "envelope", nullptr));
    const int position = mlt_filter_get_position(filter, frame);
    *format = mlt_audio_f32le;
    const int error = mlt_frame_get_audio(frame, buffer, format, frequency, channels, samples);
    if (error || !*buffer || *format != mlt_audio_f32le)
        return error ? error : 1;
    if (fade.curve.isEmpty() && position >= std::max(fade.fadeIn, fade.incoming.frames)
        && position + 1 <= fade.length - std::max(fade.fadeOut, fade.outgoing.frames))
        return 0;
    auto *data = static_cast<float *>(*buffer);
    for (int i = 0; i < *samples; ++i) {
        const double t = position + double(i) / *samples;
        const double remaining = fade.length - t;
        const double edge = std::min({1., fade.fadeIn ? t / fade.fadeIn : 1.,
                                     fade.fadeOut ? remaining / fade.fadeOut : 1.});
        float gain = std::max(0., edge) * fade.incoming.at(t) * fade.outgoing.at(remaining);
        if (!fade.curve.isEmpty() && position >= 0 && position < fade.length)
            gain *= std::lerp(fade.curve[position], fade.curve[position + 1], float(i) / *samples);
        for (int c = 0; c < *channels; ++c)
            *data++ *= gain;
    }
    return 0;
}

void configureAudio(Mlt::Filter &filter, const Effect &effect)
{
    const auto &id = effect.id;
    const int amount = effect.amount;
    if (id == "bass" || id == "treble" || id == "presence") {
        filter.set("av.gain", amount);
        if (id == "presence") {
            filter.set("av.frequency", 3000);
            filter.set("av.width_type", "q");
            filter.set("av.width", 1.0);
        }
    } else if (id == "highpass" || id == "lowpass") {
        filter.set("av.frequency", amount);
    } else if (id == "gate") {
        filter.set("av.threshold", std::pow(10., amount / 20.));
    } else if (id == "compress") {
        filter.set("av.threshold", .1);
        filter.set("av.ratio", amount);
    } else if (id == "deess") {
        filter.set("av.i", amount / 100.);
        filter.set("av.m", .6);
    } else if (id == "echo") {
        filter.set("av.delays", "280");
        filter.set("av.decays", amount / 100.);
        filter.set("av.in_gain", 1.);
        filter.set("av.out_gain", .97 / (1 + amount / 100.));
    } else if (id == "slapback" || id == "room") {
        const double wet = amount / 100.;
        const bool room = id == "room";
        const auto decays = room ? QStringLiteral("%1|%2|%3").arg(.65 * wet).arg(.42 * wet).arg(.26 * wet)
                                 : QString::number(wet);
        filter.set("av.delays", room ? "31|53|79" : "92");
        filter.set("av.decays", decays.toLatin1().constData());
        filter.set("av.in_gain", 1.);
        filter.set("av.out_gain", .97 / (1. + wet * (room ? 1.33 : 1.)));
    } else if (id == "telephone") {
        filter.set("av.frequency", 1400);
        filter.set("av.width_type", "h");
        filter.set("av.width", 1800);
        filter.set("av.mix", amount / 100.);
    } else if (id == "flanger") {
        filter.set("av.width", amount);
    } else if (id == "phaser") {
        filter.set("av.decay", amount * .008);
    } else if (id == "frequencyShift") {
        filter.set("av.shift", amount);
    } else if (id == "crusher") {
        filter.set("av.bits", amount);
    } else if (id == "tremolo" || id == "vibrato") {
        filter.set("av.d", amount / 100.);
    }
}

}

void registerEffectServices()
{
    const auto repository = mlt_factory_repository();
    mlt_repository_register(repository, mlt_service_filter_type, fadeService,
        [](mlt_profile, mlt_service_type, const char *, const void *) -> void * {
            auto service = mlt_filter_new();
            if (service)
                service->process = [](mlt_filter filter, mlt_frame frame) {
                    mlt_frame_push_audio(frame, filter);
                    mlt_frame_push_audio(frame, reinterpret_cast<void *>(fadeSound));
                    return frame;
                };
            return service;
        });
    mlt_repository_register(repository, mlt_service_filter_type, graphicService,
        [](mlt_profile, mlt_service_type, const char *, const void *) -> void * {
            auto service = mlt_filter_new();
            if (service)
                service->process = [](mlt_filter filter, mlt_frame frame) {
                    mlt_frame_push_service(frame, filter);
                    mlt_frame_push_service_int(frame, mlt_filter_get_position(filter, frame));
                    mlt_frame_push_get_image(frame, graphicImage);
                    return frame;
                };
            return service;
        });
    mlt_repository_register(repository, mlt_service_filter_type, stackService,
        [](mlt_profile, mlt_service_type, const char *, const void *) -> void * {
            auto service = mlt_filter_new();
            if (service)
                service->process = [](mlt_filter filter, mlt_frame frame) {
                    mlt_frame_push_service(frame, filter);
                    mlt_frame_push_get_image(frame, filterImage);
                    return frame;
                };
            return service;
        });
    mlt_repository_register(repository, mlt_service_transition_type, transitionService,
        [](mlt_profile, mlt_service_type, const char *, const void *) -> void * {
            auto service = mlt_transition_new();
            if (service) {
                mlt_properties_set_int(MLT_TRANSITION_PROPERTIES(service), "_transition_type", 1);
                service->process = [](mlt_transition transition, mlt_frame a, mlt_frame b) {
                    // Capture time before the outer playlist changes the frame position.
                    mlt_frame_push_service(a, transition);
                    mlt_frame_push_service_int(a, mlt_transition_get_position(transition, a));
                    mlt_frame_push_frame(a, b);
                    mlt_frame_push_get_image(a, mixImage);
                    return a;
                };
            }
            return service;
        });
}

bool attachAudioFades(Mlt::Producer &source, Mlt::Profile &profile, const Clip &clip,
                      bool audioOnly, const Clip *next, const QVector<float> &curve)
{
    const auto ramp = [audioOnly](const Clip *incoming) -> SoundRamp {
        if (!audioOnly || !incoming || incoming->mixStyle == "dissolve")
            return {};
        return {incoming->crossfade, incoming->mixStyle};
    };
    const SoundEnvelope fade{clip.frames, std::min(clip.effects.audioIn(audioOnly), clip.frames),
                             std::min(clip.effects.audioOut(audioOnly), clip.frames),
                             ramp(&clip), ramp(next), curve};
    if (curve.isEmpty() && !fade.fadeIn && !fade.fadeOut && !fade.incoming.frames && !fade.outgoing.frames)
        return true;
    Mlt::Filter filter(profile, fadeService);
    if (!filter.is_valid())
        return false;
    filter.set_in_and_out(clip.in, clip.in + clip.frames - 1);
    filter.set("envelope", new SoundEnvelope(fade), 0,
               [](void *p) { delete static_cast<SoundEnvelope *>(p); });
    return source.attach(filter) == 0;
}

bool attachGraphic(Mlt::Producer &source, Mlt::Profile &profile, const Graphic &graphic)
{
    Mlt::Filter filter(profile, graphicService);
    if (!filter.is_valid())
        return false;
    filter.set_in_and_out(0, graphic.frames - 1);
    filter.set("graphic", new Graphic(graphic), 0, [](void *p) { delete static_cast<Graphic *>(p); });
    return source.attach(filter) == 0;
}

bool plantAdjustments(Mlt::Tractor &tractor, Mlt::Profile &profile,
                      const QVector<Adjustment> &layers, int duration)
{
    Mlt::Filter filter(profile, stackService);
    if (!filter.is_valid())
        return false;
    filter.set_in_and_out(0, std::max(0, duration - 1));
    filter.set("adjustments", new QVector<Adjustment>(layers), 0,
               [](void *data) { delete static_cast<QVector<Adjustment> *>(data); });
    tractor.plant_filter(filter, 0);
    return true;
}

bool attachStack(Mlt::Producer &source, Mlt::Profile &profile, const Clip &clip, QString &error)
{
    QVector<Effect> visuals;
    for (const auto &effect : clip.effects.stack) {
        if (!effect.enabled)
            continue;
        const auto *spec = effectSpec(effect.id);
        if (!spec) {
            error = QStringLiteral("Unknown clip effect.");
            return false;
        }
        if (!spec->audioService) {
            visuals.append(effect);
            continue;
        }
        Mlt::Filter audio(profile, spec->audioService);
        if (audio.is_valid()) {
            configureAudio(audio, effect);
            if (!source.attach(audio))
                continue;
        }
        error = QStringLiteral("Could not apply %1. Check the MLT FFmpeg filters.").arg(spec->name);
        return false;
    }
    const bool animated = clip.effects.transition > Transition::FadeThroughBlack && clip.frames > 1
        && (clip.effects.fadeIn || clip.effects.fadeOut);
    if (visuals.isEmpty() && !animated && clip.effects.grade == Grade{})
        return true;
    Mlt::Filter filter(profile, stackService);
    if (filter.is_valid()) {
        filter.set_in_and_out(clip.in, clip.in + clip.frames - 1);
        if (animated) {
            filter.set("fadeIn", std::min(clip.frames - 1, clip.effects.fadeIn));
            filter.set("fadeOut", std::min(clip.frames - 1, clip.effects.fadeOut));
            filter.set("fadeStyle", fadeStyle(clip.effects.transition).toLatin1().constData());
        }
        if (clip.effects.grade != Grade{})
            filter.set("grade", new Grade(clip.effects.grade), 0, [](void *p) { delete static_cast<Grade *>(p); });
        filter.set("stack", new QVector<Effect>(std::move(visuals)), 0,
                   [](void *p) { delete static_cast<QVector<Effect> *>(p); });
        if (!source.attach(filter))
            return true;
    }
    error = QStringLiteral("Could not apply the visual effects.");
    return false;
}

bool addVideoTransition(Mlt::Playlist &playlist, Mlt::Profile &profile, int index,
                        const QString &style, Easing easing)
{
    Mlt::Transition transition(profile, transitionService);
    if (!transition.is_valid())
        return false;
    transition.set("style", style.toLatin1().constData());
    transition.set("easing", int(easing));
    return playlist.mix_add(index, &transition) == 0;
}

}
