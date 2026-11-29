// SPDX-License-Identifier: GPL-3.0-or-later
import QtQuick
import QtQuick.Controls

Button {
    id: control
    property bool primary: false
    property bool selected: false
    property bool quiet: false
    property string toolIcon: ""
    property string shortcutHint: ""
    ToolTip.visible: hovered && shortcutHint.length > 0
    ToolTip.delay: 500
    ToolTip.text: shortcutHint
    readonly property color foreground: !enabled ? "#777184" : primary ? "#20122d" : "#f1eaf4"
    implicitHeight: 32
    leftPadding: 11
    rightPadding: 11
    hoverEnabled: true
    contentItem: Item {
        id: content
        readonly property bool hasIcon: control.toolIcon.length > 0
        readonly property bool hasLabel: control.text.length > 0
        readonly property int iconWidth: hasIcon ? glyph.implicitWidth + (hasLabel ? 6 : 0) : 0
        readonly property int labelWidth: hasLabel ? Math.ceil(metrics.advanceWidth) + 2 : 0
        implicitWidth: iconWidth + labelWidth
        implicitHeight: Math.max(label.implicitHeight, hasIcon ? glyph.implicitHeight : 0)

        TextMetrics { id: metrics; font: label.font; text: control.text }
        Row {
            anchors.centerIn: parent
            spacing: content.hasLabel && content.hasIcon ? 6 : 0
            ToolIcon {
                id: glyph
                visible: content.hasIcon
                width: implicitWidth
                height: implicitHeight
                anchors.verticalCenter: parent.verticalCenter
                name: control.toolIcon
                ink: control.foreground
            }
            Text {
                id: label
                visible: content.hasLabel
                width: Math.max(0, Math.min(content.labelWidth, content.width - content.iconWidth))
                anchors.verticalCenter: parent.verticalCenter
                text: control.text
                font.family: "Avenir Next"
                font.pixelSize: 13
                font.weight: Font.DemiBold
                color: control.foreground
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter
                elide: Text.ElideRight
            }
        }
    }
    background: Rectangle {
        radius: 5
        color: !control.enabled ? "#211d2a"
            : control.primary ? (control.down ? "#d998ad" : control.hovered ? "#ffd3e2" : "#f0b4ca")
            : control.selected ? "#503854"
            : control.down ? "#26212f" : control.hovered ? "#3a3145"
            : control.quiet ? "transparent" : "#292335"
        border.width: control.visualFocus || control.selected ? 1 : 0
        border.color: "#f0b4ca"
    }
}
