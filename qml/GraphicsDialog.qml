// SPDX-License-Identifier: GPL-3.0-or-later
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

Popup {
    id: panel
    parent: Overlay.overlay
    anchors.centerIn: parent
    width: 754
    height: Math.min(656, parent.height - 24)
    modal: true
    focus: true
    padding: 20
    closePolicy: Popup.CloseOnEscape
    background: Rectangle { radius: 12; color: "#211b2b"; border.color: "#57415e" }

    property alias guides: safe.checked
    property int original: -1
    property int local: 0
    property var draft: null
    property string error: ""
    readonly property var pose: draft ? editor.graphicPose(draft, local) : ({})
    readonly property bool keyed: !!draft && draft.keys.some(k => k.frame === local)
    readonly property int last: draft ? draft.frames - 1 : 0
    function change(field, value) {
        const copy = Object.assign({}, draft)
        copy[field] = value
        draft = copy
        local = Math.min(local, last)
        error = ""
    }
    function key(field, value) {
        const copy = Object.assign({}, pose)
        copy[field] = value
        const keys = draft.keys.filter(k => k.frame !== local)
        keys.push(copy)
        change("keys", keys.sort((a, b) => a.frame - b.frame))
    }
    function save(value) {
        if (editor.editGraphic(original, value, local))
            close()
        else
            error = "Check timing and text. Graphics can’t overlap."
    }
    onAboutToShow: {
        draft = editor.graphicAtPlayhead()
        original = draft.text.length ? draft.start : -1
        local = editor.position - draft.start
        nameField.text = draft.text
        detail.text = draft.detail
        style.currentIndex = style.find(draft.style)
        fontChoice.currentIndex = fontChoice.find(draft.font)
        mask.currentIndex = mask.find(draft.mask)
        error = ""
        nameField.forceActiveFocus()
    }
    onClosed: draft = null

    component Parameter: RowLayout {
        id: row
        required property string label
        required property string field
        property int low: 0
        property int high: 100
        Label { text: row.label; Layout.preferredWidth: 88 }
        Slider {
            Layout.fillWidth: true
            from: row.low; to: row.high; stepSize: 1
            value: panel.pose[row.field] ?? 0
            Accessible.name: row.label
            onMoved: panel.key(row.field, Math.round(value))
        }
        SpinBox {
            objectName: "graphicValue_" + row.field
            Layout.preferredHeight: 32
            Layout.preferredWidth: 114
            editable: true
            from: row.low; to: row.high
            value: panel.pose[row.field] ?? 0
            Accessible.name: row.label
            onValueModified: panel.key(row.field, value)
        }
    }

    contentItem: ColumnLayout {
        spacing: 9
        Label { text: "Motion graphics"; font.pixelSize: 20; font.weight: Font.DemiBold }
        RowLayout {
            spacing: 20
            Layout.fillHeight: true
            ColumnLayout {
                Layout.preferredWidth: 290
                Layout.fillHeight: true
                Item {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Rectangle {
                        anchors.centerIn: parent
                        readonly property real aspect: editor.vertical ? 9 / 16 : 16 / 9
                        width: Math.min(parent.width, parent.height * aspect)
                        height: width / aspect
                        gradient: Gradient {
                            GradientStop { position: 0; color: "#756687" }
                            GradientStop { position: 1; color: "#362e51" }
                        }
                        Image {
                            objectName: "graphicPreview"
                            anchors.fill: parent
                            cache: false
                            source: panel.draft ? editor.graphicPreview(panel.draft, panel.local) : ""
                        }
                        SafeGuides { visible: panel.guides }
                    }
                }
                CheckBox { id: safe; objectName: "graphicGuides"; text: "Safe margins · 5% action, 10% title" }
                Label { text: "Preview only"; color: "#b8a9c1"; Layout.leftMargin: 28 }
                RowLayout {
                    Label { text: "Frame" }
                    Slider {
                        Layout.fillWidth: true
                        Accessible.name: "Graphic frame"
                        from: 0; to: panel.last; stepSize: 1
                        value: panel.local
                        onMoved: panel.local = Math.round(value)
                    }
                    SpinBox {
                        objectName: "graphicFrame"
                        Accessible.name: "Graphic frame"
                        editable: true
                        from: 0; to: panel.last
                        value: panel.local
                        onValueModified: panel.local = value
                    }
                }
                RowLayout {
                    CutButton {
                        text: "Previous"
                        enabled: !!panel.draft && panel.draft.keys[0].frame < panel.local
                        onClicked: panel.local = panel.draft.keys.filter(k => k.frame < panel.local).pop().frame
                    }
                    CutButton {
                        Layout.fillWidth: true
                        text: panel.keyed ? "Remove key" : "Add key"
                        enabled: !!panel.draft && (panel.keyed ? panel.draft.keys.length > 1 : panel.draft.keys.length < 5000)
                        onClicked: {
                            if (panel.keyed)
                                panel.change("keys", panel.draft.keys.filter(k => k.frame !== panel.local))
                            else
                                panel.key("frame", panel.local)
                        }
                    }
                    CutButton {
                        text: "Next"
                        enabled: !!panel.draft && panel.draft.keys.some(k => k.frame > panel.local)
                        onClicked: panel.local = panel.draft.keys.find(k => k.frame > panel.local).frame
                    }
                }
            }
            ScrollView {
                Layout.fillWidth: true
                Layout.fillHeight: true
                contentWidth: availableWidth
                clip: true
                ColumnLayout {
                    width: parent.width
                    spacing: 5
                    RowLayout {
                        CutComboBox {
                            id: style
                            model: ["Lower third", "Title"]
                            Accessible.name: "Graphic style"
                            Layout.fillWidth: true
                            onActivated: panel.change("style", currentText)
                        }
                        CutComboBox {
                            id: fontChoice
                            model: ["System", "Serif", "Mono"]
                            Accessible.name: "Graphic font"
                            Layout.fillWidth: true
                            onActivated: panel.change("font", currentText)
                        }
                    }
                    TextField {
                        id: nameField
                        objectName: "graphicText"
                        placeholderTextColor: "#b8a9c1"
                        placeholderText: "Name or title"
                        maximumLength: 100
                        Layout.fillWidth: true
                        onTextChanged: if (panel.draft) panel.change("text", text)
                    }
                    TextField {
                        id: detail
                        placeholderTextColor: "#b8a9c1"
                        placeholderText: "Second line (optional)"
                        maximumLength: 100
                        Layout.fillWidth: true
                        onTextChanged: if (panel.draft) panel.change("detail", text)
                    }
                    RowLayout {
                        Label { text: "Accent"; Layout.fillWidth: true }
                        Repeater {
                            model: [["Rose", "#f0b4ca"], ["Mint", "#80cfb3"], ["Blue", "#69baff"],
                                    ["Yellow", "#ffdc40"], ["White", "#ffffff"]]
                            Button {
                                id: dot
                                required property var modelData
                                implicitWidth: 27; implicitHeight: 27
                                Accessible.name: "Accent " + modelData[0]
                                onClicked: panel.change("color", modelData[1])
                                background: Rectangle {
                                    radius: 14; color: dot.modelData[1]
                                    border.color: "#563862"
                                    border.width: panel.draft?.color === dot.modelData[1] ? 4 : 0
                                }
                            }
                        }
                    }
                    RowLayout {
                        Label { text: "Start" }
                        SpinBox {
                            editable: true
                            Accessible.name: "Start frame"
                            to: Math.max(0, editor.duration - 1)
                            value: panel.draft?.start ?? 0
                            onValueModified: panel.change("start", value)
                        }
                        Label { text: "Length" }
                        SpinBox {
                            editable: true
                            Accessible.name: "Length in frames"
                            from: panel.draft ? panel.draft.keys[panel.draft.keys.length - 1].frame + 1 : 1
                            to: Math.max(editor.duration, panel.draft?.frames ?? 1)
                            value: panel.draft?.frames ?? 1
                            onValueModified: panel.change("frames", value)
                        }
                    }
                    Label { text: "Frames at 30 fps. Length includes the last key."; color: "#b8a9c1" }
                    Label {
                        Layout.topMargin: 6
                        text: (panel.keyed ? "Keyframe" : "Interpolated") + "  ·  " + (panel.draft?.keys.length ?? 0) + " keys"
                        font.weight: Font.DemiBold
                    }
                    Label { text: "Changing a value sets a key at this frame."; color: "#b8a9c1" }
                    Parameter { label: "X (%)"; field: "x"; low: -100 }
                    Parameter { label: "Y (%)"; field: "y"; low: -100 }
                    Parameter { label: "Scale (%)"; field: "scale"; low: 25; high: 400 }
                    Parameter { label: "Rotation (°)"; field: "rotation"; low: -360; high: 360 }
                    Parameter { label: "Opacity (%)"; field: "opacity" }
                    RowLayout {
                        Label { text: "Mask"; Layout.preferredWidth: 88 }
                        CutComboBox {
                            id: mask
                            objectName: "graphicMask"
                            model: ["None", "Rectangle", "Ellipse"]
                            Layout.fillWidth: true
                            Accessible.name: "Graphic mask"
                            onActivated: panel.change("mask", currentText)
                        }
                    }
                    Parameter { label: "Width (%)"; field: "width"; visible: mask.currentIndex > 0 }
                    Parameter { label: "Height (%)"; field: "height"; visible: mask.currentIndex > 0 }
                }
            }
        }
        RowLayout {
            Layout.topMargin: 6
            CutButton { text: "Delete graphic"; visible: panel.original >= 0; onClicked: panel.save({}) }
            Label { text: panel.error; Layout.fillWidth: true; color: "#f0b4ca"; wrapMode: Text.WordWrap }
            CutButton { text: "Cancel"; onClicked: panel.close() }
            CutButton {
                text: "Apply"; primary: true
                objectName: "applyGraphic"
                enabled: nameField.text.trim().length > 0
                onClicked: { forceActiveFocus(); panel.save(panel.draft) }
            }
        }
    }
}
