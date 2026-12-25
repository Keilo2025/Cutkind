// SPDX-License-Identifier: GPL-3.0-or-later
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

Popup {
    id: browser
    required property var selectedClip
    property bool transitions: false
    property string group: ""
    readonly property bool canApply: !transitions || editor.crossfadeLimit > 0
    readonly property var entries: transitions ? editor.transitionLibrary :
        editor.effectLibrary.filter(entry => entry.audio
            ? selectedClip.supportsAudio
            : selectedClip.kind !== "Audio")
    readonly property var groups: {
        const result = [""]
        for (const entry of entries)
            if (!result.includes(entry.group)) result.push(entry.group)
        return result
    }
    readonly property var results: {
        const query = search.text.trim().toLowerCase()
        return entries.filter(entry => (!group || entry.group === group)
            && (entry.name + " " + entry.group + " " + entry.id).toLowerCase().includes(query))
    }
    readonly property string thumbnail: (selectedClip.thumbnail || "").split("/").pop()
    readonly property string previous: (selectedClip.previousThumbnail || "").split("/").pop()
    readonly property var curves: [qsTr("Linear"), qsTr("Smooth"), qsTr("Ease in"), qsTr("Ease out")]

    function browse(cuts, frames) {
        transitions = cuts
        group = ""
        search.clear()
        lengthField.value = frames
        curve.currentIndex = selectedClip.easing || 0
        grid.positionViewAtBeginning()
        open()
        search.forceActiveFocus()
    }

    function apply(entry) {
        if (!canApply || !entry) return
        close()
        if (transitions)
            editor.setClipTransition(lengthField.value, entry.id, curve.currentIndex)
        else
            editor.addEffect(entry.id)
    }

    objectName: "effectBrowser"
    parent: Overlay.overlay
    anchors.centerIn: parent
    width: Math.min(840, parent.width - 48)
    height: Math.min(578, parent.height - 48)
    modal: true
    focus: true
    padding: 20
    background: Rectangle { radius: 12; color: "#211b2b"; border.color: "#57415e" }

    contentItem: ColumnLayout {
        spacing: 14
        RowLayout {
            Layout.fillWidth: true
            spacing: 14
            Label {
                text: browser.transitions ? qsTr("Transitions") : qsTr("Add effect")
                font.pixelSize: 21
                font.weight: Font.DemiBold
            }
            Label {
                text: browser.selectedClip.name || ""
                textFormat: Text.PlainText
                Layout.fillWidth: true
                elide: Text.ElideMiddle
                color: "#baabc4"
            }
            TextField {
                id: search
                objectName: "librarySearch"
                Layout.preferredWidth: 214
                placeholderText: browser.transitions ? qsTr("Search transitions") : qsTr("Search effects")
                placeholderTextColor: "#baaac5"
                color: "#f6eaf6"
                Accessible.name: placeholderText
                selectByMouse: true
                onAccepted: browser.apply(browser.results[0])
            }
            CutButton {
                objectName: "closeLibrary"
                quiet: true
                toolIcon: "close"
                Accessible.name: qsTr("Close library")
                onClicked: browser.close()
            }
        }
        Rectangle { Layout.fillWidth: true; height: 1; color: "#45364f" }
        RowLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 14
            ColumnLayout {
                Layout.preferredWidth: 136
                Layout.maximumWidth: 136
                Layout.minimumWidth: 136
                Layout.alignment: Qt.AlignTop
                spacing: 3
                Repeater {
                    model: browser.groups
                    CutButton {
                        required property string modelData
                        text: modelData || qsTr("All")
                        Layout.fillWidth: true
                        selected: browser.group === modelData
                        quiet: true
                        onClicked: {
                            browser.group = modelData
                            grid.positionViewAtBeginning()
                        }
                    }
                }
            }
            GridView {
                id: grid
                Layout.preferredWidth: 640
                Layout.fillWidth: true
                Layout.fillHeight: true
                model: browser.visible ? browser.results : []
                cellWidth: (width - 10) / 4
                cellHeight: 124
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                ScrollBar.vertical: ScrollBar {}
                Label {
                    anchors.centerIn: parent
                    visible: !grid.count
                    text: qsTr("No matches. Try a different search or category.")
                    color: "#b8a9c1"
                }
                delegate: Item {
                    id: tile
                    required property var modelData
                    width: grid.cellWidth
                    height: grid.cellHeight
                    readonly property bool sample: browser.transitions || (!modelData.audio && browser.thumbnail.length > 0)
                    property int tick: 12
                    // The tile can still preview a transition when its Apply button is disabled.
                    HoverHandler { id: previewHover }
                    Timer {
                        running: tile.sample && previewHover.hovered
                        interval: 50
                        repeat: true
                        onTriggered: tile.tick = (tile.tick + 2) % 32
                        onRunningChanged: tile.tick = running ? 0 : 12
                    }
                    Button {
                        id: pick
                        objectName: "pick_" + tile.modelData.id
                        anchors.fill: parent
                        anchors.margins: 4
                        hoverEnabled: true
                        enabled: browser.canApply
                        Accessible.name: tile.modelData.name
                        padding: 5
                        onClicked: browser.apply(tile.modelData)
                        background: Rectangle {
                            radius: 7
                            color: pick.hovered ? "#48314e" : "#302638"
                            border.color: pick.hovered || pick.visualFocus
                                || (browser.transitions && browser.selectedClip.crossfade
                                    && tile.modelData.id === browser.selectedClip.mixStyle)
                                ? "#f0b4ca" : "#42334e"
                        }
                        contentItem: ColumnLayout {
                            spacing: 4
                            Rectangle {
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                color: "#18131f"
                                radius: 4
                                Image {
                                    anchors.fill: parent
                                    fillMode: Image.PreserveAspectFit
                                    source: !tile.sample ? "" : "image://cutkind/"
                                        + (browser.transitions ? "transition/" : "effect/")
                                        + tile.modelData.id + "/" + tile.tick + "/" + browser.thumbnail
                                        + (browser.transitions ? "/" + browser.previous : "")
                                    cache: false
                                }
                                ToolIcon {
                                    visible: !tile.sample
                                    anchors.centerIn: parent
                                    width: 30; height: 30
                                    name: tile.modelData.audio ? "audio" : "effects"
                                    ink: "#efb3cb"
                                }
                            }
                            Label {
                                Layout.fillWidth: true
                                Layout.preferredHeight: 21
                                text: tile.modelData.name
                                font.pixelSize: 12
                                font.weight: Font.DemiBold
                                horizontalAlignment: Text.AlignHCenter
                                verticalAlignment: Text.AlignVCenter
                                elide: Text.ElideRight
                            }
                        }
                    }
                }
            }
        }
        RowLayout {
            Layout.fillWidth: true
            visible: browser.transitions && browser.canApply
            Label { text: qsTr("Overlap (frames)") }
            SpinBox {
                id: lengthField
                objectName: "transitionDuration"
                editable: true
                from: 2
                to: Math.max(2, editor.crossfadeLimit)
                Accessible.name: qsTr("Overlap in frames")
            }
            Label { text: qsTr("Picture easing"); Layout.leftMargin: 14 }
            CutComboBox {
                id: curve
                objectName: "transitionCurve"
                Layout.preferredWidth: 130
                model: browser.curves
                Accessible.name: qsTr("Picture easing")
            }
            Item { Layout.fillWidth: true }
            Label {
                text: qsTr("Choose a style to apply it.")
                color: "#b8a9c1"
            }
        }
        Label {
            visible: !browser.transitions || !browser.canApply
            Layout.fillWidth: true
            color: "#c9b7d0"
            text: !browser.canApply
                ? qsTr("Select the second of two touching clips on the same track. Each needs at least 3 free frames.")
                : qsTr("Choose an effect to add it to the clip. Adjust the amount and order in the Inspector.")
        }
    }
}
