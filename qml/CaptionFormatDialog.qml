// SPDX-License-Identifier: GPL-3.0-or-later
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

Popup {
    id: dialog
    parent: Overlay.overlay
    anchors.centerIn: parent
    width: 392
    modal: true
    focus: true
    padding: 20
    closePolicy: Popup.CloseOnEscape
    background: Rectangle { radius: 12; color: "#211b2b"; border.color: "#57415e" }

    readonly property bool punch: editor.captionStyle === 1
    function populate(value) {
        face.currentIndex = face.find(value.font)
        sizeControl.value = value.size
        foreground.value = value.textColor
        panelToggle.checked = value.background
        panelColor.value = value.backgroundColor
        position.currentIndex = position.find(value.position)
        alignment.currentIndex = alignment.find(value.alignment)
    }
    onAboutToShow: populate(editor.captionFormat)

    component ColorField: ColumnLayout {
        id: field
        required property string label
        required property string fallback
        required property string inputName
        property alias value: entry.text
        readonly property bool valid: entry.acceptableInput
        readonly property color resolved: valid && value !== "" ? value : fallback
        spacing: 3
        RowLayout {
            Label { text: field.label; Layout.fillWidth: true }
            Rectangle { width: 22; height: 22; radius: 5; color: field.resolved; border.color: "#98889e" }
            TextField {
                id: entry
                objectName: field.inputName
                Accessible.name: field.label + " hex value"
                placeholderText: field.fallback
                font.family: "Menlo"
                selectByMouse: true
                color: acceptableInput ? "#f6eaf6" : "#ff9696"
                Layout.preferredWidth: 112
                validator: RegularExpressionValidator { regularExpression: /^(#[a-fA-F0-9]{6})?$/ }
            }
        }
        RowLayout {
            Layout.alignment: Qt.AlignRight
            spacing: 5
            Repeater {
                model: [["White", "#ffffff"], ["Black", "#000000"], ["Yellow", "#ffdc40"],
                        ["Rose", "#f0b4ca"], ["Mint", "#80cfb3"], ["Blue", "#69baff"], ["Red", "#ff364a"]]
                delegate: Button {
                    id: dot
                    required property var modelData
                    implicitWidth: 25
                    implicitHeight: 25
                    objectName: field.inputName + modelData[0]
                    Accessible.name: field.label + " " + modelData[0]
                    ToolTip.visible: hovered
                    ToolTip.text: modelData[0]
                    onClicked: field.value = modelData[1]
                    background: Rectangle {
                        radius: 13
                        color: dot.modelData[1]
                        border.color: dot.visualFocus || dot.hovered ? "#f6eaf6" : "#98889e"
                        border.width: dot.visualFocus || dot.hovered || field.resolved == color ? 3 : 1
                    }
                }
            }
        }
    }

    contentItem: ColumnLayout {
        spacing: 10
        Label { text: "Format all captions"; font.pixelSize: 18; font.weight: Font.DemiBold }
        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 106
            radius: 6
            clip: true
            gradient: Gradient { GradientStop { position: 0; color: "#756687" } GradientStop { position: 1; color: "#362e51" } }
            Rectangle {
                width: example.implicitWidth + 16
                height: example.implicitHeight + 8
                x: alignment.currentIndex === 0 ? 12 : alignment.currentIndex === 2
                     ? parent.width - width - 12 : (parent.width - width) / 2
                y: position.currentIndex === 0 ? 8 : position.currentIndex === 2
                     ? parent.height - height - 8 : (parent.height - height) / 2
                radius: 5
                color: panelToggle.checked ? panelColor.resolved : "transparent"
                Text {
                    id: example
                    anchors.centerIn: parent
                    text: "Captions"
                    color: foreground.resolved
                    font.family: face.currentIndex === 1 ? "Georgia" : face.currentIndex === 2 ? "Menlo" : Qt.application.font.family
                    font.pixelSize: Math.round(18 * sizeControl.value / 100)
                    font.weight: dialog.punch || face.currentIndex > 0 ? Font.Bold : Font.DemiBold
                }
            }
        }
        RowLayout {
            Label { text: "Font" }
            CutComboBox {
                id: face
                objectName: "captionFont"
                Accessible.name: "Caption font"
                model: ["System", "Serif", "Mono"]
                Layout.fillWidth: true
            }
            Label { text: "Size (%)" }
            SpinBox {
                id: sizeControl
                objectName: "captionSize"
                Accessible.name: "Caption size in percent"
                from: 50
                to: 200
                stepSize: 10
            }
        }
        ColorField {
            id: foreground
            inputName: "captionTextColor"
            label: "Text color"
            fallback: dialog.punch ? "#221629" : "#ffffff"
            Layout.fillWidth: true
        }
        CheckBox { id: panelToggle; objectName: "captionBackground"; text: "Background" }
        ColorField {
            id: panelColor
            inputName: "captionBackgroundColor"
            label: "Background color"
            fallback: dialog.punch ? "#f0b4ca" : "#121118"
            Layout.fillWidth: true
            enabled: panelToggle.checked
            opacity: enabled ? 1 : 0.5
        }
        RowLayout {
            Label { text: "Position" }
            CutComboBox {
                id: position
                objectName: "captionPosition"
                Accessible.name: "Vertical position"
                model: ["Top", "Middle", "Bottom"]
                Layout.fillWidth: true
            }
            CutComboBox {
                id: alignment
                objectName: "captionAlignment"
                Accessible.name: "Horizontal position"
                model: ["Left", "Center", "Right"]
                Layout.fillWidth: true
            }
        }
        RowLayout {
            Layout.topMargin: 6
            CutButton {
                text: "Reset formatting"
                onClicked: dialog.populate({font: "System", size: 100, textColor: "", background: true,
                                            backgroundColor: "", position: "Bottom", alignment: "Center"})
            }
            Item { Layout.fillWidth: true }
            CutButton { text: "Cancel"; onClicked: dialog.close() }
            CutButton {
                objectName: "applyCaptionFormat"
                text: "Apply"
                primary: true
                enabled: foreground.valid && panelColor.valid
                onClicked: {
                    editor.setCaptionFormat({font: face.currentText, size: sizeControl.value,
                        textColor: foreground.value, background: panelToggle.checked,
                        backgroundColor: panelColor.value, position: position.currentText,
                        alignment: alignment.currentText})
                    dialog.close()
                }
            }
        }
    }
}
