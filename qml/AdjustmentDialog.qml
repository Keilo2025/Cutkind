// SPDX-License-Identifier: GPL-3.0-or-later
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

Popup {
    id: dialog
    objectName: "adjustmentDialog"
    parent: Overlay.overlay
    anchors.centerIn: parent
    width: 460
    modal: true
    focus: true
    padding: 20
    closePolicy: Popup.CloseOnEscape
    background: Rectangle { radius: 12; color: "#211b2b"; border.color: "#57415e" }

    readonly property var layers: editor.adjustments
    readonly property var effects: [
        { id: "mono", name: qsTr("Black & white"), amount: 100 },
        { id: "sepia", name: qsTr("Sepia"), amount: 85 },
        { id: "invert", name: qsTr("Negative"), amount: 100 }
    ]
    readonly property bool full: layers.length >= 64
    property int target: -1

    function showLayer(index) {
        if (editor.playing) editor.togglePlayback()
        loadLayer(index)
        open()
    }
    function loadLayer(index) {
        target = index
        const layer = layers[index]
        start.value = layer?.start ?? editor.position
        end.value = layer?.end ?? Math.min(editor.duration, start.value + 90)
        effect.currentIndex = layer ? effects.findIndex(entry => entry.id === layer.id) : 0
        amount.value = layer?.amount ?? effects[0].amount
    }

    component Frame: SpinBox {
        editable: true
        font.family: "Menlo"
        font.pixelSize: 12
        Layout.fillWidth: true
    }
    component Hint: Label {
        color: "#c4b4ce"
        font.pixelSize: 12
    }

    contentItem: ColumnLayout {
        spacing: 12
        RowLayout {
            Label { text: qsTr("Adjustment layers"); font.pixelSize: 18; font.weight: Font.DemiBold }
            Item { Layout.fillWidth: true }
            CutButton {
                objectName: "newAdjustment"
                text: qsTr("New at playhead")
                toolIcon: "layers"
                enabled: !dialog.full
                onClicked: dialog.loadLayer(-1)
            }
        }
        Hint {
            Layout.fillWidth: true
            wrapMode: Text.WordWrap
            text: qsTr("Layers affect the picture across cuts, in the order shown. Titles and captions stay unchanged.")
        }
        ListView {
            id: list
            visible: count > 0
            Layout.fillWidth: true
            Layout.preferredHeight: Math.min(count, 4) * 36
            model: dialog.layers
            spacing: 4
            clip: true
            ScrollBar.vertical: ScrollBar {}
            currentIndex: dialog.target
            delegate: CutButton {
                id: row
                required property int index
                required property var modelData
                objectName: "editAdjustment_" + index
                selected: index === dialog.target
                width: list.width - 12
                text: qsTr("%1.  %2  ·  %3%   ·   %4–%5 fr")
                    .arg(index + 1).arg(dialog.effects.find(entry => entry.id === row.modelData.id)?.name ?? "")
                    .arg(modelData.amount).arg(modelData.start).arg(modelData.end)
                onClicked: dialog.loadLayer(index)
            }
        }
        Label {
            text: dialog.target < 0 ? qsTr("New layer") : qsTr("Edit layer %1").arg(dialog.target + 1)
            font.weight: Font.DemiBold
            font.pixelSize: 14
        }
        RowLayout {
            CutComboBox {
                id: effect
                objectName: "adjustmentEffect"
                Layout.preferredWidth: 188
                model: dialog.effects
                textRole: "name"
                valueRole: "id"
                Accessible.name: qsTr("Adjustment effect")
                onActivated: index => amount.value = dialog.effects[index].amount
            }
            Item { Layout.fillWidth: true }
            Hint { text: qsTr("Amount (%)") }
            Frame {
                id: amount
                objectName: "adjustmentAmount"
                from: 0
                to: 100
                Layout.preferredWidth: 112
                Accessible.name: qsTr("Adjustment amount in percent")
            }
        }
        RowLayout {
            Hint { text: qsTr("Start (fr)") }
            Frame {
                id: start
                objectName: "adjustmentStart"
                from: 0
                to: Math.max(0, editor.duration - 1)
                Accessible.name: qsTr("Adjustment start frame")
            }
            Hint { text: qsTr("End (fr)") }
            Frame {
                id: end
                objectName: "adjustmentEnd"
                from: 1
                to: Math.max(1, editor.duration)
                Accessible.name: qsTr("Adjustment end frame, exclusive")
            }
        }
        Hint {
            text: start.value >= end.value ? qsTr("Choose an end frame after the start.")
                : dialog.full && dialog.target < 0 ? qsTr("Remove a layer to add another. The limit is 64.")
                : qsTr("%1 frames at 30 fps. The end frame is excluded.").arg(end.value - start.value)
        }
        RowLayout {
            CutButton {
                objectName: "removeAdjustment"
                visible: dialog.target >= 0
                toolIcon: "delete"
                Accessible.name: qsTr("Remove adjustment layer")
                shortcutHint: Accessible.name
                onClicked: { editor.removeAdjustment(dialog.target); dialog.close() }
            }
            CutButton {
                objectName: "reuseAdjustment"
                visible: dialog.target >= 0
                enabled: !dialog.full && start.value < end.value
                toolIcon: "duplicate"
                text: qsTr("Reuse here")
                shortcutHint: qsTr("Copy these settings and duration to the playhead.")
                onClicked: {
                    forceActiveFocus()
                    const until = Math.min(editor.duration, editor.position + end.value - start.value)
                    editor.setAdjustment(-1, editor.position, until, effect.currentValue, amount.value)
                    dialog.close()
                }
            }
            Item { Layout.fillWidth: true }
            CutButton {
                objectName: "cancelAdjustment"
                text: qsTr("Cancel")
                onClicked: dialog.close()
            }
            CutButton {
                objectName: "applyAdjustment"
                text: dialog.target < 0 ? qsTr("Add layer") : qsTr("Apply")
                primary: true
                enabled: start.value < end.value && (dialog.target >= 0 || !dialog.full)
                onClicked: {
                    forceActiveFocus()
                    editor.setAdjustment(dialog.target, start.value, end.value, effect.currentValue, amount.value)
                    dialog.close()
                }
            }
        }
    }
}
