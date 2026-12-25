// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include <QMap>
#include <QString>
#include <QVector>
#include <span>

class QImage;
namespace Mlt { class Profile; class Producer; class Playlist; }

namespace cutkind {

struct Clip;
struct Graphic;
inline constexpr int maxEffects = 32;
inline constexpr int maxEffectKeys = 5000;

struct Effect {
    QString id;
    int amount;
    bool enabled = true;
    QMap<int, int> keys; // Source-frame positions, like framing keys.
    int amountAt(int frame) const;
    bool operator==(const Effect &) const = default;
};

struct EffectSpec {
    const char *id;
    const char *name;
    const char *group;
    int initial;
    int minimum = 0;
    int maximum = 100;
    const char *audioService = nullptr;
};

struct TransitionSpec {
    const char *id;
    const char *name;
    const char *group;
};

struct BlendSpec {
    const char *id;
    const char *name;
    int mode;
};

std::span<const EffectSpec> effectCatalog();
std::span<const TransitionSpec> transitionCatalog();
std::span<const TransitionSpec> audioTransitionCatalog();
std::span<const BlendSpec> blendCatalog();
const BlendSpec *blendSpec(const QString &id);
const EffectSpec *effectSpec(const QString &id);
const TransitionSpec *transitionSpec(const QString &id, bool audio = false);
bool validStack(const QVector<Effect> &stack, bool video, bool audio);

enum class Easing { Linear, Smooth, EaseIn, EaseOut };

void applyVisual(QImage &image, const Effect &effect, int frame, int frames);
QImage compositeTransition(const QImage &a, const QImage &b, const QString &style, double progress);
void registerEffectServices();
bool attachGraphic(Mlt::Producer &source, Mlt::Profile &profile, const Graphic &graphic);
bool attachStack(Mlt::Producer &source, Mlt::Profile &profile, const Clip &clip, QString &error);
bool attachAudioFades(Mlt::Producer &source, Mlt::Profile &profile, const Clip &clip,
                      bool audioOnly, const Clip *next, const QVector<float> &curve);
bool addVideoTransition(Mlt::Playlist &playlist, Mlt::Profile &profile, int index,
                        const QString &style, Easing easing);

}
