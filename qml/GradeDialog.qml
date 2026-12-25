// SPDX-License-Identifier: GPL-3.0-or-later
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Dialogs as Dialogs

Popup {
    id: dialog
    parent: Overlay.overlay
    anchors.centerIn: parent
    width: Math.min(820, parent.width - 30)
    height: Math.min(640, parent.height - 30)
    modal: true
    focus: true
    padding: 20
    closePolicy: Popup.CloseOnEscape
    background: Rectangle { radius: 12; color: "#211b2b"; border.color: "#57415e" }

    property var grade: ({})
    property int revision: 0
    property string problem
    property bool available: false
    function change(key, value) {
        grade[key] = value
        gradeChanged()
        refresh.restart()
    }
    function removeCube() {
        editor.loadCube("")
        change("name", "")
        change("intensity", 100)
    }
    onAboutToShow: {
        grade = editor.beginGrade()
        problem = ""
        available = false
        refresh.restart()
    }
    Timer {
        id: refresh
        interval: 20
        onTriggered: {
            dialog.available = editor.updateGrade(dialog.grade, scopes.currentIndex === 1, false)
            dialog.revision++
        }
    }
    Dialogs.FileDialog {
        id: picker
        title: qsTr("Import 3D LUT")
        nameFilters: ["3D LUT (*.cube *.CUBE)"]
        onAccepted: {
            const name = editor.loadCube(selectedFile)
            dialog.problem = name ? "" : qsTr("Choose a valid 2–65 point 3D .cube with a 0–1 domain, up to 16 MB.")
            if (name) dialog.change("name", name)
        }
    }
    component Parameter: RowLayout {
        id: row
        required property string label
        required property string key
        property int low: 0
        property int high: 100
        Label { text: row.label; Layout.preferredWidth: 88 }
        Slider {
            objectName: "grade_" + row.key
            Accessible.name: row.label
            Layout.fillWidth: true
            from: row.low; to: row.high; stepSize: 1
            value: dialog.grade[row.key] ?? row.low
            onMoved: dialog.change(row.key, Math.round(value))
        }
        Label {
            Layout.preferredWidth: 56
            horizontalAlignment: Text.AlignRight
            text: row.key === "ev" ? ((dialog.grade.ev || 0) / 10).toFixed(1) + " EV" : dialog.grade[row.key] ?? 0
        }
    }
    component Wheel: Item {
        id: dial
        required property bool balance
        Layout.preferredWidth: 112
        Layout.preferredHeight: 134
        Canvas {
            width: 112; height: 112
            onPaint: {
                const c = getContext("2d")
                c.reset()
                for (let i = 0; i < 360; ++i) {
                    const a = i * Math.PI / 180
                    c.beginPath()
                    c.arc(56, 56, 47, a, a + 0.024)
                    c.lineWidth = 13
                    const v = 0.5 + 0.46 * Math.sin(a)
                    const brightness = 0.5 + 0.46 * Math.cos(a)
                    c.strokeStyle = dial.balance
                        ? Qt.rgba(0.65 + 0.32 * Math.cos(a) - 0.18 * Math.sin(a), v, 0.65 - 0.32 * Math.cos(a) - 0.18 * Math.sin(a), 1)
                        : Qt.rgba(brightness, brightness, brightness, 1)
                    c.stroke()
                }
            }
        }
        Label {
            anchors.bottom: parent.bottom
            anchors.horizontalCenter: parent.horizontalCenter
            text: dial.balance ? qsTr("White balance") : qsTr("Exposure (EV)")
            color: "#d4c7d9"
        }
        Rectangle {
            width: 13; height: 13; radius: 7; border.width: 2; border.color: "white"; color: "#452641"
            readonly property real angle: ((dialog.grade.ev || 0) / 30 * 0.75 - 0.5) * Math.PI
            x: 49.5 + (dial.balance ? (dialog.grade.temperature || 0) * 0.45 : 47 * Math.cos(angle))
            y: 49.5 + (dial.balance ? -(dialog.grade.tint || 0) * 0.45 : 47 * Math.sin(angle))
        }
        MouseArea {
            width: 112; height: 112
            function drag(x, y) {
                const dx = x - 56, dy = y - 56
                if (dial.balance) {
                    dialog.change("temperature", Math.round(Math.max(-100, Math.min(100, dx / 0.45))))
                    dialog.change("tint", Math.round(Math.max(-100, Math.min(100, -dy / 0.45))))
                } else if (dx * dx + dy * dy > 100) {
                    dialog.change("ev", Math.round(Math.max(-30, Math.min(30, Math.atan2(dx, -dy) * 40 / Math.PI))))
                }
            }
            onPressed: mouse => drag(mouse.x, mouse.y)
            onPositionChanged: mouse => { if (pressed) drag(mouse.x, mouse.y) }
            onDoubleClicked: {
                if (dial.balance) { dialog.change("temperature", 0); dialog.change("tint", 0) }
                else dialog.change("ev", 0)
            }
        }
    }
    contentItem: ColumnLayout {
        spacing: 12
        Label { text: qsTr("Color correction & grading"); font.pixelSize: 18; font.bold: true }
        RowLayout {
            spacing: 20
            Layout.fillHeight: true
            ColumnLayout {
                Layout.fillWidth: true
                Layout.preferredWidth: 370
                Layout.minimumWidth: 200
                Rectangle {
                    Layout.fillWidth: true; Layout.fillHeight: true; color: "#110f16"; radius: 8
                    Image {
                        anchors.fill: parent
                        cache: false
                        source: dialog.available ? "image://cutkind/graded/" + dialog.revision : ""
                        fillMode: Image.PreserveAspectFit
                    }
                    Label { anchors.centerIn: parent; visible: !dialog.available; text: qsTr("Frame unavailable") }
                }
                CutComboBox {
                    id: scopes
                    Layout.fillWidth: true
                    model: [qsTr("RGB histogram"), qsTr("Luma waveform")]
                    onActivated: refresh.restart()
                }
                Image {
                    Layout.fillWidth: true; Layout.preferredHeight: 108
                    cache: false
                    source: dialog.available ? "image://cutkind/scope/" + dialog.revision : ""
                }
                Label { text: qsTr("Selected clip  ·  Before transitions and captions"); color: "#b8a9c1"; font.pixelSize: 11 }
            }
            ScrollView {
                id: scroll
                Layout.preferredWidth: 360
                Layout.fillHeight: true
                contentWidth: availableWidth
                clip: true
                ColumnLayout {
                    width: scroll.availableWidth - 14
                    spacing: 8
                    RowLayout {
                        Layout.alignment: Qt.AlignHCenter; spacing: 34
                        Wheel { balance: false }
                        Wheel { balance: true }
                    }
                    Parameter { label: qsTr("Exposure"); key: "ev"; low: -30; high: 30 }
                    Parameter { label: qsTr("Temperature"); key: "temperature"; low: -100 }
                    Parameter { label: qsTr("Tint"); key: "tint"; low: -100 }
                    RowLayout {
                        CutButton { text: qsTr("Import LUT"); onClicked: picker.open() }
                        Label { text: dialog.grade.name || qsTr("No LUT"); elide: Text.ElideMiddle; Layout.fillWidth: true }
                        CutButton { text: qsTr("Remove"); visible: !!dialog.grade.name; onClicked: dialog.removeCube() }
                    }
                    Parameter { label: qsTr("LUT mix"); key: "intensity"; visible: !!dialog.grade.name }
                    Label { text: qsTr("Tonal range"); font.bold: true }
                    CutComboBox {
                        Layout.fillWidth: true
                        model: [qsTr("All"), qsTr("Shadows"), qsTr("Midtones"), qsTr("Highlights")]
                        currentIndex: dialog.grade.target ?? 0
                        onActivated: dialog.change("target", currentIndex)
                    }
                    Label { text: qsTr("Mask"); font.bold: true }
                    CutComboBox {
                        Layout.fillWidth: true
                        model: [qsTr("None"), qsTr("Ellipse"), qsTr("Rectangle")]
                        currentIndex: dialog.grade.mask ?? 0
                        onActivated: dialog.change("mask", currentIndex)
                    }
                    ColumnLayout {
                        visible: !!dialog.grade.mask
                        Parameter { label: qsTr("Center X"); key: "centerX" }
                        Parameter { label: qsTr("Center Y"); key: "centerY" }
                        Parameter { label: qsTr("Width"); key: "width"; low: 1 }
                        Parameter { label: qsTr("Height"); key: "height"; low: 1 }
                        Parameter { label: qsTr("Feather"); key: "feather" }
                        CheckBox { text: qsTr("Invert mask"); checked: !!dialog.grade.invert; onClicked: dialog.change("invert", checked) }
                    }
                }
            }
        }
        Label { text: dialog.problem; visible: text.length > 0; color: "#f0b4ca" }
        RowLayout {
            CutButton {
                text: qsTr("Reset")
                onClicked: {
                    dialog.removeCube()
                    dialog.grade = {ev:0, temperature:0, tint:0, target:0, mask:0, centerX:50, centerY:50,
                                    width:50, height:50, feather:20, invert:false, intensity:100, name:""}
                    dialog.problem = ""
                }
            }
            Item { Layout.fillWidth: true }
            CutButton { text: qsTr("Cancel"); onClicked: dialog.close() }
            CutButton {
                objectName: "applyGrade"
                text: qsTr("Apply")
                onClicked: {
                    if (editor.updateGrade(dialog.grade, false, true)) dialog.close()
                    else dialog.problem = qsTr("Couldn’t apply this grade. Check the selected clip.")
                }
            }
        }
    }
}
