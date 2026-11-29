// SPDX-License-Identifier: GPL-3.0-or-later
#include "captions.h"
#include "engine.h"

#include <QApplication>
#include <QFile>
#include <QTemporaryDir>
#include <QTextStream>

using namespace cutkind;

int main(int argc, char **argv)
{
    QApplication app(argc, argv);
    QTemporaryDir folder;
    QString error;
    const auto check = [&](bool ok, const char *action) {
        if (!ok)
            QTextStream(stderr) << action << ": " << error << Qt::endl;
        return ok;
    };

    const auto srt = folder.filePath("import.srt");
    QFile input(srt);
    if (!input.open(QIODevice::WriteOnly))
        return 1;
    input.write("1\r\n00:00:00,500 --> 00:00:01,500\r\nA local caption.\r\n\r\n"
                "2\r\n00:00:01,500 --> 00:00:02,000\r\nSecond line.\r\n");
    input.close();
    QVector<Caption> cues;
    if (!check(readSrt(srt, cues, error), "Read SRT")
        || !check(cues.size() == 2 && cues[0].start == 15 && cues[0].end() == 45, "Frame conversion"))
        return 1;
    const auto roundtrip = folder.filePath("export.srt");
    QVector<Caption> exported;
    if (!check(writeSrt(roundtrip, cues, error) && readSrt(roundtrip, exported, error), "SRT roundtrip")
        || !check(exported.size() == 2 && exported[1].start == 45 && exported[1].end() == 60
                  && exported[1].text == "Second line.", "SRT contents"))
        return 1;

    const auto legacy = folder.filePath("legacy.cutkind");
    QFile v1(legacy);
    if (!v1.open(QIODevice::WriteOnly))
        return 1;
    v1.write(R"({"format":"cutkind","version":1,"fps":30,"vertical":true,"assets":[],"clips":[]})");
    v1.close();
    Project project;
    if (!check(Project::load(legacy, project, error) && project.captions.isEmpty(), "Version 1 compatibility"))
        return 1;
    QFile v2(legacy);
    if (!v2.open(QIODevice::WriteOnly))
        return 1;
    v2.write(R"({"format":"cutkind","version":2,"fps":30,"vertical":true,"assets":[],)"
             R"("clips":[{"id":"title","asset":-1,"track":3,"start":0,"in":0,"frames":60,"volume":100,"text":"Version 2 title"}],)"
             R"("captions":[{"id":"cue","start":15,"frames":30,"text":"Version 2 caption"}],"captionStyle":0,"showCaptions":true})");
    v2.close();
    Project oldCaptions;
    if (!check(Project::load(legacy, oldCaptions, error) && oldCaptions.captions.size() == 1
               && oldCaptions.clips.size() == 1 && oldCaptions.clips[0].effects == ClipEffects{},
               "Version 2 compatibility and neutral effects"))
        return 1;
    project.clips.append({newId(), -1, Track::Titles, 0, 0, 60, 100, "Unchanged title"});
    project.captions = cues;
    project.captionStyle = CaptionStyle::Punch;
    const auto file = folder.filePath("project.cutkind");
    Project reopened;
    if (!check(project.save(file, error) && Project::load(file, reopened, error), "Save and reopen captions")
        || !check(reopened.captions == cues && reopened.captionStyle == CaptionStyle::Punch, "Caption persistence")
        || !check(startEngine(error), "Start MLT"))
        return 1;
    Engine visible(reopened, true);
    reopened.showCaptions = false;
    Engine hidden(reopened, true);
    if (!check(visible.error().isEmpty() && hidden.error().isEmpty(), "Build overlay graph")
        || !check(!visible.seek(15).isNull() && visible.seek(15) != hidden.seek(15), "First frame of cue")
        || !check(visible.seek(14) == hidden.seek(14), "Frame before first cue")
        || !check(visible.seek(44) != visible.seek(45), "Adjacent cue boundary")
        || !check(visible.seek(15) != visible.seek(19), "Punch entrance animation"))
        return 1;
    return 0;
}
