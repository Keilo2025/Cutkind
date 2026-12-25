// SPDX-License-Identifier: GPL-3.0-or-later
import QtQuick
import QtQuick.Controls

MenuItem {
    id: row
    hoverEnabled: true
    // Qt Basic paints the label, checkmark and arrow with windowText.
    palette.light: "#f0b4ca"
    palette.midlight: "#d998ad"
    readonly property color ink: highlighted || down ? "#20122d" : enabled ? "#f6eaf6" : "#bcacc4"
    palette.windowText: ink

    // Qt 6.12 creates a separate shortcut label that keeps its initial color.
    Component.onCompleted: {
        const shortcut = contentItem.children.find(child => child.objectName === "shortcutLabel")
        if (shortcut)
            shortcut.color = Qt.binding(() => row.ink)
    }
}
