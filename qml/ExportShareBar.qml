// SPDX-License-Identifier: GPL-3.0-or-later
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

Rectangle {
    id: bar
    objectName: "exportShareBar"
    color: "#211b2b"
    implicitHeight: row.implicitHeight + 20
    visible: false
    property url file
    property string fileName
    property string error
    readonly property bool dragging: handle.active

    Connections {
        target: editor
        function onStatusChanged() { bar.visible = false }
        function onVideoExported(file, fileName) {
            bar.file = file
            bar.fileName = fileName
            bar.error = ""
            bar.visible = true
        }
    }

    RowLayout {
        id: row
        anchors.fill: parent
        anchors.leftMargin: 12
        anchors.rightMargin: 8
        spacing: 8
        ColumnLayout {
            Layout.fillWidth: true
            spacing: 3
            Label {
                objectName: "exportDragFile"
                Layout.fillWidth: true
                font.weight: Font.DemiBold
                color: "#f5eaf5"
                text: qsTr("Share %1").arg(bar.fileName)
                textFormat: Text.PlainText
                elide: Text.ElideMiddle
                // Only a local drag supplies the movie. The browser URL contains no file data.
                // https://doc.qt.io/qt-6/qml-qtquick-drag.html#mimeData-attached-prop
                Drag.dragType: Drag.Automatic
                Drag.active: handle.active
                Drag.supportedActions: Qt.CopyAction
                Drag.proposedAction: Qt.CopyAction
                Drag.mimeData: ({ "text/uri-list": [bar.file.toString()] })
                DragHandler { id: handle; target: null }
                HoverHandler { cursorShape: Qt.OpenHandCursor }
            }
            Label {
                Layout.fillWidth: true
                text: bar.error || qsTr("Open a site, sign in if needed, then drag the file above into your post.")
                color: bar.error ? "#f0b4ca" : "#c2b8cf"
                wrapMode: Text.WordWrap
                font.pixelSize: 12
            }
        }
        Repeater {
            model: [
                { name: "TikTok", url: "https://www.tiktok.com/upload" },
                { name: "YouTube", url: "https://www.youtube.com/upload" },
                { name: "Instagram", url: "https://www.instagram.com/" },
                { name: "Facebook", url: "https://www.facebook.com/" },
                { name: "X", url: "https://x.com/compose/post" }
            ]
            CutButton {
                required property var modelData
                objectName: "shareTo" + modelData.name
                text: modelData.name
                Accessible.name: qsTr("Open %1 to share video").arg(text)
                shortcutHint: qsTr("Open %1 in your browser").arg(text)
                onClicked: bar.error = Qt.openUrlExternally(modelData.url)
                    ? "" : qsTr("Couldn’t open %1. Open it in your browser and select the saved file.").arg(text)
            }
        }
        CutButton {
            objectName: "dismissExportShare"
            text: qsTr("Done")
            primary: true
            onClicked: bar.visible = false
        }
    }
}
