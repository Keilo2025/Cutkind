// SPDX-License-Identifier: GPL-3.0-or-later
import QtQuick

Item {
    anchors.fill: parent
    Repeater {
        model: [0.05, 0.10]
        Rectangle {
            required property real modelData
            anchors.centerIn: parent
            width: parent.width * (1 - 2 * modelData)
            height: parent.height * (1 - 2 * modelData)
            color: "transparent"
            border.color: modelData === 0.05 ? "#bfffffff" : "#f0b4ca"
            border.width: 1
        }
    }
}
