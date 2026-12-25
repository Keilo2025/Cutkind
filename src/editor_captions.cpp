// SPDX-License-Identifier: GPL-3.0-or-later
#include "editor.h"

#include <QCoreApplication>
#include <QDir>
#include <QFileInfo>
#include <QProcess>
#include <QSettings>
#include <QStandardPaths>
#include <QTemporaryDir>
#include <algorithm>

namespace cutkind {
namespace {

bool isReadableFile(const QString &path)
{
    const QFileInfo info(path);
    return info.isFile() && info.isReadable();
}

QString findWhisper()
{
    const auto override = qEnvironmentVariable("CUTKIND_WHISPER_CLI");
    if (!override.isEmpty()) {
        const QFileInfo program(override);
        return program.isFile() && program.isExecutable() ? program.absoluteFilePath() : QString{};
    }
#ifdef Q_OS_MACOS
    // Finder launches the app without the user's shell environment.
    const QDir helpers(QCoreApplication::applicationDirPath() + "/../Helpers");
    const auto bundled = QStandardPaths::findExecutable("whisper-cli", {helpers.absolutePath()});
    if (!bundled.isEmpty())
        return bundled;
#endif
    return QStandardPaths::findExecutable("whisper-cli");
}

QString defaultSpeechModel()
{
    QStringList candidates{qEnvironmentVariable("CUTKIND_WHISPER_MODEL"),
        QSettings().value("captions/localModel").toString()};
#ifdef Q_OS_MACOS
    candidates << QCoreApplication::applicationDirPath() + "/../Resources/whisper/ggml-base.en-q5_1.bin";
#endif
    for (const auto &path : candidates) {
        if (isReadableFile(path))
            return QFileInfo(path).absoluteFilePath();
    }
    return {};
}

bool runWhisper(const QString &program, const QString &model, const QString &audio,
                const QString &output, const std::atomic_bool &cancel, QString &error)
{
    if (cancel)
        return false;
    QProcess whisper;
    whisper.setProcessChannelMode(QProcess::MergedChannels);
    whisper.start(program, {"-ng", "-m", model, "-f", audio, "-l", "auto", "-ml", "42",
                            "-sow", "-osrt", "-of", output, "-np"});
    if (!whisper.waitForStarted(4000)) {
        error = QStringLiteral("Could not start whisper.cpp. %1").arg(whisper.errorString());
        return false;
    }
    QByteArray log;
    while (!whisper.waitForFinished(100)) {
        log = (log + whisper.readAll()).right(2048);
        if (cancel) {
            whisper.kill();
            whisper.waitForFinished();
            return false;
        }
    }
    log = (log + whisper.readAll()).right(2048);
    if (whisper.exitStatus() != QProcess::NormalExit || whisper.exitCode() != 0) {
        error = QStringLiteral("whisper.cpp could not transcribe the audio. %1")
                    .arg(QString::fromLocal8Bit(log).simplified());
        return false;
    }
    return true;
}

QString subtitleDestination(const QUrl &url)
{
    auto path = url.toLocalFile();
    if (!path.isEmpty() && !path.endsWith(".srt", Qt::CaseInsensitive))
        path += ".srt";
    return path;
}

}

QVariantList Editor::captions() const
{
    QVariantList result;
    for (const auto &cue : project_.captions) {
        result.append(QVariantMap{{"id", cue.id}, {"start", cue.start},
                                   {"end", cue.end()}, {"text", cue.text}});
    }
    return result;
}

bool Editor::whisperAvailable() const
{
    return !findWhisper().isEmpty();
}

QString Editor::speechModelName() const
{
    return QFileInfo(speechModel_.isEmpty() ? defaultSpeechModel() : speechModel_).fileName();
}

void Editor::setSpeechModel(const QUrl &url)
{
    const auto path = url.toLocalFile();
    if (!isReadableFile(path)) {
        setStatus(QStringLiteral("Select a readable local whisper.cpp model file."));
        return;
    }
    speechModel_ = path;
    QSettings().setValue("captions/localModel", path);
    setStatus(QStringLiteral("Using local model %1.").arg(QFileInfo(path).fileName()));
    emit captionJobChanged();
}

void Editor::generateCaptions()
{
    if (exporting_ || captionBusy_ || !duration())
        return;
    const auto program = findWhisper();
    if (program.isEmpty()) {
        setStatus(QStringLiteral("Whisper is missing. Run scripts/setup-captions.sh and rebuild Cutkind."));
        return;
    }
    const auto model = speechModel_.isEmpty() ? defaultSpeechModel() : speechModel_;
    if (!isReadableFile(model)) {
        setStatus(QStringLiteral("Choose a local whisper.cpp model in the Captions panel."));
        return;
    }

    cancel_ = false;
    captionBusy_ = true;
    emit captionJobChanged();
    setStatus(QStringLiteral("Preparing timeline audio…"));
    worker_ = std::jthread([this, project = project_, revision = projectRevision_, program, model]() mutable {
        QString error;
        QVector<Caption> result;
        QTemporaryDir workspace;
        if (!workspace.isValid()) {
            error = QStringLiteral("Could not create temporary storage for transcription.");
        } else {
            const auto audio = workspace.filePath("timeline.wav");
            const auto output = workspace.filePath("captions");
            project.showCaptions = false;
            Engine engine(project, true);
            if (engine.exportSpeechWav(audio, cancel_, error) && !cancel_) {
                QMetaObject::invokeMethod(this, [this] {
                    if (!cancel_)
                        setStatus(QStringLiteral("Transcribing on this Mac…"));
                }, Qt::QueuedConnection);
                if (runWhisper(program, model, audio, output, cancel_, error) && !cancel_
                    && readSrt(output + ".srt", result, error)) {
                    const int lastFrame = project.duration();
                    result.removeIf([lastFrame](const Caption &cue) { return cue.start >= lastFrame; });
                    for (auto &cue : result)
                        cue.frames = std::min(cue.frames, lastFrame - cue.start);
                } else {
                    result.clear();
                }
            }
        }
        QMetaObject::invokeMethod(this, [this, revision, result = std::move(result), error]() mutable {
            captionBusy_ = false;
            if (cancel_) {
                setStatus(QStringLiteral("Caption generation canceled."));
            } else if (revision != projectRevision_) {
                setStatus(QStringLiteral("The project changed. Generate captions again for the current edit."));
            } else if (!error.isEmpty()) {
                setStatus(error);
            } else if (result.isEmpty()) {
                setStatus(QStringLiteral("No speech was found in the timeline audio."));
            } else {
                const auto count = result.size();
                if (replaceCaptions(std::move(result), true))
                    setStatus(QStringLiteral("Generated %1 captions on this Mac.").arg(count));
            }
            emit captionJobChanged();
        }, Qt::QueuedConnection);
    });
}

void Editor::cancelCaptionJob()
{
    if (captionBusy_)
        cancel_ = true;
}

bool Editor::replaceCaptions(QVector<Caption> captions, bool show)
{
    QString error;
    if (!validateCaptions(captions, error)) {
        setStatus(error);
        return false;
    }
    auto next = project_;
    next.captions = std::move(captions);
    next.showCaptions = show;
    commit(std::move(next));
    return true;
}

void Editor::importCaptions(const QUrl &url)
{
    QVector<Caption> cues;
    QString error;
    if (!readSrt(url.toLocalFile(), cues, error) || cues.isEmpty()) {
        setStatus(error.isEmpty() ? QStringLiteral("This SRT file contains no captions.") : error);
        return;
    }
    if (replaceCaptions(std::move(cues), true))
        setStatus(QStringLiteral("Imported %1 captions.").arg(project_.captions.size()));
}

void Editor::exportCaptions(const QUrl &url)
{
    if (project_.captions.isEmpty())
        return;
    const auto path = subtitleDestination(url);
    if (path.isEmpty())
        return;

    QString error;
    if (writeSrt(path, project_.captions, error))
        reportSavedFile(path);
    else
        setStatus(QStringLiteral("Could not save subtitles. %1").arg(error));
}

QString Editor::addCaption()
{
    const int start = position_;
    if (start >= duration()) {
        setStatus(QStringLiteral("Add media to the timeline before creating a caption."));
        return {};
    }
    int end = std::min(start + fps * 2, duration());
    for (const auto &cue : project_.captions) {
        if (cue.start <= start && start < cue.end()) {
            setStatus(QStringLiteral("Move the playhead outside existing captions."));
            return {};
        }
        if (cue.start > start) {
            end = std::min(end, cue.start);
            break;
        }
    }
    const auto id = newId();
    auto cues = project_.captions;
    cues.append({id, start, end - start, QStringLiteral("New caption")});
    return replaceCaptions(std::move(cues), true) ? id : QString{};
}

bool Editor::editCaption(const QString &id, int start, int end, const QString &text)
{
    auto cues = project_.captions;
    const auto it = std::ranges::find(cues, id, &Caption::id);
    if (it == cues.end() || start < 0 || end <= start || end > maxFrames) {
        setStatus(QStringLiteral("Set an end frame after the start frame."));
        return false;
    }
    const Caption edited{id, start, end - start, text.trimmed()};
    if (edited == *it)
        return true;
    *it = edited;
    return replaceCaptions(std::move(cues), project_.showCaptions);
}

void Editor::removeCaption(const QString &id)
{
    auto cues = project_.captions;
    if (cues.removeIf([&](const Caption &cue) { return cue.id == id; }))
        replaceCaptions(std::move(cues), project_.showCaptions);
}

void Editor::setCaptionStyle(int style)
{
    if (style < 0 || style > int(CaptionStyle::Punch) || style == captionStyle())
        return;
    auto next = project_;
    next.captionStyle = CaptionStyle(style);
    commit(std::move(next));
}

void Editor::setCaptionFormat(const QVariantMap &fields)
{
    auto next = project_;
    if (!next.captionFormat.read(QJsonObject::fromVariantMap(fields))) {
        setStatus(QStringLiteral("Check the caption format and colors."));
        return;
    }
    if (next.captionFormat != project_.captionFormat)
        commit(std::move(next));
}

void Editor::setCaptionsVisible(bool visible)
{
    if (visible == captionsVisible())
        return;
    auto next = project_;
    next.showCaptions = visible;
    commit(std::move(next));
}

}
