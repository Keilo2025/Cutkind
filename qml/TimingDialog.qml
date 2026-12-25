// SPDX-License-Identifier: GPL-3.0-or-later
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

Popup {
    id: dialog
    objectName: "timingDialog"
    parent: Overlay.overlay
    anchors.centerIn: parent
    width: 496
    modal: true
    focus: true
    padding: 20
    closePolicy: Popup.CloseOnEscape
    background: Rectangle { radius: 12; color: "#211b2b"; border.color: "#57415e" }

    readonly property var video: editor.selection
    readonly property var keys: video.speedKeys ?? []
    readonly property int length: video.sourceLength ?? 0
    readonly property int hold: video.freezeAt ?? -1
    readonly property int keyIndex: keys.findIndex(key => key.frame === offset.value)
    readonly property bool inside: video.kind === "Video" && editor.position >= video.start
        && editor.position < video.start + video.frames

    function selectOffset(frame) {
        offset.value = Math.max(0, Math.min(frame, length))
        percent.value = keyIndex < 0 ? (video.speed ?? 100) : keys[keyIndex].speed
    }
    onAboutToShow: {
        if (editor.playing) editor.togglePlayback()
        selectOffset(inside ? editor.sourceOffset(editor.position) : 0)
        duration.value = video.freezeFrames || 30
    }

    component NumberField: SpinBox {
        editable: true
        font.family: "Menlo"
        font.pixelSize: 12
        Layout.fillWidth: true
    }
    component Hint: Label {
        font.pixelSize: 12
        color: "#c4b4ce"
    }
    component Heading: Label {
        font.pixelSize: 14
        font.weight: Font.DemiBold
    }

    contentItem: ColumnLayout {
        spacing: 10
        RowLayout {
            Label { text: qsTr("Speed ramp & freeze"); font.pixelSize: 18; font.weight: Font.DemiBold }
            Item { Layout.fillWidth: true }
            Hint { text: qsTr("%1 source  ·  %2 output frames").arg(dialog.length).arg(dialog.video.frames ?? 0) }
        }
        Hint { text: qsTr("Choose a source frame. Set two or more keys to ramp between speeds.") }
        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 104
            radius: 6
            color: "#181421"
            Label {
                x: 8
                y: 64
                text: "100%"
                font.family: "Menlo"
                font.pixelSize: 10
                color: "#bcacc7"
            }
            Canvas {
                id: graph
                anchors.fill: parent
                anchors.leftMargin: 44
                anchors.rightMargin: 10
                anchors.topMargin: 10
                anchors.bottomMargin: 10
                function at(frame) { return width * frame / Math.max(1, dialog.length) }
                function level(speed) { return height * (400 - speed) / 375 }
                onPaint: {
                    const c = getContext("2d")
                    c.reset()
                    c.fillStyle = "#5b4968"
                    c.fillRect(0, level(100), width, 1)
                    c.fillStyle = "#a48bb7"
                    c.fillRect(Math.min(at(offset.value), width - 1), 0, 1, height)
                    const keys = dialog.keys
                    c.beginPath()
                    c.moveTo(0, level(keys[0]?.speed ?? dialog.video.speed ?? 100))
                    for (const key of keys)
                        c.lineTo(at(key.frame), level(key.speed))
                    c.lineTo(width, level(keys[keys.length - 1]?.speed ?? dialog.video.speed ?? 100))
                    c.strokeStyle = "#f0b4ca"
                    c.lineWidth = 2
                    c.stroke()
                }
                Connections {
                    target: dialog
                    function onVideoChanged() { graph.requestPaint() }
                    function onOpened() { graph.requestPaint() }
                }
                Connections {
                    target: offset
                    function onValueChanged() { graph.requestPaint() }
                }
                MouseArea {
                    anchors.fill: parent
                    onClicked: mouse => dialog.selectOffset(Math.round(mouse.x / width * dialog.length))
                }
                Rectangle {
                    visible: dialog.hold >= 0
                    x: graph.at(dialog.hold) - 1
                    width: 2
                    height: parent.height
                    color: "#94d7df"
                }
                Repeater {
                    model: dialog.keys
                    delegate: Rectangle {
                        required property var modelData
                        x: graph.at(modelData.frame) - width / 2
                        y: graph.level(modelData.speed) - height / 2
                        width: 9
                        height: 9
                        rotation: 45
                        color: offset.value === modelData.frame ? "#fff1f8" : "#f0b4ca"
                        border.color: "#291925"
                        MouseArea {
                            anchors.fill: parent
                            anchors.margins: -3
                            cursorShape: Qt.PointingHandCursor
                            onClicked: dialog.selectOffset(parent.modelData.frame)
                        }
                    }
                }
            }
        }
        RowLayout {
            Heading { text: qsTr("Source offset") }
            NumberField {
                id: offset
                objectName: "speedOffset"
                from: 0
                to: dialog.length
                Accessible.name: qsTr("Source offset in frames")
                onValueModified: dialog.selectOffset(value)
            }
            CutButton {
                objectName: "timingStart"
                text: qsTr("Start")
                onClicked: dialog.selectOffset(0)
            }
            CutButton {
                objectName: "timingPlayhead"
                text: qsTr("Playhead")
                enabled: dialog.inside
                onClicked: dialog.selectOffset(editor.sourceOffset(editor.position))
            }
            CutButton {
                objectName: "timingEnd"
                text: qsTr("End")
                onClicked: dialog.selectOffset(dialog.length)
            }
        }
        RowLayout {
            Heading { text: qsTr("Speed keys") }
            Item { Layout.fillWidth: true }
            Hint { text: qsTr("%1 of 64").arg(dialog.keys.length) }
            CutComboBox {
                objectName: "speedKeys"
                Layout.preferredWidth: 190
                model: dialog.keys.map(key => qsTr("Frame %1  ·  %2%").arg(key.frame).arg(key.speed))
                // ComboBox resets the index when replacing its model, including on an edit.
                onModelChanged: currentIndex = Qt.binding(() => dialog.keyIndex)
                displayText: dialog.keyIndex < 0 ? qsTr("Go to key…") : (model[dialog.keyIndex] ?? "")
                enabled: count > 0
                Accessible.name: qsTr("Go to speed key")
                onActivated: index => dialog.selectOffset(dialog.keys[index].frame)
            }
        }
        RowLayout {
            Hint { text: qsTr("Speed (%)"); Layout.preferredWidth: 94 }
            NumberField {
                id: percent
                objectName: "speedPercent"
                from: 25
                to: 400
                Accessible.name: qsTr("Keyframe speed percentage")
            }
            CutButton {
                objectName: "setSpeedKey"
                Layout.preferredWidth: 142
                text: dialog.keyIndex < 0 ? qsTr("Add key") : qsTr("Update key")
                toolIcon: dialog.keyIndex < 0 ? "addKey" : "key"
                enabled: dialog.keys.length < 64 || dialog.keyIndex >= 0
                onClicked: { forceActiveFocus(); editor.setSpeedKey(offset.value, percent.value) }
            }
            CutButton {
                objectName: "removeSpeedKey"
                enabled: dialog.keyIndex >= 0
                toolIcon: "removeKey"
                Accessible.name: qsTr("Remove speed key")
                shortcutHint: Accessible.name
                onClicked: editor.setSpeedKey(offset.value, 0)
            }
        }
        RowLayout {
            Heading { text: qsTr("Freeze frame") }
            Item { Layout.fillWidth: true }
            Hint {
                visible: offset.value === dialog.length
                text: qsTr("Choose a frame before the end.")
            }
            CutButton {
                objectName: "goToFreeze"
                visible: dialog.hold >= 0
                quiet: true
                text: qsTr("Frame %1  ·  %2 fr").arg(dialog.hold).arg(dialog.video.freezeFrames ?? 0)
                onClicked: dialog.selectOffset(dialog.hold)
            }
        }
        RowLayout {
            Hint { text: qsTr("Hold (frames)"); Layout.preferredWidth: 94 }
            NumberField {
                id: duration
                objectName: "freezeLength"
                from: 1
                to: 300
                Accessible.name: qsTr("Freeze duration in frames")
            }
            CutButton {
                objectName: "setFreeze"
                Layout.preferredWidth: 142
                text: dialog.hold < 0 ? qsTr("Freeze") : qsTr("Update hold")
                toolIcon: "pause"
                enabled: offset.value < dialog.length
                onClicked: { forceActiveFocus(); editor.setFreeze(offset.value, duration.value) }
            }
            CutButton {
                objectName: "removeFreeze"
                toolIcon: "delete"
                enabled: dialog.hold >= 0
                Accessible.name: qsTr("Remove freeze")
                shortcutHint: Accessible.name
                onClicked: { editor.setFreeze(dialog.hold, 0); duration.value = 30 }
            }
        }
        Hint {
            Layout.fillWidth: true
            wrapMode: Text.WordWrap
            text: qsTr("Later clips shift on the same track. Matching sound follows the picture until moved or trimmed.")
        }
        RowLayout {
            CutButton {
                objectName: "resetTiming"
                text: qsTr("Reset timing")
                enabled: !!dialog.video.hasTiming || dialog.video.speed !== 100
                onClicked: {
                    if (dialog.video.hasTiming)
                        editor.resetTiming()
                    else
                        editor.setClipSpeed(100)
                    dialog.selectOffset(0)
                    duration.value = 30
                }
            }
            Item { Layout.fillWidth: true }
            CutButton {
                objectName: "closeTiming"
                text: qsTr("Done")
                primary: true
                onClicked: dialog.close()
            }
        }
    }
}
