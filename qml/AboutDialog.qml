// SPDX-License-Identifier: GPL-3.0-or-later
pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

Dialog {
    id: about
    required property color rose
    required property color muted
    objectName: "aboutDialog"
    title: qsTr("About Cutkind")
    header: null
    parent: Overlay.overlay
    anchors.centerIn: parent
    width: 472
    padding: 24
    modal: true
    focus: true
    background: Rectangle { radius: 12; color: about.palette.window; border.color: "#57415e" }

    Shortcut {
        sequences: [StandardKey.Close]
        enabled: about.visible
        onActivated: about.close()
    }

    component LinkRow: Button {
        id: link
        required property url destination
        required property string detail
        Layout.fillWidth: true
        padding: 6
        hoverEnabled: true
        focusPolicy: Qt.StrongFocus
        Accessible.role: Accessible.Link
        Accessible.description: detail
        HoverHandler { cursorShape: Qt.PointingHandCursor }
        ToolTip.visible: hovered
        ToolTip.delay: 600
        ToolTip.text: destination.toString()
        onClicked: Qt.openUrlExternally(destination)
        Keys.onReturnPressed: clicked()
        Keys.onEnterPressed: clicked()
        background: Rectangle {
            radius: 5
            color: link.down || link.hovered ? about.palette.button : "transparent"
            border.width: link.visualFocus ? 1 : 0
            border.color: about.rose
        }
        contentItem: RowLayout {
            spacing: 10
            Label {
                Layout.preferredWidth: 106
                text: link.text
                color: about.rose
                font.weight: Font.DemiBold
                font.underline: link.hovered || link.visualFocus
            }
            Label {
                Layout.fillWidth: true
                text: link.detail
                color: about.muted
                wrapMode: Text.Wrap
            }
            ToolIcon { name: "external"; ink: about.rose }
        }
    }

    contentItem: ColumnLayout {
        spacing: 2
        RowLayout {
            Layout.leftMargin: 6
            spacing: 14
            CutkindMark {
                rose: about.rose
                scale: 1.6
                Layout.margins: 8
            }
            ColumnLayout {
                spacing: 0
                Label {
                    text: qsTr("Cutkind - A Tharatech Venture App")
                    font.pixelSize: 20
                    font.weight: Font.DemiBold
                }
                Label {
                    text: qsTr("Version %1").arg(Qt.application.version)
                    color: about.muted
                }
            }
        }
        Label {
            Layout.fillWidth: true
            Layout.margins: 6
            Layout.topMargin: 12
            text: qsTr("Trim clips, add captions and export videos offline. Your footage stays on your device, and Cutkind never adds a watermark.")
            wrapMode: Text.WordWrap
        }
        LinkRow {
            objectName: "aboutWebsite"
            text: qsTr("Website")
            detail: "tharatech.io"
            destination: "https://tharatech.io/"
        }
        LinkRow {
            objectName: "aboutSupport"
            text: qsTr("Email support")
            detail: "info@tharatech.io"
            destination: "mailto:info@tharatech.io"
        }
        Rectangle { Layout.fillWidth: true; Layout.margins: 8; implicitHeight: 1; color: "#57415e" }
        Label {
            Layout.margins: 6
            text: qsTr("Other apps by Tharatech")
            font.pixelSize: 16
            font.weight: Font.DemiBold
        }
        LinkRow {
            objectName: "aboutDaira"
            text: "Daira"
            detail: qsTr("Family calendars, chores and meals")
            destination: "https://tharatech.io/daira/"
        }
        LinkRow {
            objectName: "aboutReefDiary"
            text: "ReefDiary"
            detail: qsTr("Aquarium care and water quality")
            destination: "https://reefdiary.io/"
        }
        LinkRow {
            objectName: "aboutMoneyDiary"
            text: "MoneyDiary"
            detail: qsTr("Budgets and spending")
            destination: "https://moneydiary.io/"
        }
        LinkRow {
            objectName: "aboutKira"
            text: "Kira CRM"
            detail: qsTr("Customers, deals and follow-ups")
            destination: "https://kiracrm.io/"
        }
        CutButton {
            objectName: "closeAbout"
            Layout.alignment: Qt.AlignRight
            Layout.topMargin: 12
            Layout.preferredWidth: 86
            text: qsTr("Close")
            primary: true
            onClicked: about.close()
        }
    }
}
