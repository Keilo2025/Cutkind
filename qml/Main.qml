// SPDX-License-Identifier: GPL-3.0-or-later
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Dialogs as Native
import QtCore

ApplicationWindow {
    id: window
    objectName: "editorWindow"
    visible: true
    width: 1260
    height: 830
    minimumWidth: 950
    minimumHeight: 690
    title: editor.projectName + (editor.dirty ? " •" : "") + " — Cutkind"
    color: "#15121c"
    font.family: "Avenir Next"
    palette.window: "#211b2b"
    palette.base: "#1b1624"
    palette.button: "#302638"
    palette.buttonText: "#f6eaf6"
    palette.text: "#f6eaf6"
    palette.windowText: "#f6eaf6"
    palette.highlight: "#9c638e"
    palette.highlightedText: "#fff5fb"

    readonly property bool editingText: activeFocusItem instanceof TextInput || activeFocusItem instanceof TextEdit
    property bool captionsOpen: false
    property bool effectsOpen: false
    property int relinkIndex: -1
    property string pendingAction: ""
    property url pendingProjectUrl
    property bool pendingSave: false
    property bool allowClose: false
    readonly property bool fileCommandsAvailable: !editor.recoveryAvailable
                                                 && pendingAction === ""
                                                 && !replaceCaptionsDialog.visible
                                                 && !shortcutOverlay.visible
    readonly property bool hasProjectFile: editor.projectUrl.toString().length > 0
    property var selected: editor.selection
    property color ink: "#f5eaf5"
    property color muted: "#b8a9c1"
    property color rose: "#f0b4ca"
    property var dialogSelections: ({})

    component ShortcutEntry: Shortcut {
        required property string label
        property bool available: true
        property string displayKeys: nativeText
        enabled: available && !shortcutOverlay.visible
        readonly property string tooltip: qsTr("%1 (%2)").arg(label).arg(displayKeys)
    }

    // Menu actions and focused controls own their bindings. Their entries supply
    // the key and display text without registering a second window shortcut.
    readonly property list<ShortcutEntry> shortcutEntries: [
        ShortcutEntry { id: newProjectKey; label: qsTr("New project"); sequences: [StandardKey.New]; available: false },
        ShortcutEntry { id: openProjectKey; label: qsTr("Open project"); sequences: [StandardKey.Open]; available: false },
        ShortcutEntry { id: closeProjectKey; label: qsTr("Close project"); sequences: [StandardKey.Close]; available: false },
        ShortcutEntry { id: saveProjectKey; label: qsTr("Save project"); sequences: [StandardKey.Save]; available: false },
        ShortcutEntry { id: saveAsKey; label: qsTr("Save project as"); sequence: "Ctrl+Shift+S"; available: false },
        ShortcutEntry { id: importMediaKey; label: qsTr("Import media"); sequence: "Ctrl+I"; available: false },
        ShortcutEntry { id: exportVideoKey; label: qsTr("Export MP4"); sequence: "Ctrl+E"; available: false },
        ShortcutEntry {
            id: undoKey
            label: qsTr("Undo")
            sequences: [StandardKey.Undo]
            displayKeys: shortcutText.standardBindings(sequences[0])
            onActivated: editor.undo()
        },
        ShortcutEntry {
            id: redoKey
            label: qsTr("Redo")
            sequences: [StandardKey.Redo]
            displayKeys: shortcutText.standardBindings(sequences[0])
            onActivated: editor.redo()
        },
        ShortcutEntry {
            id: playKey
            label: qsTr("Play / Pause")
            sequence: "Space"
            available: !window.editingText
            onActivated: editor.togglePlayback()
        },
        ShortcutEntry {
            id: previousFrameKey
            label: qsTr("Previous frame")
            sequence: "Left"
            available: !window.editingText
            onActivated: timeline.stepFrame(-1)
        },
        ShortcutEntry {
            id: nextFrameKey
            label: qsTr("Next frame")
            sequence: "Right"
            available: !window.editingText
            onActivated: timeline.stepFrame(1)
        },
        ShortcutEntry {
            label: qsTr("Play in reverse")
            sequence: "J"
            available: !window.editingText
            autoRepeat: false
            onActivated: editor.togglePlayback(-1)
        },
        ShortcutEntry {
            label: qsTr("Pause playback")
            sequence: "K"
            available: !window.editingText
            autoRepeat: false
            onActivated: editor.togglePlayback(0)
        },
        ShortcutEntry {
            label: qsTr("Play forward")
            sequence: "L"
            available: !window.editingText
            autoRepeat: false
            onActivated: editor.togglePlayback(1)
        },
        ShortcutEntry {
            label: qsTr("Duplicate clip")
            sequence: "Ctrl+D"
            available: !window.editingText && !!window.selected.id
            onActivated: editor.duplicateClip()
        },
        ShortcutEntry {
            label: qsTr("Ripple delete clip")
            sequence: "Shift+Delete"
            available: !window.editingText && !!window.selected.id
            onActivated: editor.rippleDelete()
        },
        ShortcutEntry {
            label: qsTr("Trim clip start to playhead")
            sequence: "Q"
            available: !window.editingText && !!window.selected.id
            onActivated: editor.trimToPlayhead(true)
        },
        ShortcutEntry {
            label: qsTr("Trim clip end to playhead")
            sequence: "W"
            available: !window.editingText && !!window.selected.id
            onActivated: editor.trimToPlayhead(false)
        },
        ShortcutEntry { id: editCaptionKey; label: qsTr("Edit focused caption"); sequence: "Return"; available: false },
        ShortcutEntry {
            label: qsTr("Show keyboard shortcuts")
            // Some layouts report Shift alongside the question mark.
            sequences: ["?", "Shift+?"]
            available: !window.editingText
            autoRepeat: false
            onActivated: shortcutOverlay.open()
        },
        ShortcutEntry { id: dismissShortcutsKey; label: qsTr("Close keyboard shortcuts"); sequence: "Escape"; available: false }
    ]

    function timecode(frame) {
        const marks = [Math.floor(frame / 108000), Math.floor(frame / 1800) % 60,
                       Math.floor(frame / 30) % 60, frame % 30]
        return marks.map(part => String(part).padStart(2, "0")).join(":")
    }
    function selectFile(dialog) {
        if (dialogSelections[dialog.objectName])
            dialog.accepted()
        else
            dialog.open()
    }
    function save() {
        if (hasProjectFile)
            finishSave(editor.saveProject(editor.projectUrl))
        else
            saveAs()
    }
    function saveAs() {
        saveDialog.title = hasProjectFile ? "Save Project As" : "Save Project"
        saveDialog.selectedFile = editor.projectUrl
        selectFile(saveDialog)
    }
    function finishSave(saved) {
        if (!pendingSave)
            return
        if (saved)
            performProjectChange()
        else
            clearProjectChange()
    }
    function requestProjectChange(action, url) {
        if (pendingAction !== "")
            return
        pendingAction = action
        pendingProjectUrl = url || ""
        if (editor.dirty || (action === "quit" && editor.exporting))
            confirmProjectChange.open()
        else
            performProjectChange()
    }
    function clearProjectChange() {
        pendingAction = ""
        pendingProjectUrl = ""
        pendingSave = false
    }
    function performProjectChange() {
        const action = pendingAction
        const url = pendingProjectUrl
        clearProjectChange()
        if (action === "new" || action === "close")
            editor.newProject()
        else if (action === "open")
            editor.openProject(url)
        else if (action === "quit") {
            allowClose = true
            editor.cancelExport()
            editor.discardRecovery()
            close()
        }
    }
    function confirmCaptionReplacement(generate) {
        if (editor.captions.length > 0) {
            replaceCaptionsDialog.generate = generate
            replaceCaptionsDialog.open()
        } else {
            replaceCaptions(generate)
        }
    }
    function replaceCaptions(generate) {
        if (generate)
            editor.generateCaptions()
        else
            selectFile(srtOpen)
    }

    onClosing: close => {
        if (!allowClose && (editor.dirty || editor.exporting)) {
            close.accepted = false
            requestProjectChange("quit")
        }
    }
    Component.onCompleted: if (editor.recoveryAvailable) recoveryDialog.open()

    menuBar: MenuBar {
        Menu {
            objectName: "fileMenu"
            title: "&File"
            MenuItem {
                action: Action {
                    id: newProjectAction
                    objectName: "fileNew"
                    text: "&New Project"
                    shortcut: newProjectKey.sequences[0]
                    enabled: window.fileCommandsAvailable
                    onTriggered: window.requestProjectChange("new")
                }
            }
            MenuItem {
                action: Action {
                    id: openProjectAction
                    objectName: "fileOpen"
                    text: "&Open Project…"
                    shortcut: openProjectKey.sequences[0]
                    enabled: window.fileCommandsAvailable
                    onTriggered: window.selectFile(openDialog)
                }
            }
            Menu {
                id: recentMenu
                title: "Open &Recent"
                enabled: window.fileCommandsAvailable && editor.recentProjects.length > 0
                Instantiator {
                    model: editor.recentProjects
                    delegate: MenuItem {
                        id: recentProjectItem
                        required property var modelData
                        required property int index
                        action: Action {
                            objectName: "recentProject" + recentProjectItem.index
                            text: recentProjectItem.modelData.name.replace(/&/g, "&&")
                            onTriggered: window.requestProjectChange("open", recentProjectItem.modelData.url)
                        }
                    }
                    onObjectAdded: (index, item) => recentMenu.insertItem(index, item)
                    onObjectRemoved: (index, item) => recentMenu.removeItem(item)
                }
                MenuSeparator {}
                MenuItem { text: "Clear Menu"; onTriggered: editor.clearRecentProjects() }
            }
            MenuItem {
                action: Action {
                    objectName: "fileClose"
                    text: "&Close Project"
                    shortcut: closeProjectKey.sequences[0]
                    enabled: window.fileCommandsAvailable && (window.hasProjectFile || editor.dirty)
                    onTriggered: window.requestProjectChange("close")
                }
            }
            MenuSeparator {}
            MenuItem {
                action: Action {
                    id: saveProjectAction
                    objectName: "fileSave"
                    text: "&Save"
                    shortcut: saveProjectKey.sequences[0]
                    enabled: window.fileCommandsAvailable
                    onTriggered: window.save()
                }
            }
            MenuItem {
                action: Action {
                    objectName: "fileSaveAs"
                    text: "Save &As…"
                    shortcut: saveAsKey.sequence
                    enabled: window.fileCommandsAvailable
                    onTriggered: window.saveAs()
                }
            }
            MenuSeparator {}
            Menu {
                title: "&Import"
                MenuItem {
                    action: Action {
                        id: importMediaAction
                        text: "&Media…"
                        shortcut: importMediaKey.sequence
                        enabled: window.fileCommandsAvailable
                        onTriggered: window.selectFile(importDialog)
                    }
                }
                MenuItem {
                    action: Action {
                        id: importCaptionsAction
                        objectName: "fileImportCaptions"
                        text: "&Captions (SRT)…"
                        enabled: window.fileCommandsAvailable && !editor.captionBusy
                        onTriggered: window.confirmCaptionReplacement(false)
                    }
                }
            }
            Menu {
                title: "&Export"
                MenuItem {
                    action: Action {
                        id: exportVideoAction
                        objectName: "fileExportVideo"
                        text: "&Video (MP4)…"
                        shortcut: exportVideoKey.sequence
                        enabled: window.fileCommandsAvailable && editor.duration > 0
                                 && !editor.exporting && !editor.captionBusy
                        onTriggered: window.selectFile(exportDialog)
                    }
                }
                MenuItem {
                    action: Action {
                        id: exportCaptionsAction
                        objectName: "fileExportCaptions"
                        text: "&Captions (SRT)…"
                        enabled: window.fileCommandsAvailable && editor.captions.length > 0
                        onTriggered: window.selectFile(srtSave)
                    }
                }
            }
        }
    }

    Dialog {
        id: shortcutOverlay
        objectName: "shortcutOverlay"
        anchors.centerIn: parent
        width: Math.min(510, window.width - 48)
        height: Math.min(660, window.height - 48)
        title: qsTr("Keyboard shortcuts")
        modal: true
        focus: true
        closePolicy: Popup.CloseOnPressOutside
        standardButtons: Dialog.Close

        background: Rectangle {
            color: window.palette.window
            radius: 8
            border.color: "#584760"
        }
        contentItem: ScrollView {
            contentWidth: availableWidth
            clip: true
            ScrollBar.vertical.policy: ScrollBar.AsNeeded
            ColumnLayout {
                width: parent.width
                spacing: 0
                Repeater {
                    model: window.shortcutEntries
                    delegate: RowLayout {
                        required property ShortcutEntry modelData
                        Layout.fillWidth: true
                        Layout.preferredHeight: 24
                        spacing: 16
                        Label {
                            Layout.fillWidth: true
                            Layout.leftMargin: 8
                            text: modelData.label
                            color: window.ink
                            elide: Text.ElideRight
                        }
                        Label {
                            Layout.rightMargin: 12
                            text: modelData.displayKeys
                            color: window.rose
                            font.pixelSize: 14
                        }
                    }
                }
            }
            Shortcut {
                sequence: dismissShortcutsKey.sequence
                enabled: shortcutOverlay.visible
                onActivated: shortcutOverlay.close()
            }
        }
    }

    Native.FileDialog {
        id: importDialog
        objectName: "importDialog"
        title: "Import media"
        fileMode: Native.FileDialog.OpenFiles
        nameFilters: ["Media (*.mp4 *.mov *.m4v *.mkv *.webm *.avi *.mpg *.mpeg *.mts *.m2ts *.wav *.mp3 *.m4a *.aac *.flac *.ogg *.aiff *.jpg *.jpeg *.png *.webp *.bmp *.tiff *.tif)", "All files (*)"]
        onAccepted: editor.importMedia(window.dialogSelections[objectName] || selectedFiles)
    }
    Native.FileDialog {
        id: openDialog
        objectName: "openDialog"
        title: "Open Cutkind project"
        nameFilters: ["Cutkind projects (*.cutkind)"]
        onAccepted: window.requestProjectChange("open", window.dialogSelections[objectName] || selectedFile)
    }
    Native.FileDialog {
        id: saveDialog
        objectName: "saveDialog"
        title: "Save Cutkind project"
        fileMode: Native.FileDialog.SaveFile
        defaultSuffix: "cutkind"
        nameFilters: ["Cutkind projects (*.cutkind)"]
        onAccepted: window.finishSave(editor.saveProject(window.dialogSelections[objectName] || selectedFile))
        onRejected: if (window.pendingSave) window.clearProjectChange()
    }
    Native.FileDialog {
        id: exportDialog
        objectName: "exportDialog"
        title: "Export 1080p MP4"
        fileMode: Native.FileDialog.SaveFile
        defaultSuffix: "mp4"
        nameFilters: ["MP4 video (*.mp4)"]
        onAccepted: editor.exportVideo(window.dialogSelections[objectName] || selectedFile)
    }
    Native.FileDialog {
        id: srtOpen
        objectName: "srtOpen"
        title: "Import SRT captions"
        nameFilters: ["SubRip subtitles (*.srt)"]
        onAccepted: editor.importCaptions(window.dialogSelections[objectName] || selectedFile)
    }
    Native.FileDialog {
        id: srtSave
        objectName: "srtSave"
        title: "Export SRT captions"
        nameFilters: ["SubRip subtitles (*.srt)"]
        fileMode: Native.FileDialog.SaveFile
        defaultSuffix: "srt"
        onAccepted: editor.exportCaptions(window.dialogSelections[objectName] || selectedFile)
    }
    Native.FileDialog {
        id: relinkDialog
        objectName: "relinkDialog"
        title: "Find original media"
        onAccepted: editor.relink(window.relinkIndex, window.dialogSelections[objectName] || selectedFile)
    }

    Dialog {
        id: confirmProjectChange
        anchors.centerIn: parent
        readonly property bool quittingDuringExport: window.pendingAction === "quit" && editor.exporting
        title: editor.dirty ? "Save changes to " + editor.projectName + "?" : "Cancel export and quit?"
        modal: true
        closePolicy: Popup.CloseOnEscape
        onRejected: window.clearProjectChange()
        padding: 18
        ColumnLayout {
            spacing: 16
            Label {
                visible: editor.dirty || confirmProjectChange.quittingDuringExport
                text: confirmProjectChange.quittingDuringExport
                    ? "Quitting will cancel the current export."
                    : "Save your edits before leaving this project."
                color: window.ink
            }
            RowLayout {
                Layout.alignment: Qt.AlignRight
                CutButton {
                    objectName: "discardProjectChanges"
                    text: editor.dirty ? "Discard Changes" : "Quit"
                    onClicked: {
                        confirmProjectChange.close()
                        window.performProjectChange()
                    }
                }
                CutButton {
                    objectName: "cancelProjectChange"
                    text: "Cancel"
                    onClicked: confirmProjectChange.reject()
                }
                CutButton {
                    objectName: "saveBeforeProjectChange"
                    text: "Save"
                    primary: true
                    visible: editor.dirty
                    onClicked: {
                        confirmProjectChange.close()
                        window.pendingSave = true
                        window.save()
                    }
                }
            }
        }
    }
    Dialog {
        id: replaceCaptionsDialog
        property bool generate: false
        anchors.centerIn: parent
        title: "Replace existing captions?"
        modal: true
        standardButtons: Dialog.Ok | Dialog.Cancel
        onAccepted: window.replaceCaptions(generate)
    }
    Dialog {
        id: recoveryDialog
        anchors.centerIn: parent
        title: "Recover unsaved edits?"
        modal: true
        closePolicy: Popup.NoAutoClose
        padding: 20
        ColumnLayout {
            spacing: 16
            Label {
                text: "Cutkind found an autosave from your last session."
                color: window.ink
            }
            RowLayout {
                Layout.alignment: Qt.AlignRight
                CutButton { text: "Discard"; onClicked: { editor.discardRecovery(); recoveryDialog.close() } }
                CutButton { objectName: "recoverButton"; text: "Recover"; primary: true; onClicked: { editor.recover(); recoveryDialog.close() } }
            }
        }
    }

    component SectionLabel: Label {
        color: window.muted
        font.pixelSize: 10
        font.weight: Font.DemiBold
        font.letterSpacing: 1.4
    }
    component FrameField: SpinBox {
        editable: true
        Layout.fillWidth: true
        from: 0
        to: 1296000
        font.family: "Menlo"
        font.pixelSize: 11
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 1

        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 57
            color: "#241d2e"
            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 16
                anchors.rightMargin: 15
                spacing: 9

                Item {
                    Layout.preferredWidth: 25
                    Layout.preferredHeight: 24
                    Rectangle { x: 3; y: 2; width: 7; height: 20; radius: 2; rotation: 28; color: window.rose }
                    Rectangle { x: 12; y: 2; width: 7; height: 13; radius: 2; rotation: 28; color: "#bba8ee" }
                    Rectangle { x: 16; y: 16; width: 6; height: 6; radius: 2; color: "#81c8ae" }
                }
                Label {
                    text: "Cutkind"
                    color: window.ink
                    font.family: "Avenir Next"
                    font.pixelSize: 23
                    font.weight: Font.Bold
                }
                Rectangle { Layout.leftMargin: 5; width: 1; height: 22; color: "#584760" }
                Label {
                    Layout.leftMargin: 6
                    Layout.minimumWidth: 0
                    Layout.maximumWidth: 230
                    text: editor.projectName + (editor.dirty ? "  •" : "")
                    elide: Text.ElideRight
                    color: window.muted
                    font.pixelSize: 13
                }
                Item { Layout.fillWidth: true }
                CutButton { objectName: "newProject"; shortcutHint: newProjectKey.tooltip; text: "New"; quiet: true; action: newProjectAction }
                CutButton { objectName: "openProject"; shortcutHint: openProjectKey.tooltip; text: "Open"; quiet: true; action: openProjectAction }
                CutButton { objectName: "saveProject"; shortcutHint: saveProjectKey.tooltip; text: "Save"; quiet: true; action: saveProjectAction }
                Rectangle { width: 1; height: 22; color: "#584760" }
                CutButton { objectName: "undo"; shortcutHint: undoKey.tooltip; text: "Undo"; toolIcon: "undo"; quiet: true; enabled: editor.canUndo; onClicked: editor.undo() }
                CutButton { objectName: "redo"; shortcutHint: redoKey.tooltip; text: "Redo"; toolIcon: "redo"; quiet: true; enabled: editor.canRedo; onClicked: editor.redo() }
                CutButton {
                    objectName: "captionsPanel"
                    text: "Captions"
                    toolIcon: "captions"
                    selected: window.captionsOpen
                    onClicked: window.captionsOpen = !window.captionsOpen
                }
                CutButton {
                    objectName: "exportVideo"
                    text: "Export MP4"
                    primary: true
                    shortcutHint: exportVideoKey.tooltip
                    action: exportVideoAction
                }
            }
        }

        RowLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 1

            Rectangle {
                Layout.preferredWidth: 221
                Layout.fillHeight: true
                color: "#211b2b"
                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 13
                    spacing: 10
                    RowLayout {
                        Layout.fillWidth: true
                        Label { text: "Media"; color: window.ink; font.pixelSize: 16; font.weight: Font.DemiBold }
                        Item { Layout.fillWidth: true }
                        CutButton { objectName: "importMedia"; shortcutHint: importMediaKey.tooltip; text: "+ Import"; action: importMediaAction }
                    }
                    Label {
                        Layout.fillWidth: true
                        visible: !editor.media.length
                        text: qsTr("Drop video, audio, or images here, or choose Import.")
                        color: window.muted
                        wrapMode: Text.WordWrap
                        font.pixelSize: 13
                    }
                    ListView {
                        id: mediaList
                        objectName: "mediaList"
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        clip: true
                        spacing: 5
                        model: editor.media
                        ScrollBar.vertical: ScrollBar { }
                        delegate: Rectangle {
                            id: mediaCard
                            required property int index
                            required property var modelData
                            width: mediaList.width
                            height: 48
                            radius: 4
                            color: "#2b2336"
                            RowLayout {
                                anchors.fill: parent
                                anchors.margins: 5
                                spacing: 7
                                Rectangle {
                                    Layout.preferredWidth: 38
                                    Layout.fillHeight: true
                                    radius: 3
                                    clip: true
                                    color: modelData.kind === "Audio" ? "#24463e" : "#423152"
                                    Image {
                                        anchors.fill: parent
                                        source: modelData.thumbnail
                                        fillMode: Image.PreserveAspectCrop
                                    }
                                    Label {
                                        anchors.centerIn: parent
                                        visible: !modelData.thumbnail
                                        text: modelData.kind === "Audio" ? "♪" : modelData.kind === "Image" ? "◇" : "▷"
                                        color: window.rose
                                        font.pixelSize: 18
                                    }
                                }
                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 1
                                    Label {
                                        Layout.fillWidth: true
                                        color: window.ink
                                        text: modelData.name
                                        elide: Text.ElideRight
                                        font.pixelSize: 12
                                        font.weight: Font.DemiBold
                                    }
                                    Label {
                                        text: modelData.missing ? "Missing" : modelData.kind === "Image"
                                              ? "Image" : modelData.kind + "  ·  " + (modelData.frames / 30).toFixed(1) + " s"
                                        color: modelData.missing ? "#ff9d9d" : window.muted
                                        font.pixelSize: 10
                                    }
                                }
                                CutButton {
                                    id: mediaAction
                                    objectName: "assetAction" + index
                                    text: modelData.missing ? "Link" : "+"
                                    Accessible.name: (modelData.missing ? "Relink " : "Append ") + modelData.name
                                    onClicked: {
                                        if (modelData.missing) {
                                            window.relinkIndex = index
                                            window.selectFile(relinkDialog)
                                        } else {
                                            editor.appendAsset(index)
                                        }
                                    }
                                }
                            }
                            Item {
                                id: mediaDragPoint
                                readonly property int assetIndex: mediaCard.index
                                readonly property string assetName: mediaCard.modelData.name
                                Drag.keys: ["cutkind-media-asset"]
                                Drag.supportedActions: Qt.CopyAction
                                Drag.proposedAction: Qt.CopyAction
                            }
                            MouseArea {
                                id: assetDrag
                                objectName: "assetDrag" + mediaCard.index
                                anchors.left: parent.left
                                anchors.top: parent.top
                                anchors.bottom: parent.bottom
                                width: mediaCard.width - mediaAction.width - 8
                                enabled: window.fileCommandsAvailable && !mediaCard.modelData.missing
                                cursorShape: pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor
                                preventStealing: true
                                drag.target: mediaDragPoint
                                drag.smoothed: false
                                drag.onActiveChanged: {
                                    if (drag.active)
                                        mediaDragPoint.Drag.active = true
                                }
                                onPressed: mouse => {
                                    mediaDragPoint.x = mouse.x
                                    mediaDragPoint.y = mouse.y
                                }
                                onReleased: mouse => {
                                    if (!mediaDragPoint.Drag.active)
                                        return
                                    mediaDragPoint.x = mouse.x
                                    mediaDragPoint.y = mouse.y
                                    mediaDragPoint.Drag.drop()
                                }
                                onCanceled: mediaDragPoint.Drag.cancel()
                            }
                        }
                    }
                    Label {
                        visible: editor.media.length > 0
                        Layout.fillWidth: true
                        text: qsTr("Drag media to the timeline or use + to append.")
                        color: window.muted
                        wrapMode: Text.WordWrap
                        font.pixelSize: 11
                    }
                }
                Rectangle {
                    anchors.fill: parent
                    anchors.margins: 2
                    radius: 4
                    color: "transparent"
                    border.color: window.rose
                    border.width: 2
                    visible: mediaDropArea.enabled && mediaDropArea.containsDrag
                }
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.fillHeight: true
                color: "#15121c"
                ColumnLayout {
                    anchors.fill: parent
                    spacing: 0
                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 38
                        color: "#211b2b"
                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 13
                            anchors.rightMargin: 10
                            Label { text: "Preview"; color: window.ink; font.pixelSize: 13; font.weight: Font.DemiBold }
                            Item { Layout.fillWidth: true }
                            CutButton { objectName: "vertical"; text: "9:16"; selected: editor.vertical; onClicked: editor.setVertical(true) }
                            CutButton { objectName: "landscape"; text: "16:9"; selected: !editor.vertical; onClicked: editor.setVertical(false) }
                        }
                    }
                    Item {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        Rectangle {
                            id: canvas
                            property real aspect: editor.vertical ? 9 / 16 : 16 / 9
                            anchors.centerIn: parent
                            width: Math.max(0, Math.min(parent.width - 36, (parent.height - 28) * aspect))
                            height: width / aspect
                            color: "#20192a"
                            border.color: "#594460"
                            border.width: 1
                            clip: true
                            Image {
                                objectName: "monitorImage"
                                anchors.fill: parent
                                visible: editor.hasFrame
                                source: visible ? "image://cutkind/monitor/" + editor.frameRevision : ""
                                cache: false
                                fillMode: Image.PreserveAspectFit
                            }
                            Item {
                                anchors.fill: parent
                                visible: editor.duration === 0
                                Rectangle { anchors.centerIn: parent; width: parent.width * 0.78; height: parent.height * 0.78; color: "transparent"; border.color: "#4b3c55"; radius: 5 }
                                Rectangle {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    width: 1
                                    height: parent.height * 0.1
                                    y: parent.height * 0.11
                                    color: "#67506e"
                                }
                                Column {
                                    width: parent.width * 0.7
                                    anchors.centerIn: parent
                                    spacing: 6
                                    Label {
                                        width: parent.width
                                        text: editor.vertical ? "9:16" : "16:9"
                                        horizontalAlignment: Text.AlignHCenter
                                        color: window.rose
                                        font.family: "Baskerville"
                                        font.pixelSize: Math.min(49, canvas.height * 0.22)
                                    }
                                    Label {
                                        width: parent.width
                                        text: "Add a clip to preview"
                                        horizontalAlignment: Text.AlignHCenter
                                        wrapMode: Text.WordWrap
                                        color: window.muted
                                        font.pixelSize: 12
                                    }
                                }
                            }
                        }
                    }
                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 38
                        color: "#211b2b"
                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 11
                            anchors.rightMargin: 11
                            Label { text: window.timecode(editor.position); color: window.rose; font.family: "Menlo"; font.pixelSize: 12 }
                            Item { Layout.fillWidth: true }
                            CutButton { toolIcon: "previous"; shortcutHint: previousFrameKey.tooltip; Accessible.name: previousFrameKey.label; enabled: editor.position > 0; onClicked: timeline.stepFrame(-1) }
                            CutButton { objectName: "play"; shortcutHint: playKey.tooltip; text: editor.playing ? "Pause" : "Play"; toolIcon: editor.playing ? "pause" : "play"; enabled: editor.duration > 0; onClicked: editor.togglePlayback() }
                            CutButton { toolIcon: "next"; shortcutHint: nextFrameKey.tooltip; Accessible.name: nextFrameKey.label; enabled: editor.position + 1 < editor.duration; onClicked: timeline.stepFrame(1) }
                            Item { Layout.fillWidth: true }
                            Label { text: window.timecode(editor.duration); color: window.muted; font.family: "Menlo"; font.pixelSize: 12 }
                        }
                    }
                }
            }

            CaptionPanel {
                id: captionsPanel
                host: window
                editCaptionSequence: editCaptionKey.sequence
                importAction: importCaptionsAction
                exportAction: exportCaptionsAction
                visible: window.captionsOpen
                Layout.preferredWidth: 280
                Layout.fillHeight: true
            }

            Rectangle {
                visible: !window.captionsOpen
                Layout.preferredWidth: 258
                Layout.fillHeight: true
                color: "#211b2b"
                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 13
                    spacing: 7

                    Label { text: "Inspector"; color: window.ink; font.pixelSize: 16; font.weight: Font.DemiBold }
                    RowLayout {
                        visible: !!window.selected.id
                        Layout.fillWidth: true
                        CutButton {
                            text: qsTr("Clip")
                            selected: !window.effectsOpen
                            Layout.fillWidth: true
                            onClicked: window.effectsOpen = false
                        }
                        CutButton {
                            objectName: "effectsTab"
                            text: qsTr("Effects")
                            toolIcon: "effects"
                            selected: window.effectsOpen
                            Layout.fillWidth: true
                            onClicked: window.effectsOpen = true
                        }
                    }
                    Label {
                        Layout.fillWidth: true
                        text: "Select a clip to adjust it."
                        color: window.muted
                        visible: !window.selected.id
                        font.pixelSize: 13
                    }
                    ScrollView {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        visible: !!window.selected.id && !window.effectsOpen
                        contentWidth: availableWidth
                        clip: true
                        ColumnLayout {
                            width: parent.width
                            spacing: 7
                            SectionLabel { text: (window.selected.kind || "").toUpperCase() }
                            Label {
                                Layout.fillWidth: true
                                text: window.selected.name || ""
                                color: window.ink
                                font.pixelSize: 13
                                font.weight: Font.DemiBold
                                elide: Text.ElideRight
                            }
                            GridLayout {
                                columns: 2
                                columnSpacing: 8
                                rowSpacing: 4
                                Layout.fillWidth: true
                                Label { text: "Start (fr)"; color: window.muted }
                                FrameField { id: startField; objectName: "startField"; Accessible.name: "Timeline start in frames" }
                                Label { text: window.selected.speed === 100 ? qsTr("Source in") : qsTr("Playback in"); color: window.muted }
                                FrameField { id: sourceField; objectName: "sourceField"; Accessible.name: window.selected.speed === 100 ? qsTr("Source in frame") : qsTr("Retimed in frame") }
                                Label { text: "Length (fr)"; color: window.muted }
                                FrameField { id: lengthField; objectName: "lengthField"; from: 1; Accessible.name: "Clip length in frames" }
                                Label { text: "Volume %"; color: window.muted; visible: volumeField.visible }
                                FrameField {
                                    id: volumeField
                                    objectName: "volumeField"
                                    to: 200
                                    visible: window.selected.kind === "Video" || window.selected.kind === "Audio"
                                    Accessible.name: "Clip volume percentage"
                                }
                            }
                            TextArea {
                                id: titleField
                                objectName: "titleField"
                                Layout.fillWidth: true
                                Layout.preferredHeight: 46
                                visible: window.selected.kind === "Title"
                                wrapMode: TextEdit.Wrap
                                Accessible.name: "Title text"
                                background: Rectangle { color: "#191421"; border.color: "#5d4766"; radius: 3 }
                            }
                            CutButton {
                                objectName: "applyClip"
                                text: "Apply"
                                Layout.alignment: Qt.AlignRight
                                onClicked: {
                                    forceActiveFocus()
                                    editor.editSelection(startField.value, sourceField.value, lengthField.value,
                                                         window.selected.track, volumeField.value, titleField.text)
                                }
                            }
                        }
                    }
                    ScrollView {
                        objectName: "effectsScroll"
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        visible: !!window.selected.id && window.effectsOpen
                        contentWidth: availableWidth
                        clip: true
                        ClipEffects {
                            width: parent.width
                            selectedClip: window.selected
                            muted: window.muted
                        }
                    }
                    Item { Layout.fillHeight: true; visible: !window.selected.id }
                }
            }
        }

        Timeline {
            id: timeline
            Layout.fillWidth: true
            Layout.preferredHeight: editor.captions.length ? 291 : 248
            onAddTitle: {
                window.captionsOpen = false
                editor.addTitle()
            }
            onCaptionSelected: id => {
                window.captionsOpen = true
                captionsPanel.selectCue(id, true)
            }
            onClipSelected: window.captionsOpen = false
        }

        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 32
            color: "#241d2e"
            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 12
                anchors.rightMargin: 8
                spacing: 9
                Label {
                    Layout.fillWidth: true
                    text: editor.status || (editor.vertical ? "1080 × 1920" : "1920 × 1080") + "  ·  30 fps"
                    color: window.muted
                    elide: Text.ElideRight
                    font.pixelSize: 11
                }
                ProgressBar { visible: editor.exporting; from: 0; to: 100; value: editor.progress; Layout.preferredWidth: 100 }
                Label { visible: editor.exporting; text: editor.progress + "%"; color: window.ink; font.pixelSize: 11 }
                CutButton { objectName: "cancelExport"; visible: editor.exporting; text: "Cancel export"; implicitHeight: 25; onClicked: editor.cancelExport() }
            }
        }
    }

    DropArea {
        id: mediaDropArea
        objectName: "mediaDropArea"
        anchors.fill: parent
        keys: ["text/uri-list"]
        enabled: window.fileCommandsAvailable

        function localFiles(event) {
            return event.hasUrls ? event.urls.filter(url => url.toString().startsWith("file:")) : []
        }

        onEntered: drag => {
            if ((drag.supportedActions & Qt.CopyAction) && localFiles(drag).length > 0)
                drag.accept(Qt.CopyAction)
            else
                drag.accepted = false
        }
        onPositionChanged: drag => drag.accept(Qt.CopyAction)
        onDropped: drop => {
            const urls = localFiles(drop)
            if (!enabled || !(drop.supportedActions & Qt.CopyAction) || !urls.length) {
                drop.accepted = false
                return
            }
            drop.accept(Qt.CopyAction)
            editor.importMedia(urls)
        }
    }

    Connections {
        target: editor
        function onSelectionChanged() {
            const clip = editor.selection
            startField.value = clip.start || 0
            sourceField.value = clip.in || 0
            lengthField.value = clip.frames || 1
            volumeField.value = clip.volume === undefined ? 100 : clip.volume
            titleField.text = clip.text || ""
        }
    }
}
