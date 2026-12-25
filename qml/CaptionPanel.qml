// SPDX-License-Identifier: GPL-3.0-or-later
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Dialogs as Native

Rectangle {
    id: panel
    required property var editCaptionSequence
    required property string deleteHint
    objectName: "captionPanelContent"
    required property var host
    required property Action importAction
    required property Action exportAction
    property string selectedId: ""
    color: "#211b2b"

    readonly property bool choosingModel: modelDialog.visible
    function chooseModel() {
        host.selectFile(modelDialog)
    }
    function addCue() {
        const id = editor.addCaption()
        if (id)
            selectCue(id, false)
    }

    function showCue(cue, seek) {
        selectedId = cue ? cue.id : ""
        if (!cue)
            return
        captionText.text = cue.text
        start.text = String(cue.start)
        end.text = String(cue.end)
        if (seek) {
            panel.forceActiveFocus()
            editor.seek(cue.start)
        }
    }

    function selectCue(cueId, seek) {
        const entries = editor.captions
        for (let i = 0; i < entries.length; ++i) {
            if (entries[i].id === cueId) {
                showCue(entries[i], seek)
                return
            }
        }
        showCue(null, false)
    }

    Connections {
        target: editor
        function onChanged() {
            if (panel.selectedId)
                panel.selectCue(panel.selectedId, false)
        }
    }

    Native.FileDialog {
        id: modelDialog
        objectName: "captionModelDialog"
        title: "Select local Whisper model"
        nameFilters: ["Whisper weights (*.bin)"]
        onAccepted: editor.setSpeechModel(panel.host.dialogSelections[objectName] || selectedFile)
    }
    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 13
        spacing: 7

        RowLayout {
            Layout.fillWidth: true
            Label {
                text: "Captions"
                color: panel.host.ink
                font.pixelSize: 16
                font.weight: Font.DemiBold
            }
            Item { Layout.fillWidth: true }
            CutButton {
                text: "Model…"
                enabled: !editor.captionBusy
                onClicked: panel.chooseModel()
                Accessible.name: "Choose local transcription model"
            }
        }

        Label {
            objectName: "captionModelStatus"
            Layout.fillWidth: true
            text: !editor.whisperAvailable ? qsTr("Install whisper.cpp to generate captions.")
                  : editor.speechModelName || qsTr("Choose a Whisper model file (.bin).")
            color: panel.host.muted
            font.pixelSize: 11
            elide: Text.ElideMiddle
        }

        RowLayout {
            Layout.fillWidth: true
            CutButton {
                objectName: "generateCaptions"
                text: "Generate captions"
                toolIcon: "captions"
                primary: true
                enabled: editor.duration > 0 && !editor.exporting && !editor.captionBusy
                onClicked: panel.host.confirmCaptionReplacement(true)
            }
            Item { Layout.fillWidth: true }
            CutButton {
                objectName: "addCaption"
                text: "+ Caption"
                enabled: editor.duration > 0
                onClicked: panel.addCue()
            }
        }
        RowLayout {
            Layout.fillWidth: true
            visible: editor.captionBusy
            ProgressBar {
                Layout.fillWidth: true
                indeterminate: true
                Accessible.name: "Caption generation in progress"
            }
            CutButton {
                text: "Cancel"
                onClicked: editor.cancelCaptionJob()
            }
        }

        RowLayout {
            Layout.fillWidth: true
            CutButton {
                objectName: "importSrt"
                text: "Import SRT"
                action: panel.importAction
            }
            CutButton {
                objectName: "exportSrt"
                text: "Export SRT"
                action: panel.exportAction
            }
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: 4
            ComboBox {
                objectName: "captionStyle"
                Layout.preferredWidth: 105
                model: ["Clean", "Punch"]
                currentIndex: editor.captionStyle
                onActivated: index => editor.setCaptionStyle(index)
                Accessible.name: "Caption style"
            }
            CheckBox {
                objectName: "burnCaptions"
                text: "Show on video"
                checked: editor.captionsVisible
                onClicked: editor.setCaptionsVisible(checked)
                Accessible.description: "Show captions in preview and burn them into video exports"
            }
        }

        Label {
            visible: !editor.captions.length
            Layout.fillWidth: true
            text: "Generate captions from the timeline audio, import an SRT, or add a caption at the playhead."
            wrapMode: Text.WordWrap
            color: panel.host.muted
            font.pixelSize: 12
        }

        ListView {
            id: cueList
            Layout.fillHeight: true
            Layout.fillWidth: true
            Layout.minimumHeight: visible ? 42 : 0
            model: editor.captions
            visible: model.length > 0
            spacing: 3
            clip: true
            ScrollBar.vertical: ScrollBar {}
            delegate: Rectangle {
                id: cueButton
                required property var modelData
                required property int index
                objectName: "captionCue" + index
                width: cueList.width
                height: 33
                radius: 4
                activeFocusOnTab: true
                color: panel.selectedId === modelData.id ? "#503854" : pointer.containsMouse ? "#3a3145" : "#292335"
                border.width: activeFocus ? 1 : 0
                border.color: "#f0b4ca"
                Accessible.role: Accessible.Button
                Accessible.name: panel.host.timecode(modelData.start) + " " + modelData.text
                Accessible.onPressAction: panel.showCue(cueButton.modelData, true)
                Shortcut {
                    sequence: panel.editCaptionSequence
                    enabled: cueButton.activeFocus && cueButton.visible
                    onActivated: panel.showCue(cueButton.modelData, true)
                }
                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 9
                    anchors.rightMargin: 9
                    spacing: 7
                    Label {
                        text: panel.host.timecode(cueButton.modelData.start)
                        font.family: "Menlo"
                        font.pixelSize: 10
                        color: panel.host.rose
                    }
                    Label {
                        Layout.fillWidth: true
                        text: cueButton.modelData.text
                        textFormat: Text.PlainText
                        elide: Text.ElideRight
                        color: panel.host.ink
                        font.pixelSize: 12
                    }
                }
                MouseArea {
                    id: pointer
                    anchors.fill: parent
                    hoverEnabled: true
                    onClicked: panel.showCue(cueButton.modelData, true)
                }
            }
        }

        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 1
            visible: !!panel.selectedId
            color: "#584760"
        }
        ColumnLayout {
            visible: !!panel.selectedId
            Layout.fillWidth: true
            spacing: 5
            ScrollView {
                Layout.fillWidth: true
                Layout.preferredHeight: 53
                TextArea {
                    id: captionText
                    objectName: "captionText"
                    wrapMode: TextEdit.Wrap
                    selectByMouse: true
                    Accessible.name: "Caption text"
                    placeholderText: "Caption text"
                }
            }
            RowLayout {
                Layout.fillWidth: true
                Label { text: "Start (fr)"; color: panel.host.muted; font.pixelSize: 11 }
                TextField {
                    id: start
                    objectName: "captionStart"
                    Layout.fillWidth: true
                    Layout.minimumWidth: 38
                    font.family: "Menlo"
                    font.pixelSize: 11
                    validator: IntValidator { bottom: 0; top: 1296000 }
                    Accessible.name: "Caption start frame"
                }
                Label { text: "End (fr)"; color: panel.host.muted; font.pixelSize: 11 }
                TextField {
                    id: end
                    objectName: "captionEnd"
                    Layout.fillWidth: true
                    Layout.minimumWidth: 38
                    font.family: "Menlo"
                    font.pixelSize: 11
                    validator: IntValidator { bottom: 1; top: 1296000 }
                    Accessible.name: "Caption end frame, exclusive"
                }
            }
            RowLayout {
                Layout.fillWidth: true
                CutButton {
                    objectName: "deleteCaption"
                    text: "Delete"
                    toolIcon: "delete"
                    shortcutHint: panel.deleteHint
                    onClicked: editor.removeCaption(panel.selectedId)
                }
                Item { Layout.fillWidth: true }
                CutButton {
                    objectName: "applyCaption"
                    text: "Apply"
                    toolIcon: "check"
                    enabled: start.acceptableInput && end.acceptableInput
                    onClicked: {
                        if (editor.editCaption(panel.selectedId, Number(start.text), Number(end.text), captionText.text))
                            editor.seek(Number(start.text))
                    }
                }
            }
        }
        Item { Layout.fillHeight: editor.captions.length === 0 }
    }
}
