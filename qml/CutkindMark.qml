// SPDX-License-Identifier: GPL-3.0-or-later
import QtQuick

Item {
    id: mark
    required property color rose
    implicitWidth: 25
    implicitHeight: 24
    Rectangle { x: 3; y: 2; width: 7; height: 20; radius: 2; rotation: 28; color: mark.rose }
    Rectangle { x: 12; y: 2; width: 7; height: 13; radius: 2; rotation: 28; color: "#bba8ee" }
    Rectangle { x: 16; y: 16; width: 6; height: 6; radius: 2; color: "#81c8ae" }
}
