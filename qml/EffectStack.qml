// SPDX-License-Identifier: GPL-3.0-or-later
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

ColumnLayout {
    id: stack
    required property var entries
    required property bool inside
    spacing: 6

    Repeater {
        model: stack.entries
        Rectangle {
            id: row
            required property int index
            required property var modelData
            readonly property var current: modelData.keyCount > 0
                ? editor.effectAtFrame(index, editor.position) : modelData
            Layout.fillWidth: true
            implicitHeight: controls.implicitHeight + 12
            color: "#2c2336"
            radius: 6
            ColumnLayout {
                id: controls
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: 6
                spacing: 2
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 1
                    CheckBox {
                        objectName: "effectEnabled" + row.index
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        checked: row.modelData.enabled
                        text: row.modelData.name
                        padding: 1
                        font.pixelSize: 12
                        onClicked: editor.updateEffect(row.index, row.modelData.amount, checked)
                    }
                    component ActionButton: CutButton {
                        implicitHeight: 25
                        Layout.preferredWidth: 24
                        leftPadding: 3
                        rightPadding: 3
                        quiet: true
                        Accessible.name: shortcutHint
                    }
                    ActionButton {
                        objectName: "effectUp" + row.index
                        toolIcon: "up"
                        enabled: row.index > 0
                        shortcutHint: qsTr("Move effect up")
                        onClicked: editor.moveEffect(row.index, row.index - 1)
                    }
                    ActionButton {
                        objectName: "effectDown" + row.index
                        toolIcon: "down"
                        enabled: row.index < stack.entries.length - 1
                        shortcutHint: qsTr("Move effect down")
                        onClicked: editor.moveEffect(row.index, row.index + 1)
                    }
                    ActionButton {
                        objectName: "effectRemove" + row.index
                        toolIcon: "delete"
                        shortcutHint: qsTr("Remove effect")
                        onClicked: editor.removeEffect(row.index)
                    }
                }
                RowLayout {
                    Layout.fillWidth: true
                    visible: row.modelData.minimum !== row.modelData.maximum
                    enabled: row.modelData.enabled && (!row.modelData.keyCount || stack.inside)
                    spacing: 3
                    Slider {
                        id: amount
                        objectName: "effectAmount" + row.index
                        Layout.fillWidth: true
                        Layout.minimumWidth: 50
                        from: row.modelData.minimum
                        to: row.modelData.maximum
                        stepSize: 1
                        snapMode: Slider.SnapAlways
                        value: row.current.amount ?? row.modelData.amount
                        Accessible.name: row.modelData.name
                        // Rebuilding the MLT timeline once per drag also keeps undo atomic.
                        onPressedChanged: {
                            if (!pressed && row.index >= 0 && value !== row.current.amount)
                                editor.updateEffect(row.index, Math.round(value), true)
                        }
                        onMoved: {
                            if (!pressed && row.index >= 0)
                                editor.updateEffect(row.index, Math.round(value), true)
                        }
                    }
                    Label {
                        Layout.preferredWidth: row.modelData.audio ? 62 : 40
                        horizontalAlignment: Text.AlignRight
                        font.pixelSize: 11
                        text: Math.round(amount.value) + (row.modelData.unit || "")
                    }
                    ActionButton {
                        objectName: "effectKey" + row.index
                        visible: !row.modelData.audio
                        enabled: stack.inside
                        selected: !!row.current.keyed
                        toolIcon: selected ? "removeKey" : "addKey"
                        shortcutHint: selected ? qsTr("Remove key at playhead") : qsTr("Add key at playhead")
                        onClicked: editor.toggleEffectKey(row.index)
                    }
                    ActionButton {
                        objectName: "effectReset" + row.index
                        toolIcon: "undo"
                        shortcutHint: qsTr("Reset amount")
                        enabled: row.current.amount !== row.modelData.initial
                        onClicked: editor.updateEffect(row.index, row.modelData.initial, true)
                    }
                }
                RowLayout {
                    visible: row.modelData.keyCount > 0
                    Layout.fillWidth: true
                    ActionButton {
                        enabled: row.current.previous >= 0
                        toolIcon: "previous"
                        shortcutHint: qsTr("Previous effect key")
                        onClicked: editor.seek(row.current.previous)
                    }
                    Label {
                        Layout.fillWidth: true
                        horizontalAlignment: Text.AlignHCenter
                        text: qsTr("Keys · %1").arg(row.modelData.keyCount)
                        color: "#efb3cb"
                        font.pixelSize: 11
                    }
                    ActionButton {
                        enabled: row.current.next >= 0
                        toolIcon: "next"
                        shortcutHint: qsTr("Next effect key")
                        onClicked: editor.seek(row.current.next)
                    }
                }
            }
        }
    }
}
