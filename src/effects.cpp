// SPDX-License-Identifier: GPL-3.0-or-later
#include "effects.h"
#include "grade.h"

#include <QPainter>
#include <algorithm>
#include <cmath>

namespace cutkind {

std::span<const GradeControl> gradeCatalog()
{
    static constexpr GradeControl controls[] = {
        {"ev", "Exposure", &Grade::ev, -30, 30},
        {"temperature", "Temperature", &Grade::temperature, -100, 100},
        {"tint", "Tint", &Grade::tint, -100, 100},
        {"intensity", "LUT mix", &Grade::intensity, 0, 100},
        {"target", "Tonal range", &Grade::target, 0, 3}, // All, Shadows, Midtones, Highlights
        {"mask", "Mask", &Grade::mask, 0, 2}, // None, Ellipse, Rectangle
        {"centerX", "Center X", &Grade::centerX, 0, 100},
        {"centerY", "Center Y", &Grade::centerY, 0, 100},
        {"width", "Width", &Grade::width, 1, 100},
        {"height", "Height", &Grade::height, 1, 100},
        {"feather", "Feather", &Grade::feather, 0, 100}
    };
    return controls;
}

int Effect::amountAt(int frame) const
{
    if (keys.isEmpty())
        return amount;
    auto right = keys.upperBound(frame);
    if (right == keys.cbegin())
        return right.value();
    const auto left = std::prev(right);
    if (right == keys.cend())
        return left.value();
    const double t = double(frame - left.key()) / (right.key() - left.key());
    return qRound(std::lerp(double(left.value()), double(right.value()), t));
}

// Only stable IDs are stored in project files. Never pass file-supplied service
// names or filter expressions to MLT.
std::span<const EffectSpec> effectCatalog()
{
    static constexpr EffectSpec catalog[] = {
        {"exposure", "Exposure", "Color", 20, -100},
        {"gamma", "Gamma", "Color", 25, -100},
        {"shadows", "Shadows", "Color", 40, -100},
        {"highlights", "Highlights", "Color", -40, -100},
        {"warmth", "Temperature", "Color", 40, -100},
        {"tint", "Tint", "Color", 30, -100},
        {"vibrance", "Vibrance", "Color", 60, -100},
        {"hue", "Hue shift", "Color", 45, -180, 180},
        {"mono", "Black & white", "Looks", 100},
        {"sepia", "Sepia", "Looks", 85},
        {"teal", "Teal & orange", "Looks", 80},
        {"film", "Faded film", "Looks", 80},
        {"noir", "Film noir", "Looks", 100},
        {"bleach", "Bleach bypass", "Looks", 80},
        {"duotone", "Duotone", "Looks", 100},
        {"invert", "Negative", "Looks", 100},
        {"blur", "Blur", "Detail", 45},
        {"sharpen", "Sharpen", "Detail", 50},
        {"glow", "Glow", "Detail", 60},
        {"soft", "Soft focus", "Detail", 60},
        {"tiltShift", "Tilt shift", "Detail", 60},
        {"pixelate", "Mosaic", "Detail", 55},
        {"vignette", "Vignette", "Texture", 65},
        {"grain", "Film grain", "Texture", 45},
        {"scanlines", "Scan lines", "Texture", 45},
        {"rgb", "RGB split", "Texture", 45},
        {"glitch", "Glitch", "Texture", 60},
        {"poster", "Posterize", "Texture", 70},
        {"threshold", "Threshold", "Texture", 50},
        {"edges", "Edge detect", "Texture", 100},
        {"sketch", "Pencil sketch", "Texture", 85},
        {"opacity", "Opacity", "Composite", 65},
        {"green", "Green screen", "Composite", 55},
        {"blue", "Blue screen", "Composite", 55},
        {"luma", "Luma key", "Composite", 30},
        {"letterbox", "Letterbox", "Composite", 45},
        {"circleMask", "Circle mask", "Masks", 80},
        {"ovalMask", "Soft oval mask", "Masks", 85},
        {"cropX", "Crop sides", "Masks", 30},
        {"cropY", "Crop top & bottom", "Masks", 30},
        {"flipX", "Flip horizontal", "Transform", 100, 100},
        {"flipY", "Flip vertical", "Transform", 100, 100},
        {"mirror", "Mirror", "Transform", 100, 100},
        {"rotate", "Rotate", "Transform", 90, -180, 180},
        {"zoomIn", "Slow zoom in", "Motion", 40},
        {"zoomOut", "Slow zoom out", "Motion", 40},
        {"panLeft", "Pan left", "Motion", 40},
        {"panRight", "Pan right", "Motion", 40},
        {"shake", "Camera shake", "Motion", 40},
        {"pulse", "Pulse", "Motion", 45},
        {"bass", "Bass", "Audio EQ", 5, -15, 15, "avfilter.bass"},
        {"treble", "Treble", "Audio EQ", 5, -15, 15, "avfilter.treble"},
        {"presence", "Voice presence", "Audio EQ", 4, -12, 12, "avfilter.equalizer"},
        {"highpass", "High-pass filter", "Audio EQ", 100, 20, 1000, "avfilter.highpass"},
        {"lowpass", "Low-pass filter", "Audio EQ", 3500, 200, 16000, "avfilter.lowpass"},
        {"gate", "Noise gate", "Audio", -40, -70, -10, "avfilter.agate"},
        {"compress", "Compressor", "Audio", 4, 1, 20, "avfilter.acompressor"},
        {"deess", "De-esser", "Audio", 50, 0, 100, "avfilter.deesser"},
        {"echo", "Echo", "Audio", 35, 1, 90, "avfilter.aecho"},
        {"tremolo", "Tremolo", "Audio", 50, 1, 100, "avfilter.tremolo"},
        {"vibrato", "Vibrato", "Audio", 35, 1, 100, "avfilter.vibrato"},
        {"crusher", "Bit crusher", "Audio", 6, 1, 16, "avfilter.acrusher"},
        {"slapback", "Slapback", "Sound FX", 50, 1, 100, "avfilter.aecho"},
        {"room", "Room", "Sound FX", 50, 1, 100, "avfilter.aecho"},
        {"telephone", "Telephone", "Sound FX", 90, 1, 100, "avfilter.bandpass"},
        {"flanger", "Flanger", "Sound FX", 65, 1, 100, "avfilter.flanger"},
        {"phaser", "Phaser", "Sound FX", 50, 1, 100, "avfilter.aphaser"},
        {"frequencyShift", "Frequency shift", "Sound FX", 120, -500, 500, "avfilter.afreqshift"},
    };
    return catalog;
}

std::span<const TransitionSpec> transitionCatalog()
{
    static constexpr TransitionSpec catalog[] = {
        {"dissolve", "Cross dissolve", "Dissolve"},
        {"black", "Dip to black", "Dissolve"},
        {"white", "Dip to white", "Dissolve"},
        {"flash", "Flash", "Dissolve"},
        {"blur", "Blur dissolve", "Dissolve"},
        {"mosaic", "Mosaic dissolve", "Dissolve"},
        {"dither", "Film dissolve", "Dissolve"},
        {"luma", "Luma dissolve", "Dissolve"},
        {"wipeLeft", "Wipe left", "Wipe"},
        {"wipeRight", "Wipe right", "Wipe"},
        {"wipeUp", "Wipe up", "Wipe"},
        {"wipeDown", "Wipe down", "Wipe"},
        {"diagonal", "Diagonal wipe", "Wipe"},
        {"diagonalBack", "Reverse diagonal", "Wipe"},
        {"clock", "Clock wipe", "Wipe"},
        {"blinds", "Venetian blinds", "Wipe"},
        {"checker", "Checkerboard", "Wipe"},
        {"splitX", "Split horizontal", "Wipe"},
        {"splitY", "Split vertical", "Wipe"},
        {"circle", "Iris open", "Iris"},
        {"circleClose", "Iris close", "Iris"},
        {"diamond", "Diamond", "Iris"},
        {"box", "Box", "Iris"},
        {"pushLeft", "Push left", "Push"},
        {"pushRight", "Push right", "Push"},
        {"pushUp", "Push up", "Push"},
        {"pushDown", "Push down", "Push"},
        {"slideLeft", "Slide left", "Slide"},
        {"slideRight", "Slide right", "Slide"},
        {"slideUp", "Slide up", "Slide"},
        {"slideDown", "Slide down", "Slide"},
        {"zoomIn", "Zoom in", "Motion"},
        {"zoomOut", "Zoom out", "Motion"},
        {"spin", "Spin", "Motion"},
        {"whip", "Whip pan", "Motion"},
        {"glitch", "Glitch", "Motion"},
    };
    return catalog;
}

std::span<const TransitionSpec> audioTransitionCatalog()
{
    static constexpr TransitionSpec catalog[] = {
        {"dissolve", "Linear", "Audio"},
        {"equalPower", "Equal power", "Audio"},
        {"smooth", "Smooth", "Audio"},
        {"dip", "Dip to silence", "Audio"},
    };
    return catalog;
}

std::span<const BlendSpec> blendCatalog()
{
    static constexpr BlendSpec catalog[] = {
        {"normal", "Normal", QPainter::CompositionMode_SourceOver},
        {"add", "Add", QPainter::CompositionMode_Plus},
        {"multiply", "Multiply", QPainter::CompositionMode_Multiply},
        {"screen", "Screen", QPainter::CompositionMode_Screen},
        {"overlay", "Overlay", QPainter::CompositionMode_Overlay},
        {"darken", "Darken", QPainter::CompositionMode_Darken},
        {"lighten", "Lighten", QPainter::CompositionMode_Lighten},
        {"dodge", "Color dodge", QPainter::CompositionMode_ColorDodge},
        {"burn", "Color burn", QPainter::CompositionMode_ColorBurn},
        {"hardLight", "Hard light", QPainter::CompositionMode_HardLight},
        {"softLight", "Soft light", QPainter::CompositionMode_SoftLight},
        {"difference", "Difference", QPainter::CompositionMode_Difference},
        {"exclusion", "Exclusion", QPainter::CompositionMode_Exclusion},
    };
    return catalog;
}

const BlendSpec *blendSpec(const QString &id)
{
    for (const auto &spec : blendCatalog())
        if (spec.id == id)
            return &spec;
    return nullptr;
}

const EffectSpec *effectSpec(const QString &id)
{
    for (const auto &spec : effectCatalog())
        if (spec.id == id)
            return &spec;
    return nullptr;
}

const TransitionSpec *transitionSpec(const QString &id, bool audio)
{
    for (const auto &spec : audio ? audioTransitionCatalog() : transitionCatalog())
        if (spec.id == id)
            return &spec;
    return nullptr;
}

bool validStack(const QVector<Effect> &stack, bool video, bool audio)
{
    return stack.size() <= maxEffects && std::ranges::all_of(stack, [=](const Effect &effect) {
        const auto *spec = effectSpec(effect.id);
        if (!spec || !(spec->audioService ? audio : video))
            return false;
        const auto valid = [&](int value) { return value >= spec->minimum && value <= spec->maximum; };
        return valid(effect.amount) && effect.keys.size() <= maxEffectKeys
            && (effect.keys.isEmpty() || (!spec->audioService && spec->minimum != spec->maximum
                && std::ranges::all_of(effect.keys, valid)));
    });
}

}
