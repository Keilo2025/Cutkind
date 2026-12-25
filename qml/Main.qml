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
    // The built-in text editing menus inherit the window palette and keep
    // light text even on hover and press. Give them dark selection fills.
    palette.light: "#785478"
    palette.midlight: "#6b486c"
    palette.highlight: "#9c638e"
    palette.highlightedText: "#fff5fb"

    MixerDialog { id: mixerDialog; objectName: "mixerDialog" }
    readonly property bool editingText: activeFocusItem instanceof TextInput || activeFocusItem instanceof TextEdit
    GraphicsDialog { id: graphicsDialog }
    property bool captionsOpen: false
    property bool effectsOpen: false
    property bool previewExpanded: false
    property int relinkIndex: -1
    property string pendingAction: ""
    property url pendingProjectUrl
    property bool pendingSave: false
    property bool allowClose: false
    readonly property bool fileCommandsAvailable: !editor.recoveryAvailable
                                                 && pendingAction === ""
                                                 && !replaceCaptionsDialog.visible && !graphicsDialog.visible
                                                 && !timingDialog.visible && !timeline.rhythmOpen
                                                 && !exportOptions.visible && !clipEffects.grading
                                                 && !helpGuide.visible && !shortcutOverlay.visible && !aboutDialog.visible && !library.visible && !mixerDialog.visible
                                                 && !recoveryDialog.visible && !captionsPanel.choosingModel && !captionsPanel.formatting
                                                 && !importDialog.visible && !openDialog.visible && !saveDialog.visible
                                                 && !exportDialog.visible && !relinkDialog.visible
                                                 && !srtOpen.visible && !srtSave.visible
    readonly property bool projectRequestReady: fileCommandsAvailable && cutkindApp.requestedProject.toString().length > 0
    readonly property bool hasProjectFile: editor.projectUrl.toString().length > 0
    property var selected: editor.selection
    property int selectedAsset: -1
    readonly property string selectedCaption: captionsOpen ? captionsPanel.selectedId : ""
    readonly property bool hasSelection: selectedAsset >= 0 || !!selectedCaption || !!selected.id
    property color ink: "#f5eaf5"
    property color muted: "#b8a9c1"
    property color rose: "#f0b4ca"
    property var dialogSelections: ({})

    component ShortcutEntry: Shortcut {
        required property string label
        property bool available: true
        property string displayKeys: nativeText
        enabled: available && window.fileCommandsAvailable
        readonly property string tooltip: qsTr("%1 (%2)").arg(label).arg(displayKeys)
    }

    // Menu actions and focused controls own their bindings. Their entries supply
    // the key and display text without registering a second window shortcut.
    readonly property list<ShortcutEntry> localKeys: [
        ShortcutEntry { id: newProjectKey; label: qsTr("New project"); sequences: [StandardKey.New]; available: false },
        ShortcutEntry { id: openProjectKey; label: qsTr("Open project"); sequences: [StandardKey.Open]; available: false },
        ShortcutEntry { id: closeProjectKey; label: qsTr("Close project"); sequences: [StandardKey.Close]; available: false },
        ShortcutEntry { id: saveProjectKey; label: qsTr("Save project"); sequences: [StandardKey.Save]; available: false },
        ShortcutEntry { id: saveAsKey; label: qsTr("Save project as"); sequence: "Ctrl+Shift+S"; available: false },
        ShortcutEntry { id: importMediaKey; label: qsTr("Import media"); sequence: "Ctrl+I"; available: false },
        ShortcutEntry { id: exportVideoKey; label: qsTr("Export video"); sequence: "Ctrl+E"; available: false },
        ShortcutEntry {
            id: restorePreviewKey
            label: qsTr("Exit expanded preview")
            sequence: "Escape"
            available: window.previewExpanded && window.fileCommandsAvailable && !canvas.reframing
            onActivated: window.previewExpanded = false
        },
        ShortcutEntry {
            label: qsTr("Cancel picture drag or pinch")
            sequence: "Escape"
            available: canvas.reframing
            onActivated: editor.finishClipGesture(false)
        },
        ShortcutEntry { id: editCaptionKey; label: qsTr("Edit focused caption"); sequence: "Return"; available: false },
        ShortcutEntry { id: dismissShortcutsKey; label: qsTr("Close keyboard shortcuts"); sequence: "Escape"; available: false }
    ]

    readonly property var shortcutEntries: [...localKeys, ...menus.shortcutEntries]

    function useMedia(index) {
        if (editor.media[index].missing) {
            relinkIndex = index
            selectFile(relinkDialog)
        } else {
            editor.appendAsset(index)
            timeline.revealTrack(editor.selection.track)
            timeline.revealPlayhead()
        }
    }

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
    function openOrImport(urls) {
        if (urls.length === 1 && cutkindApp.isProjectFile(urls[0]))
            cutkindApp.requestedProject = urls[0]
        else
            editor.importMedia(urls)
    }
    function openRequestedProject() {
        if (!projectRequestReady)
            return
        const url = cutkindApp.requestedProject
        cutkindApp.requestedProject = ""
        if (url.toString() !== editor.projectUrl.toString())
            requestProjectChange("open", url)
    }
    onProjectRequestReadyChanged: if (projectRequestReady) Qt.callLater(openRequestedProject)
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

    menuBar: EditorMenuBar {
        id: menus
        host: window
        timeline: timeline
        captions: captionsPanel
        effects: clipEffects
        shortcuts: shortcutOverlay
        guide: helpGuide
        about: aboutDialog
        reframing: canvas.reframing
        onUseMedia: index => window.useMedia(index)
        fileMenu: CutMenu {
            objectName: "fileMenu"
            title: "&File"
            CutMenuItem {
                action: Action {
                    id: newProjectAction
                    objectName: "fileNew"
                    text: "&New Project"
                    shortcut: newProjectKey.sequences[0]
                    enabled: window.fileCommandsAvailable
                    onTriggered: window.requestProjectChange("new")
                }
            }
            CutMenuItem {
                action: Action {
                    id: openProjectAction
                    objectName: "fileOpen"
                    text: "&Open Project…"
                    shortcut: openProjectKey.sequences[0]
                    enabled: window.fileCommandsAvailable
                    onTriggered: window.selectFile(openDialog)
                }
            }
            CutMenu {
                id: recentMenu
                title: "Open &Recent"
                enabled: window.fileCommandsAvailable && editor.recentProjects.length > 0
                Instantiator {
                    model: editor.recentProjects
                    delegate: CutMenuItem {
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
                CutMenuItem { text: "Clear Menu"; onTriggered: editor.clearRecentProjects() }
            }
            CutMenuItem {
                action: Action {
                    objectName: "fileClose"
                    text: "&Close Project"
                    shortcut: closeProjectKey.sequences[0]
                    enabled: window.fileCommandsAvailable && (window.hasProjectFile || editor.dirty)
                    onTriggered: window.requestProjectChange("close")
                }
            }
            MenuSeparator {}
            CutMenuItem {
                action: Action {
                    id: saveProjectAction
                    objectName: "fileSave"
                    text: "&Save"
                    shortcut: saveProjectKey.sequences[0]
                    enabled: window.fileCommandsAvailable
                    onTriggered: window.save()
                }
            }
            CutMenuItem {
                action: Action {
                    objectName: "fileSaveAs"
                    text: "Save &As…"
                    shortcut: saveAsKey.sequence
                    enabled: window.fileCommandsAvailable
                    onTriggered: window.saveAs()
                }
            }
            MenuSeparator {}
            CutMenu {
                title: "&Import"
                CutMenuItem {
                    action: Action {
                        id: importMediaAction
                        text: "&Media…"
                        shortcut: importMediaKey.sequence
                        enabled: window.fileCommandsAvailable
                        onTriggered: window.selectFile(importDialog)
                    }
                }
                CutMenuItem {
                    action: Action {
                        id: importCaptionsAction
                        objectName: "fileImportCaptions"
                        text: "&Captions (SRT)…"
                        enabled: window.fileCommandsAvailable && !editor.captionBusy
                        onTriggered: window.confirmCaptionReplacement(false)
                    }
                }
            }
            CutMenu {
                title: "&Export"
                CutMenuItem {
                    action: Action {
                        id: exportVideoAction
                        objectName: "fileExportVideo"
                        text: "&Video…"
                        shortcut: exportVideoKey.sequence
                        enabled: window.fileCommandsAvailable && editor.duration > 0
                                 && !editor.exporting && !editor.captionBusy
                        onTriggered: exportOptions.open()
                    }
                }
                CutMenuItem {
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

    EffectBrowser {
        id: library
        selectedClip: window.selected
    }

    HelpGuide { id: helpGuide }

    AboutDialog {
        id: aboutDialog
        rose: window.rose
        muted: window.muted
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
                        required property QtObject modelData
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
        onAccepted: window.openOrImport(window.dialogSelections[objectName] || selectedFiles)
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
    ExportOptions {
        id: exportOptions
        onChooseFolder: window.selectFile(exportDialog)
    }
    Native.FolderDialog {
        id: exportDialog
        objectName: "exportDialog"
        title: qsTr("Choose folder for %1").arg(exportOptions.fileName)
        currentFolder: StandardPaths.writableLocation(StandardPaths.MoviesLocation)
        acceptLabel: qsTr("Choose folder")
        onAccepted: exportOptions.exportTo(window.dialogSelections[objectName] || selectedFolder)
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
    TimingDialog { id: timingDialog }
    component AudioTime: FrameField {
        visible: !!window.selected.supportsAudio
        to: lengthField.value
        stepSize: 3
        validator: DoubleValidator { bottom: 0; top: lengthField.value / 30; decimals: 2 }
        textFromValue: (frames, locale) => (frames / 30).toLocaleString(locale, "f", 2)
        valueFromText: (text, locale) => Math.round(Number.fromLocaleString(locale, text) * 30)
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
            visible: !window.previewExpanded
            Layout.fillWidth: true
            Layout.preferredHeight: 57
            color: "#241d2e"
            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 16
                anchors.rightMargin: 15
                spacing: 9

                CutkindMark { rose: window.rose }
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
                CutButton { objectName: "undo"; shortcutHint: menus.undoKey.tooltip; text: "Undo"; toolIcon: "undo"; quiet: true; enabled: editor.canUndo; onClicked: editor.undo() }
                CutButton { objectName: "redo"; shortcutHint: menus.redoKey.tooltip; text: "Redo"; toolIcon: "redo"; quiet: true; enabled: editor.canRedo; onClicked: editor.redo() }
                CutButton {
                    objectName: "graphicsButton"
                    text: "Graphics"
                    enabled: editor.duration > 0 && window.fileCommandsAvailable
                    onClicked: {
                        if (editor.playing) editor.togglePlayback()
                        graphicsDialog.open()
                    }
                }
                CutButton {
                    objectName: "captionsPanel"
                    text: "Captions"
                    toolIcon: "captions"
                    selected: window.captionsOpen
                    onClicked: window.captionsOpen = !window.captionsOpen
                }
                CutButton {
                    objectName: "exportVideo"
                    text: exportVideoKey.label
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
                visible: !window.previewExpanded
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
                        // ListView can focus the first row automatically after a model reset.
                        // Only an explicit click or arrow key should select media for deletion.
                        activeFocusOnTab: true
                        onModelChanged: window.selectedAsset = -1
                        function selectAsset(index) {
                            if (index < 0 || index >= count)
                                return
                            forceActiveFocus()
                            currentIndex = index
                            editor.select("")
                            captionsPanel.selectedId = ""
                            window.selectedAsset = index
                        }
                        Keys.onDownPressed: selectAsset(window.selectedAsset + 1)
                        Keys.onUpPressed: selectAsset(window.selectedAsset < 0 ? count - 1 : window.selectedAsset - 1)
                        ScrollBar.vertical: ScrollBar { }
                        delegate: Rectangle {
                            id: mediaCard
                            required property int index
                            required property var modelData
                            width: mediaList.width
                            height: 48
                            radius: 4
                            readonly property bool selected: window.selectedAsset === index
                            color: selected ? "#503854" : "#2b2336"
                            border.color: window.rose
                            border.width: selected ? 1 : 0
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
                                              ? "Image" : (modelData.hasEmbeddedAudio ? qsTr("Video + Audio") : modelData.kind)
                                                + "  ·  " + (modelData.frames / 30).toFixed(1) + " s"
                                        color: modelData.missing ? "#ff9d9d" : window.muted
                                        font.pixelSize: 10
                                    }
                                }
                                CutButton {
                                    id: mediaAction
                                    objectName: "assetAction" + index
                                    text: modelData.missing ? "Link" : "+"
                                    shortcutHint: !modelData.missing && modelData.hasEmbeddedAudio
                                                  ? qsTr("Add separate video and audio clips. Drag to an audio track for sound only.") : ""
                                    Accessible.name: (modelData.missing ? "Relink " : "Append ") + modelData.name
                                    onClicked: window.useMedia(index)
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
                                enabled: window.fileCommandsAvailable
                                cursorShape: mediaCard.modelData.missing ? Qt.ArrowCursor
                                             : pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor
                                preventStealing: true
                                drag.target: mediaCard.modelData.missing ? null : mediaDragPoint
                                onClicked: mediaList.selectAsset(mediaCard.index)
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
                    visible: mediaDropArea.enabled && mediaDropArea.containsDrag && !timeline.filePlacement.frames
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
                            id: previewTools
                            anchors.fill: parent
                            anchors.leftMargin: 13
                            anchors.rightMargin: 10
                            Label {
                                visible: !zoomTools.visible || previewTools.width >= 540
                                text: "Preview"
                                color: window.ink
                                font.pixelSize: 13
                                font.weight: Font.DemiBold
                            }
                            Label {
                                visible: canvas.canReframe && previewTools.width >= 750
                                Layout.leftMargin: 5
                                Layout.minimumWidth: 0
                                elide: Text.ElideRight
                                text: panArea.enabled ? qsTr("Drag to reframe") : qsTr("Pinch to zoom")
                                color: window.muted
                                font.pixelSize: 11
                            }
                            Item { Layout.fillWidth: true }
                            RowLayout {
                                id: zoomTools
                                readonly property var framing: clipEffects.framing
                                readonly property int percent: editor.gestureZoom || (framing.zoom ?? 100)
                                visible: pictureTools.visible && pictureTools.enabled
                                enabled: visible && (!framing.animated || !!framing.inside)
                                spacing: 3
                                Label {
                                    visible: previewTools.width >= 480
                                    text: zoomTools.framing.animated ? qsTr("Keyframe zoom") : qsTr("Clip zoom")
                                    color: window.muted
                                    font.pixelSize: 12
                                    Layout.rightMargin: 4
                                }
                                CutButton {
                                    objectName: "zoomOutClip"
                                    toolIcon: "zoomOut"
                                    leftPadding: 6
                                    rightPadding: 6
                                    enabled: zoomTools.percent > clipZoom.from
                                    Accessible.name: qsTr("Zoom out selected clip")
                                    shortcutHint: qsTr("Zoom out in preview and export")
                                    onClicked: editor.setClipZoom(Math.max(clipZoom.from, zoomTools.percent - 10))
                                }
                                Slider {
                                    id: clipZoom
                                    objectName: "clipZoom"
                                    visible: previewTools.width >= 660
                                    Layout.preferredWidth: 135
                                    from: 25
                                    to: 400
                                    stepSize: 1
                                    snapMode: Slider.SnapAlways
                                    value: zoomTools.percent
                                    Accessible.name: qsTr("Selected clip zoom percentage")
                                    // One drag is one undoable edit and one timeline rebuild.
                                    onPressedChanged: if (!pressed) editor.setClipZoom(value)
                                    onMoved: if (!pressed) editor.setClipZoom(value)
                                }
                                CutButton {
                                    objectName: "zoomInClip"
                                    toolIcon: "zoomIn"
                                    leftPadding: 6
                                    rightPadding: 6
                                    enabled: zoomTools.percent < clipZoom.to
                                    Accessible.name: qsTr("Zoom in selected clip")
                                    shortcutHint: qsTr("Zoom in for preview and export")
                                    onClicked: editor.setClipZoom(Math.min(clipZoom.to, zoomTools.percent + 10))
                                }
                                CutButton {
                                    objectName: "resetClipZoom"
                                    Layout.preferredWidth: 55
                                    leftPadding: 4
                                    rightPadding: 4
                                    text: qsTr("%1%").arg(clipZoom.pressed ? Math.round(clipZoom.value) : zoomTools.percent)
                                    selected: zoomTools.percent !== 100
                                    quiet: true
                                    Accessible.name: qsTr("Reset zoom to 100%")
                                    shortcutHint: Accessible.name
                                    onClicked: editor.setClipZoom(100)
                                }
                                Rectangle { Layout.leftMargin: 5; Layout.rightMargin: 5; width: 1; height: 22; color: "#584760" }
                            }
                            RowLayout {
                                id: pictureTools
                                visible: !window.previewExpanded
                                enabled: window.selected.kind === "Video" || window.selected.kind === "Image"
                                CutButton {
                                    objectName: "fitClip"
                                    text: qsTr("Fit")
                                    selected: enabled && !window.selected.fill
                                    Accessible.name: qsTr("Fit selected clip to canvas")
                                    shortcutHint: qsTr("Show the whole clip. Black bars may appear.")
                                    onClicked: editor.setClipFill(false)
                                }
                                CutButton {
                                    objectName: "fillClip"
                                    text: qsTr("Fill")
                                    selected: enabled && !!window.selected.fill
                                    Accessible.name: qsTr("Fill canvas with selected clip")
                                    shortcutHint: qsTr("Crop the edges to fill the canvas without stretching.")
                                    onClicked: editor.setClipFill(true)
                                }
                            }
                            RowLayout {
                                visible: !window.previewExpanded
                                Rectangle { Layout.leftMargin: 5; Layout.rightMargin: 5; width: 1; height: 22; color: "#584760" }
                                CutButton { objectName: "vertical"; text: "9:16"; selected: editor.vertical; onClicked: editor.setVertical(true) }
                                CutButton { objectName: "landscape"; text: "16:9"; selected: !editor.vertical; onClicked: editor.setVertical(false) }
                            }
                            CutButton {
                                objectName: "expandPreview"
                                enabled: editor.duration > 0
                                quiet: true
                                toolIcon: window.previewExpanded ? "collapse" : "expand"
                                text: window.previewExpanded ? qsTr("Back to editor") : ""
                                Accessible.name: window.previewExpanded ? restorePreviewKey.label : qsTr("Fit preview to window")
                                shortcutHint: window.previewExpanded ? restorePreviewKey.tooltip : Accessible.name
                                onClicked: window.previewExpanded = !window.previewExpanded
                            }
                        }
                    }
                    Item {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        Rectangle {
                            id: canvas
                            property real aspect: editor.vertical ? 9 / 16 : 16 / 9
                            readonly property bool canReframe: window.fileCommandsAvailable && editor.hasFrame
                                && !!clipEffects.framing.inside && pictureTools.enabled && !window.selected.missing
                                && !!window.selected.trackVisible
                            readonly property bool reframing: panArea.dragging || clipPinch.zooming
                            anchors.centerIn: parent
                            width: window.previewExpanded ? Math.min(parent.width, parent.height * aspect)
                                                         : Math.max(0, Math.min(parent.width - 36, (parent.height - 28) * aspect))
                            height: width / aspect
                            color: "#20192a"
                            border.color: "#594460"
                            border.width: 1
                            clip: true
                            SafeGuides { visible: graphicsDialog.guides && editor.hasFrame; z: 5 }
                            PinchHandler {
                                id: clipPinch
                                target: null
                                enabled: canvas.canReframe && !panArea.pressed
                                property bool zooming: false
                                property point anchor
                                onScaleChanged: {
                                    if (!active || !enabled)
                                        return
                                    if (!zooming) {
                                        zooming = true
                                        anchor = Qt.point(100 * (centroid.position.x / canvas.width - .5),
                                                          100 * (centroid.position.y / canvas.height - .5))
                                        editor.beginClipGesture()
                                    }
                                    editor.updateClipPinch(activeScale, anchor.x, anchor.y)
                                }
                                onActiveChanged: {
                                    if (!active && zooming) {
                                        zooming = false
                                        editor.finishClipGesture(enabled)
                                    }
                                }
                                onCanceled: editor.finishClipGesture(false)
                            }
                            TapHandler {
                                enabled: editor.duration > 0 && !panArea.enabled
                                onDoubleTapped: window.previewExpanded = !window.previewExpanded
                            }
                            Image {
                                objectName: "monitorImage"
                                anchors.fill: parent
                                visible: editor.hasFrame
                                source: visible ? "image://cutkind/monitor/" + editor.frameRevision : ""
                                cache: false
                                fillMode: Image.PreserveAspectFit
                            }
                            MouseArea {
                                id: panArea
                                objectName: "clipPan"
                                anchors.fill: parent
                                readonly property var framing: clipEffects.framing
                                property point origin
                                property bool dragging: false
                                enabled: canvas.canReframe && !clipPinch.zooming
                                         && (clipEffects.panLimits.x > 0 || clipEffects.panLimits.y > 0
                                             || !!framing.x || !!framing.y)
                                cursorShape: pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor
                                preventStealing: true
                                onDoubleClicked: window.previewExpanded = !window.previewExpanded
                                onPressed: mouse => origin = Qt.point(mouse.x, mouse.y)
                                onPositionChanged: mouse => {
                                    if (!pressed)
                                        return
                                    const dx = mouse.x - origin.x
                                    const dy = mouse.y - origin.y
                                    if (!dragging) {
                                        if (Math.hypot(dx, dy) < 3)
                                            return
                                        dragging = true
                                        editor.beginClipGesture()
                                    }
                                    editor.updateClipPan(100 * dx / width, 100 * dy / height)
                                }
                                onReleased: mouse => {
                                    if (dragging) {
                                        editor.updateClipPan(100 * (mouse.x - origin.x) / width,
                                                             100 * (mouse.y - origin.y) / height)
                                        dragging = false
                                        editor.finishClipGesture(true)
                                    }
                                }
                                onCanceled: {
                                    dragging = false
                                    editor.finishClipGesture(false)
                                }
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
                            CutButton { toolIcon: "previous"; shortcutHint: menus.previousFrameKey.tooltip; Accessible.name: menus.previousFrameKey.label; enabled: editor.position > 0; onClicked: timeline.stepFrame(-1) }
                            CutButton { objectName: "play"; shortcutHint: menus.playKey.tooltip; text: editor.playing ? "Pause" : "Play"; toolIcon: editor.playing ? "pause" : "play"; enabled: editor.duration > 0; onClicked: editor.togglePlayback() }
                            CutButton { toolIcon: "next"; shortcutHint: menus.nextFrameKey.tooltip; Accessible.name: menus.nextFrameKey.label; enabled: editor.position + 1 < editor.duration; onClicked: timeline.stepFrame(1) }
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
                deleteHint: menus.deleteKey.tooltip
                onSelectedIdChanged: {
                    if (selectedId) {
                        window.selectedAsset = -1
                        editor.select("")
                    }
                }
                importAction: importCaptionsAction
                exportAction: exportCaptionsAction
                visible: window.captionsOpen && !window.previewExpanded
                Layout.preferredWidth: 280
                Layout.fillHeight: true
            }

            Rectangle {
                visible: !window.captionsOpen && !window.previewExpanded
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
                                Label { text: sourceField.retimed ? qsTr("Playback in") : qsTr("Source in"); color: window.muted }
                                FrameField {
                                    id: sourceField
                                    objectName: "sourceField"
                                    readonly property bool retimed: !!window.selected.hasTiming || window.selected.speed !== 100
                                    Accessible.name: retimed ? qsTr("Retimed in frame") : qsTr("Source in frame")
                                }
                                Label { text: "Length (fr)"; color: window.muted }
                                FrameField { id: lengthField; objectName: "lengthField"; from: 1; Accessible.name: "Clip length in frames" }
                                Label { text: "Volume %"; color: window.muted; visible: volumeField.visible }
                                FrameField {
                                    id: volumeField
                                    objectName: "volumeField"
                                    to: editor.maxClipVolume
                                    visible: !!window.selected.supportsAudio
                                    Accessible.name: "Clip volume percentage"
                                }
                                Label { text: qsTr("Fade in (s)"); color: window.muted; visible: audioIn.visible }
                                AudioTime { id: audioIn; objectName: "audioIn"; Accessible.name: qsTr("Sound fade in, seconds") }
                                Label { text: qsTr("Fade out (s)"); color: window.muted; visible: audioOut.visible }
                                AudioTime { id: audioOut; objectName: "audioOut"; Accessible.name: qsTr("Sound fade out, seconds") }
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
                            RowLayout {
                                Layout.fillWidth: true
                                Layout.alignment: Qt.AlignRight
                                CutComboBox {
                                    id: titleStyle
                                    objectName: "titleStyle"
                                    property bool applying: false
                                    visible: window.selected.kind === "Title"
                                    Layout.fillWidth: true
                                    model: ["Original", "Headline", "Lower third", "Editorial", "Caption format"]
                                    currentIndex: Math.max(0, model.indexOf(window.selected.titleStyle))
                                    Accessible.name: qsTr("Title style")
                                    ToolTip.visible: hovered
                                    ToolTip.text: qsTr("Choose a title style or copy the current caption format.")
                                    onActivated: index => {
                                        applying = true
                                        editor.setTitleStyle(model[index])
                                        applying = false
                                    }
                                }
                                CutButton {
                                    text: qsTr("Audio mixer")
                                    objectName: "openMixer"
                                    visible: !!window.selected.supportsAudio
                                    onClicked: mixerDialog.open()
                                }
                                Item { Layout.fillWidth: true; visible: !titleStyle.visible }
                                CutButton {
                                    objectName: "applyClip"
                                    text: "Apply"
                                    onClicked: {
                                        forceActiveFocus()
                                        editor.editSelection(startField.value, sourceField.value, lengthField.value,
                                                             window.selected.track, volumeField.value, titleField.text,
                                                             audioIn.value, audioOut.value)
                                    }
                                }
                            }
                            CutButton {
                                objectName: "openTiming"
                                visible: window.selected.kind === "Video"
                                Layout.fillWidth: true
                                text: qsTr("Speed ramp & freeze…")
                                toolIcon: "speed"
                                selected: !!window.selected.hasTiming
                                onClicked: timingDialog.open()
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
                            id: clipEffects
                            onEditTiming: timingDialog.open()
                            width: parent.width
                            selectedClip: window.selected
                            muted: window.muted
                            browser: library
                        }
                    }
                    Item { Layout.fillHeight: true; visible: !window.selected.id }
                }
            }
        }

        Timeline {
            id: timeline
            visible: !window.previewExpanded
            deleteHint: menus.deleteKey.tooltip
            selectedCaption: window.selectedCaption
            Layout.fillWidth: true
            Layout.preferredHeight: {
                const bars = toolbarHeight + rulerHeight
                const visibleRows = Math.floor((window.height * 0.4 - bars) / rowHeight)
                return bars + Math.min(rowCount, Math.max(4 + captionRows, visibleRows)) * rowHeight + 6
            }
            onAddTitle: {
                window.captionsOpen = false
                window.effectsOpen = false
                editor.addTitle()
                timeline.revealTrack(editor.selection.track)
            }
            onCaptionSelected: id => {
                window.captionsOpen = true
                captionsPanel.selectCue(id, true)
            }
            onClipSelected: window.captionsOpen = false
            onBrowseTransitions: frames => library.browse(true, frames)
        }

        ExportShareBar { id: exportShare; Layout.fillWidth: true }

        Rectangle {
            visible: !window.previewExpanded || editor.exporting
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
                    textFormat: Text.PlainText
                    color: window.muted
                    elide: editor.statusFile ? Text.ElideMiddle : Text.ElideRight
                    font.pixelSize: 11
                }
                Label {
                    objectName: "unsavedChanges"
                    visible: editor.dirty
                    text: qsTr("Unsaved project changes")
                    color: window.rose
                    font.pixelSize: 11
                }
                CutButton {
                    objectName: "showInFinder"
                    visible: Qt.platform.os === "osx" && editor.statusFile.length > 0
                    text: qsTr("Show in Finder")
                    shortcutHint: editor.statusFile
                    implicitHeight: 25
                    onClicked: editor.showInFinder()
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
        enabled: window.fileCommandsAvailable && !exportShare.dragging

        function localFiles(event) {
            return event.hasUrls ? event.urls.filter(url => url.toString().startsWith("file:")) : []
        }

        function preview(event, urls) {
            const file = urls.length === 1 && !cutkindApp.isProjectFile(urls[0]) ? urls[0] : null
            timeline.previewFileDrop(mediaDropArea, event.x, event.y, file)
        }

        onEntered: drag => {
            const urls = localFiles(drag)
            if ((drag.supportedActions & Qt.CopyAction) && urls.length > 0) {
                preview(drag, urls)
                drag.accept(Qt.CopyAction)
            } else {
                drag.accepted = false
            }
        }
        onPositionChanged: drag => {
            preview(drag, localFiles(drag))
            drag.accept(Qt.CopyAction)
        }
        onExited: timeline.clearFileDrop()
        onDropped: drop => {
            const urls = localFiles(drop)
            if (!enabled || !(drop.supportedActions & Qt.CopyAction) || !urls.length) {
                timeline.clearFileDrop()
                drop.accepted = false
                return
            }
            preview(drop, urls)
            const placement = timeline.filePlacement
            if (placement.frames && !placement.valid) {
                timeline.clearFileDrop()
                drop.accepted = false
                return
            }
            drop.accept(Qt.CopyAction)
            if (placement.frames) {
                if (editor.placeVideoDrop(placement.start, placement.track))
                    timeline.clipSelected()
            } else {
                window.openOrImport(urls)
            }
            timeline.clearFileDrop()
        }
    }

    Connections {
        target: editor
        function onChanged() {
            if (!editor.duration)
                window.previewExpanded = false
        }
        function onTimelineItemPasted(captionId) {
            if (captionId)
                timeline.captionSelected(captionId)
            else
                timeline.clipSelected()
            timeline.revealPaste()
        }
        function onSelectionChanged() {
            // Applying a title preset must keep any uncommitted text and trim edits.
            if (titleStyle.applying) return
            const clip = editor.selection
            if (clip.id) {
                window.selectedAsset = -1
                captionsPanel.selectedId = ""
            }
            startField.value = clip.start || 0
            sourceField.value = clip.in || 0
            lengthField.value = clip.frames || 1
            volumeField.value = clip.volume === undefined ? 100 : clip.volume
            audioIn.value = clip.audioIn || 0
            audioOut.value = clip.audioOut || 0
            titleField.text = clip.text || ""
        }
    }
}
