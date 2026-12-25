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
    property bool inlineEdited: false
    color: "#211b2b"

    readonly property bool choosingModel: modelDialog.visible
    readonly property bool formatting: formatDialog.visible
    CaptionFormatDialog { id: formatDialog }
    function chooseModel() {
        host.selectFile(modelDialog)
    }
    function addCue() {
        const id = editor.addCaption()
        if (id)
            selectCue(id, false)
    }

    function showCue(cue, seek) {
        inlineEdited = false
        if (!cue) {
            selectedId = ""
            return
        }
        captionText.text = cue.text
        start.text = String(cue.start)
        end.text = String(cue.end)
        selectedId = cue.id
        if (seek) {
            panel.forceActiveFocus()
            editor.seek(cue.start)
        }
    }

    function commitCue() {
        return start.acceptableInput && end.acceptableInput
                && editor.editCaption(selectedId, Number(start.text), Number(end.text), captionText.text)
    }

    function applyCue() {
        if (!commitCue())
            return
        panel.forceActiveFocus()
        editor.seek(Number(start.text))
    }

    function activateRow(cue, editText) {
        if (!cue)
            return
        if (selectedId !== cue.id) {
            if (selectedId && inlineEdited && !commitCue()) {
                captionText.forceActiveFocus()
                return
            }
            showCue(cue, false)
        }
        if (!editText)
            panel.forceActiveFocus()
        editor.seek(cue.start)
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
            // Applying a track style must not discard an uncommitted cue edit.
            if (panel.selectedId && !panel.formatting)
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
                leftPadding: 5
                rightPadding: 5
                text: "Import SRT"
                action: panel.importAction
            }
            CutButton {
                objectName: "exportSrt"
                leftPadding: 5
                rightPadding: 5
                text: "Export SRT"
                action: panel.exportAction
            }
            CutButton {
                objectName: "formatCaptions"
                text: "Format…"
                leftPadding: 5
                rightPadding: 5
                Layout.fillWidth: true
                Accessible.name: "Format all captions"
                onClicked: formatDialog.open()
            }
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: 4
            CutComboBox {
                objectName: "captionStyle"
                Layout.fillWidth: true
                Layout.preferredWidth: 80
                model: ["Clean", "Punch"]
                currentIndex: editor.captionStyle
                onActivated: index => editor.setCaptionStyle(index)
                Accessible.name: "Caption style"
            }
            CutComboBox {
                objectName: "captionAnimation"
                Layout.fillWidth: true
                Layout.preferredWidth: 78
                model: ["Auto", "None", "Fade", "Pop"]
                currentIndex: Math.max(0, model.indexOf(editor.captionAnimation))
                onActivated: index => editor.setCaptionAnimation(model[index])
                Accessible.name: qsTr("Caption animation")
                ToolTip.visible: hovered
                ToolTip.text: qsTr("Animation for all captions. Auto follows the caption style.")
            }
            CheckBox {
                objectName: "burnCaptions"
                text: qsTr("Show")
                Accessible.name: qsTr("Show on video")
                ToolTip.visible: hovered
                ToolTip.text: Accessible.description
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
            objectName: "captionList"
            Layout.fillHeight: true
            Layout.fillWidth: true
            Layout.minimumHeight: visible ? 42 : 0
            readonly property var cues: editor.captions
            // Keep the next field alive when committing a correction in the previous row.
            model: cues.length
            visible: count > 0
            spacing: 3
            clip: true
            ScrollBar.vertical: ScrollBar {}
            delegate: Rectangle {
                id: cueButton
                required property int index
                readonly property var cue: cueList.cues[index]
                readonly property bool selected: !!cue && panel.selectedId === cue.id
                objectName: "captionCue" + index
                width: cueList.width
                height: line.activeFocus ? Math.max(33, line.contentHeight + 14) : 33
                radius: 4
                activeFocusOnTab: true
                color: selected ? "#503854" : hover.hovered ? "#3a3145" : "#292335"
                border.width: activeFocus || line.activeFocus ? 1 : 0
                border.color: "#f0b4ca"
                HoverHandler { id: hover }
                Shortcut {
                    sequence: panel.editCaptionSequence
                    enabled: cueButton.activeFocus && cueButton.visible
                    onActivated: line.forceActiveFocus()
                }
                MouseArea {
                    anchors.fill: parent
                    onClicked: panel.activateRow(cueButton.cue, false)
                }
                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 9
                    anchors.rightMargin: 9
                    spacing: 7
                    Label {
                        id: timestamp
                        objectName: "captionTime" + cueButton.index
                        text: panel.host.timecode(cueButton.cue?.start ?? 0)
                        font.family: "Menlo"
                        font.pixelSize: 10
                        color: panel.host.rose
                        Accessible.role: Accessible.Button
                        Accessible.name: qsTr("Select caption at %1").arg(text)
                        Accessible.onPressAction: panel.activateRow(cueButton.cue, false)
                    }
                    Item {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        Label {
                            anchors.fill: parent
                            visible: !line.activeFocus
                            text: line.text
                            textFormat: Text.PlainText
                            elide: Text.ElideRight
                            maximumLineCount: 1
                            verticalAlignment: Text.AlignVCenter
                            color: line.color
                            font: line.font
                            Accessible.ignored: true
                        }
                        TextEdit {
                            id: line
                            objectName: "captionLine" + cueButton.index
                            anchors.fill: parent
                            opacity: activeFocus ? 1 : 0
                            text: cueButton.selected ? captionText.text : cueButton.cue?.text ?? ""
                            textFormat: TextEdit.PlainText
                            verticalAlignment: TextEdit.AlignVCenter
                            wrapMode: TextEdit.Wrap
                            font.pixelSize: 12
                            color: panel.host.ink
                            selectionColor: panel.host.rose
                            selectedTextColor: "#20122d"
                            selectByMouse: true
                            Accessible.name: qsTr("Caption at %1").arg(timestamp.text)
                            HoverHandler { cursorShape: Qt.IBeamCursor }
                            function revealCursor() {
                                if (!activeFocus)
                                    return
                                const top = mapToItem(cueList, 0, cursorRectangle.y).y
                                const bottom = top + cursorRectangle.height
                                if (top < 0)
                                    cueList.contentY += top - 3
                                else if (bottom > cueList.height)
                                    cueList.contentY += bottom - cueList.height + 3
                            }
                            onCursorRectangleChanged: if (activeFocus) Qt.callLater(revealCursor)
                            onActiveFocusChanged: {
                                if (!activeFocus || !cueButton.cue)
                                    return
                                panel.activateRow(cueButton.cue, true)
                                cueList.positionViewAtIndex(cueButton.index, ListView.Contain)
                                Qt.callLater(revealCursor)
                            }
                            onTextChanged: {
                                if (activeFocus && cueButton.selected && text !== captionText.text) {
                                    captionText.text = text
                                    panel.inlineEdited = true
                                }
                            }
                            Keys.onPressed: event => {
                                if (event.key === Qt.Key_Escape) {
                                    panel.showCue(cueButton.cue, true)
                                    event.accepted = true
                                } else if ((event.key === Qt.Key_Return || event.key === Qt.Key_Enter)
                                           && !(event.modifiers & Qt.ShiftModifier)) {
                                    panel.applyCue()
                                    event.accepted = true
                                }
                            }
                        }
                    }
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
                    onClicked: panel.applyCue()
                }
            }
        }
        Item { Layout.fillHeight: editor.captions.length === 0 }
    }
}
