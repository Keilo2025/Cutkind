// SPDX-License-Identifier: GPL-3.0-or-later
pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

Dialog {
    id: guide
    objectName: "helpDialog"
    parent: Overlay.overlay
    anchors.centerIn: parent
    modal: true
    focus: true
    header: null
    padding: 20
    width: Math.min(parent.width - 44, 1060)
    height: Math.min(parent.height - 44, 780)
    background: Rectangle { radius: 12; color: "#211b2b"; border.color: "#57415e" }

    readonly property var topics: helpTopics.map(t => ({
        id: t.id, title: t.title, caption: t.caption, image: t.image.mac || t.image.all,
        steps: t.steps.map(s => s.mac || s.all).filter(s => !!s)
    }))
    readonly property var results: {
        const query = search.text.trim().toLowerCase()
        return topics.filter(t => [t.title, t.caption, ...t.steps].some(s => s.toLowerCase().includes(query)))
    }
    readonly property var topic: results[topicList.currentIndex] || results[0] || null
    readonly property string topicId: topic?.id || ""
    readonly property color rose: "#f0b4ca"
    readonly property color muted: "#c9bcd1"
    onOpened: search.forceActiveFocus()
    onTopicIdChanged: article.contentY = 0
    Shortcut { sequences: [StandardKey.Close]; enabled: guide.visible && !viewer.visible; onActivated: guide.close() }

    contentItem: ColumnLayout {
        spacing: 14
        RowLayout {
            spacing: 12
            CutkindMark { rose: guide.rose }
            Label { text: qsTr("Cutkind Help"); font.pixelSize: 22; font.weight: Font.DemiBold }
            Item { Layout.fillWidth: true }
            CutButton { objectName: "closeHelp"; text: qsTr("Done"); onClicked: guide.close() }
        }
        RowLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 20
            ColumnLayout {
                Layout.minimumWidth: 264
                Layout.maximumWidth: 264
                Layout.fillHeight: true
                spacing: 12
                TextField {
                    id: search
                    objectName: "helpSearch"
                    Layout.fillWidth: true
                    placeholderText: qsTr("Search topics and steps")
                    placeholderTextColor: guide.muted
                    Accessible.name: placeholderText
                    padding: 10
                    color: "#f5eaf5"
                    background: Rectangle {
                        radius: 6
                        color: "#15121c"
                        border.color: search.activeFocus ? guide.rose : "#57415e"
                    }
                    onTextChanged: topicList.currentIndex = 0
                    Keys.onDownPressed: topicList.incrementCurrentIndex()
                    Keys.onUpPressed: topicList.decrementCurrentIndex()
                    onAccepted: article.forceActiveFocus()
                }
                ListView {
                    id: topicList
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    model: guide.results
                    clip: true
                    spacing: 3
                    keyNavigationWraps: false
                    ScrollBar.vertical: ScrollBar {}
                    delegate: Button {
                        id: row
                        required property var modelData
                        required property int index
                        width: ListView.view.width - 10
                        padding: 10
                        hoverEnabled: true
                        text: modelData.title
                        readonly property bool active: ListView.isCurrentItem || hovered || down
                        background: Rectangle {
                            radius: 6
                            color: row.down ? "#d998ad" : row.active ? guide.rose : "transparent"
                            border.color: row.visualFocus ? "white" : "transparent"
                        }
                        contentItem: Label {
                            text: row.text
                            color: row.active ? "#20122d" : "#f5eaf5"
                            font.pixelSize: 14
                            font.weight: row.ListView.isCurrentItem ? Font.Bold : Font.Medium
                            wrapMode: Text.WordWrap
                        }
                        onClicked: ListView.view.currentIndex = row.index
                        Keys.onReturnPressed: clicked()
                    }
                }
            }
            Rectangle { Layout.fillHeight: true; implicitWidth: 1; color: "#49394f" }
            Flickable {
                id: article
                objectName: "helpArticle"
                clip: true
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.preferredWidth: 680
                contentWidth: width
                contentHeight: body.implicitHeight
                boundsBehavior: Flickable.StopAtBounds
                ScrollBar.vertical: ScrollBar {}
                function scrollBy(delta) {
                    contentY = Math.max(0, Math.min(contentHeight - height, contentY + delta))
                }
                Keys.onDownPressed: scrollBy(48)
                Keys.onUpPressed: scrollBy(-48)
                Keys.onPressed: event => {
                    if (event.key === Qt.Key_PageDown || event.key === Qt.Key_PageUp) {
                        scrollBy((height - 40) * (event.key === Qt.Key_PageDown ? 1 : -1))
                        event.accepted = true
                    }
                }
                ColumnLayout {
                    id: body
                    width: article.width - 18
                    spacing: 14
                    Label {
                        Layout.fillWidth: true
                        text: guide.topic?.title || (guide.topics.length ? qsTr("No matching topics") : qsTr("Guide unavailable"))
                        wrapMode: Text.WordWrap
                        font.pixelSize: 23
                        font.weight: Font.DemiBold
                    }
                    Repeater {
                        model: guide.topic?.steps || []
                        delegate: RowLayout {
                            id: step
                            required property string modelData
                            required property int index
                            Layout.fillWidth: true
                            spacing: 10
                            Label {
                                Layout.preferredWidth: 18
                                Layout.alignment: Qt.AlignTop
                                text: step.index + 1
                                font.weight: Font.Bold
                                font.pixelSize: 15
                                color: guide.rose
                            }
                            Label {
                                Layout.fillWidth: true
                                text: step.modelData
                                font.pixelSize: 15
                                wrapMode: Text.WordWrap
                            }
                        }
                    }
                    Button {
                        id: enlarge
                        objectName: "helpEnlarge"
                        visible: !!guide.topic
                        Layout.fillWidth: true
                        Layout.preferredHeight: Math.min(width * 0.65, 325)
                        padding: 2
                        Accessible.name: qsTr("Enlarge screenshot")
                        hoverEnabled: true
                        background: Rectangle {
                            color: "#15121c"; radius: 6
                            border.color: enlarge.hovered || enlarge.visualFocus ? guide.rose : "#57415e"
                        }
                        contentItem: Image {
                            id: shot
                            objectName: "helpScreenshot"
                            source: guide.visible && guide.topic ? "qrc:/cutkind/help/" + guide.topic.image + ".png" : ""
                            fillMode: Image.PreserveAspectFit
                            mipmap: true
                        }
                        onClicked: viewer.open()
                        Keys.onReturnPressed: clicked()
                    }
                    Label {
                        visible: !!guide.topic
                        text: guide.topic?.caption || ""
                        Layout.fillWidth: true
                        color: guide.muted
                        wrapMode: Text.WordWrap
                    }
                    CutButton {
                        visible: !!guide.topic
                        text: qsTr("Enlarge screenshot")
                        onClicked: viewer.open()
                    }
                }
            }
        }
    }

    Dialog {
        id: viewer
        objectName: "helpViewer"
        parent: Overlay.overlay
        anchors.centerIn: parent
        modal: true
        focus: true
        width: parent.width - 24
        height: parent.height - 24
        padding: 12
        background: Rectangle { color: "#15121c"; radius: 10 }
        contentItem: ColumnLayout {
            RowLayout {
                Label {
                    Layout.fillWidth: true
                    text: guide.topic?.title || ""
                    font.pixelSize: 18
                }
                CutButton { text: qsTr("Back to steps"); onClicked: viewer.close() }
            }
            ScrollView {
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true
                Image { source: viewer.visible ? shot.source : "" }
            }
        }
    }
}
