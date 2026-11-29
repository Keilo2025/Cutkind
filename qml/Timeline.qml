// SPDX-License-Identifier: GPL-3.0-or-later
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

Rectangle {
    id: timeline
    property bool snapping: true
    property real pixels: 3.4
    property int headWidth: 108
    property int rowHeight: 43
    property int rulerHeight: 27
    property int snapFrames: snapping ? Math.round(8 / pixels) : 0
    property int captionRows: editor.captions.length ? 1 : 0
    signal addTitle()
    signal captionSelected(string id)
    signal clipSelected()
    color: "#191622"

    function trackLabel(track) {
        return ["A1   Audio", "V1   Video", "V2   Video", "T1   Titles"][track]
    }
    function clipColor(track) {
        return ["#24463e", "#3b315e", "#463453", "#63384f"][track]
    }
    function stepFrame(direction) {
        if (editor.duration > 0)
            editor.seek(editor.position + direction)
    }
    function seekAt(x) {
        editor.seek(Math.round(x / pixels))
    }
    function secondsLabel(seconds) {
        const s = Math.floor(seconds)
        const m = Math.floor(s / 60)
        return String(m).padStart(2, "0") + ":" + String(s % 60).padStart(2, "0")
    }

    component EditTool: MenuItem {
        id: action
        required property string toolIcon
        contentItem: RowLayout {
            spacing: 8
            ToolIcon { name: action.toolIcon; ink: itemLabel.color; opacity: itemLabel.opacity }
            Label {
                id: itemLabel
                Layout.fillWidth: true
                text: action.text
                font: action.font
                color: action.highlighted ? action.palette.highlightedText : action.palette.text
                opacity: action.enabled ? 1 : 0.52
            }
        }
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 0

        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 43
            color: "#221c2d"
            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 15
                anchors.rightMargin: 12
                spacing: 8
                Label { text: "Timeline"; color: "#f6eaf6"; font.pixelSize: 14; font.weight: Font.DemiBold }
                Item { Layout.preferredWidth: 10 }
                CutButton { objectName: "splitClip"; text: "Split"; toolIcon: "split"; enabled: !!editor.selection.id; onClicked: editor.split() }
                CutButton { objectName: "deleteClip"; text: "Delete"; toolIcon: "delete"; enabled: !!editor.selection.id; onClicked: editor.remove() }
                CutButton {
                    id: editTools
                    objectName: "timelineEditTools"
                    text: qsTr("Edit ▾")
                    toolIcon: "tools"
                    Accessible.name: qsTr("Timeline edit tools")
                    enabled: !!editor.selection.id
                    onClicked: editMenu.popup(0, height)
                    Menu {
                        id: editMenu
                        readonly property bool playheadInside: editor.position > editor.selection.start
                            && editor.position < editor.selection.start + editor.selection.frames
                        EditTool { objectName: "duplicateClipTool"; text: qsTr("Duplicate clip"); toolIcon: "duplicate"; onTriggered: editor.duplicateClip() }
                        EditTool { objectName: "rippleDeleteTool"; text: qsTr("Ripple delete clip"); toolIcon: "ripple"; onTriggered: editor.rippleDelete() }
                        MenuSeparator {}
                        EditTool { text: qsTr("Trim start to playhead"); toolIcon: "trimStart"; enabled: editMenu.playheadInside; onTriggered: editor.trimToPlayhead(true) }
                        EditTool { text: qsTr("Trim end to playhead"); toolIcon: "trimEnd"; enabled: editMenu.playheadInside; onTriggered: editor.trimToPlayhead(false) }
                    }
                }
                CutButton { objectName: "addTitle"; text: qsTr("Add title"); toolIcon: "title"; onClicked: timeline.addTitle() }
                Item { Layout.fillWidth: true }
                CutButton {
                    text: "Snap"
                    toolIcon: "snap"
                    selected: timeline.snapping
                    onClicked: timeline.snapping = !timeline.snapping
                    Accessible.description: timeline.snapping ? "Snapping is enabled" : "Snapping is disabled"
                }
                Label { text: "Zoom"; color: "#c1b3ca"; font.pixelSize: 12 }
                Slider {
                    Layout.preferredWidth: 105
                    from: 0.15
                    to: 8
                    value: timeline.pixels
                    onMoved: timeline.pixels = value
                    Accessible.name: "Timeline zoom"
                }
            }
        }

        RowLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 0

            Column {
                Layout.preferredWidth: timeline.headWidth
                Layout.alignment: Qt.AlignTop
                Rectangle {
                    width: timeline.headWidth
                    height: timeline.rulerHeight
                    color: "#221c2d"
                    Label {
                        anchors.left: parent.left
                        anchors.leftMargin: 14
                        anchors.verticalCenter: parent.verticalCenter
                        text: "TRACKS"
                        color: "#a79ab3"
                        font.pixelSize: 10
                        font.letterSpacing: 1.1
                    }
                }
                Repeater {
                    model: 4 + timeline.captionRows
                    Rectangle {
                        required property int index
                        property int track: 3 - index + timeline.captionRows
                        width: timeline.headWidth
                        height: timeline.rowHeight
                        color: index % 2 ? "#251f30" : "#201b2a"
                        Rectangle { anchors.bottom: parent.bottom; height: 1; width: parent.width; color: "#33293f" }
                        Rectangle {
                            x: 13
                            width: 4
                            height: 16
                            radius: 2
                            anchors.verticalCenter: parent.verticalCenter
                            color: ["#79c6a9", "#a79adf", "#d19ed1", "#f0a9c3", "#efcb82"][parent.track]
                        }
                        Label {
                            x: 25
                            anchors.verticalCenter: parent.verticalCenter
                            text: parent.track === 4 ? "CC  Captions" : timeline.trackLabel(parent.track)
                            font.pixelSize: 12
                            color: "#e1d5e7"
                        }
                    }
                }
            }

            Flickable {
                id: scroller
                objectName: "timelineScroller"
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true
                flickableDirection: Flickable.HorizontalFlick
                boundsBehavior: Flickable.StopAtBounds
                contentWidth: Math.max(width, (Math.max(editor.duration, editor.captions.length
                    ? editor.captions[editor.captions.length - 1].end : 0) + 80) * timeline.pixels)
                contentHeight: timeline.rulerHeight + (4 + timeline.captionRows) * timeline.rowHeight
                ScrollBar.horizontal: ScrollBar { policy: ScrollBar.AsNeeded }

                Item {
                    id: sequence
                    width: scroller.contentWidth
                    height: scroller.contentHeight
                    property int tickSeconds: timeline.pixels < 0.3 ? 15 : timeline.pixels < 1 ? 5 : timeline.pixels < 2.5 ? 2 : 1

                    Repeater {
                        model: 5 + timeline.captionRows
                        Rectangle {
                            required property int index
                            y: index === 0 ? 0 : timeline.rulerHeight + (index - 1) * timeline.rowHeight
                            height: index === 0 ? timeline.rulerHeight : timeline.rowHeight
                            width: sequence.width
                            color: index === 0 ? "#221c2d" : index % 2 ? "#211b2b" : "#1b1724"
                            Rectangle { anchors.bottom: parent.bottom; height: 1; width: parent.width; color: "#33293f" }
                        }
                    }
                    Repeater {
                        model: Math.ceil(scroller.width / (sequence.tickSeconds * 30 * timeline.pixels)) + 2
                        Item {
                            required property int index
                            property int tick: index + Math.floor(scroller.contentX / (sequence.tickSeconds * 30 * timeline.pixels))
                            x: tick * sequence.tickSeconds * 30 * timeline.pixels
                            height: sequence.height
                            Rectangle { width: 1; height: parent.height; color: "#3c3047"; opacity: 0.65 }
                            Label {
                                x: 6
                                y: 6
                                text: timeline.secondsLabel(tick * sequence.tickSeconds)
                                font.family: "Menlo"
                                font.pixelSize: 10
                                color: "#bdaec7"
                            }
                        }
                    }
                    MouseArea {
                        anchors.fill: parent
                        preventStealing: true
                        onPressed: mouse => timeline.seekAt(mouse.x)
                        onPositionChanged: mouse => { if (pressed) timeline.seekAt(mouse.x) }
                    }
                    Repeater {
                        model: editor.clips
                        Rectangle {
                            id: block
                            required property var modelData
                            property int dx: 0
                            property int dy: 0
                            property int action: 0
                            property bool activeClip: editor.selection.id === modelData.id
                            x: modelData.start * timeline.pixels + (action === 2 ? 0 : dx)
                            y: timeline.rulerHeight + (3 - modelData.track + dy + timeline.captionRows) * timeline.rowHeight + 4
                            width: Math.max(6, modelData.frames * timeline.pixels + (action === 1 ? -dx : action === 2 ? dx : 0) - 1)
                            height: timeline.rowHeight - 8
                            z: pointer.pressed ? 3 : 1
                            radius: 4
                            color: modelData.missing ? "#63343b" : timeline.clipColor(modelData.track)
                            border.color: activeClip ? "#f8bad2" : "#675371"
                            border.width: activeClip ? 2 : 1
                            clip: true
                            Image {
                                visible: block.width >= 80 && status === Image.Ready
                                source: block.modelData.thumbnail
                                anchors.left: parent.left
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.leftMargin: 3
                                width: 36
                                height: parent.height - 6
                                fillMode: Image.PreserveAspectCrop
                                opacity: 0.75
                            }
                            Label {
                                anchors.left: parent.left
                                anchors.leftMargin: block.width >= 80 && block.modelData.thumbnail ? 45 : 9
                                anchors.right: parent.right
                                anchors.rightMargin: 8
                                anchors.verticalCenter: parent.verticalCenter
                                text: block.modelData.speed === 100 ? block.modelData.name
                                    : (block.modelData.speed / 100) + "×  " + block.modelData.name
                                font.pixelSize: 11
                                color: "#f9eef9"
                                elide: Text.ElideRight
                            }
                            Rectangle {
                                visible: block.activeClip && block.width > 20
                                x: 4; width: 2; height: 13; radius: 1
                                anchors.verticalCenter: parent.verticalCenter
                                color: "#ffd0e0"
                            }
                            Rectangle {
                                visible: block.activeClip && block.width > 20
                                x: parent.width - 6; width: 2; height: 13; radius: 1
                                anchors.verticalCenter: parent.verticalCenter
                                color: "#ffd0e0"
                            }
                            MouseArea {
                                id: pointer
                                anchors.fill: parent
                                preventStealing: true
                                hoverEnabled: true
                                property point origin
                                cursorShape: block.width > 18 && (mouseX < 7 || mouseX > width - 7)
                                    ? Qt.SizeHorCursor : pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor
                                onPressed: mouse => {
                                    origin = mapToItem(sequence, mouse.x, mouse.y)
                                    block.action = width > 18 && mouse.x < 7 ? 1
                                                 : width > 18 && mouse.x > width - 7 ? 2 : 0
                                    editor.select(block.modelData.id)
                                    timeline.clipSelected()
                                }
                                onPositionChanged: mouse => {
                                    if (!pressed) return
                                    const point = mapToItem(sequence, mouse.x, mouse.y)
                                    block.dx = Math.round(point.x - origin.x)
                                    if (!block.action)
                                        block.dy = Math.max(block.modelData.track - 3,
                                            Math.min(block.modelData.track, Math.round((point.y - origin.y) / timeline.rowHeight)))
                                }
                                onReleased: {
                                    const delta = Math.round(block.dx / timeline.pixels)
                                    const dy = block.dy
                                    const action = block.action
                                    const clip = block.modelData
                                    block.dx = 0
                                    block.dy = 0
                                    if (action && delta)
                                        editor.trimClip(clip.id, delta, action === 1, timeline.snapFrames)
                                    else if (delta || dy)
                                        editor.moveClip(clip.id, clip.start + delta, clip.track - dy, timeline.snapFrames)
                                }
                                onCanceled: { block.dx = 0; block.dy = 0 }
                            }
                        }
                    }
                    Repeater {
                        model: editor.captions
                        Rectangle {
                            id: cue
                            required property var modelData
                            x: modelData.start * timeline.pixels
                            y: timeline.rulerHeight + 4
                            width: Math.max(6, (modelData.end - modelData.start) * timeline.pixels - 1)
                            height: timeline.rowHeight - 8
                            color: editor.captionsVisible ? "#58452d" : "#3d3630"
                            border.color: "#9e794a"
                            radius: 4
                            clip: true
                            z: 1
                            Label {
                                anchors.fill: parent
                                anchors.margins: 5
                                verticalAlignment: Text.AlignVCenter
                                text: cue.modelData.text
                                textFormat: Text.PlainText
                                color: "#ffe7b7"
                                elide: Text.ElideRight
                                font.pixelSize: 11
                            }
                            TapHandler { onTapped: timeline.captionSelected(cue.modelData.id) }
                        }
                    }
                    DropArea {
                        id: assetDropArea
                        anchors.fill: parent
                        z: 5
                        keys: ["cutkind-media-asset"]
                        property var placement: ({})
                        property int assetIndex: -1
                        property string assetName: ""

                        function updatePlacement(event) {
                            const source = event.source
                            assetIndex = source?.assetIndex ?? -1
                            assetName = source?.assetName ?? ""
                            const row = Math.floor((event.y - timeline.rulerHeight) / timeline.rowHeight)
                            const track = 3 + timeline.captionRows - row
                            placement = editor.assetPlacement(assetIndex, Math.round(event.x / timeline.pixels),
                                                              track, timeline.snapFrames)
                        }

                        onEntered: event => updatePlacement(event)
                        onPositionChanged: event => updatePlacement(event)
                        onExited: placement = ({})
                        onDropped: event => {
                            updatePlacement(event)
                            if (!placement.valid) {
                                event.accepted = false
                                return
                            }
                            const index = assetIndex
                            const start = placement.start
                            const track = placement.track
                            event.accept(Qt.CopyAction)
                            // Insertion rebuilds the media delegates. Finish the drag before doing it.
                            Qt.callLater(() => {
                                if (editor.placeAsset(index, start, track))
                                    timeline.clipSelected()
                            })
                        }

                        Rectangle {
                            objectName: "assetDropPreview"
                            readonly property bool valid: !!assetDropArea.placement.valid
                            visible: assetDropArea.containsDrag && !!assetDropArea.placement.frames
                            x: (assetDropArea.placement.start ?? 0) * timeline.pixels
                            y: timeline.rulerHeight + (3 - (assetDropArea.placement.track ?? 0) + timeline.captionRows)
                                * timeline.rowHeight + 4
                            width: Math.max(6, (assetDropArea.placement.frames ?? 0) * timeline.pixels - 1)
                            height: timeline.rowHeight - 8
                            color: valid ? timeline.clipColor(assetDropArea.placement.track ?? 0) : "#63343b"
                            border.color: valid ? "#f0b4ca" : "#ff9d9d"
                            radius: 4
                            opacity: 0.9
                            clip: true
                            Label {
                                anchors.fill: parent
                                anchors.margins: 6
                                verticalAlignment: Text.AlignVCenter
                                text: assetDropArea.assetName
                                textFormat: Text.PlainText
                                elide: Text.ElideRight
                                font.pixelSize: 11
                            }
                        }
                    }
                    Rectangle {
                        objectName: "timelinePlayhead"
                        visible: editor.duration > 0
                        x: editor.position * timeline.pixels
                        z: 4
                        width: 1
                        height: parent.height
                        color: "#ffb5cd"
                        Rectangle {
                            width: 9
                            height: 9
                            x: -4
                            y: 1
                            radius: 2
                            color: parent.color
                        }
                    }
                }
            }
        }
    }
}
