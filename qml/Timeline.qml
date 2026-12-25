// SPDX-License-Identifier: GPL-3.0-or-later
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Shapes

Rectangle {
    id: timeline
    objectName: "timeline"
    required property string deleteHint
    required property string selectedCaption
    property bool snapping: true
    property real pixels: 3.4
    property int headWidth: 140
    readonly property int toolbarHeight: 43
    property int rowHeight: 43
    property int rulerHeight: 27
    property int snapFrames: snapping ? Math.round(8 / pixels) : 0
    property int captionRows: editor.captions.length ? 1 : 0
    readonly property var tracks: editor.tracks
    property var filePlacement: ({})
    readonly property int rowCount: tracks.length + captionRows
    readonly property bool playheadInside: !!editor.selection.id && editor.position > editor.selection.start
        && editor.position < editor.selection.start + editor.selection.frames
    readonly property int endFrame: Math.max(editor.duration, editor.captions.length
        ? editor.captions[editor.captions.length - 1].end : 0)
    readonly property real fitPixels: Math.min(zoom.to, Math.max(1, scroller.width - 24) / Math.max(1, endFrame))
    readonly property bool canZoomIn: pixels < zoom.to
    readonly property bool canZoomOut: pixels > zoom.from
    signal addTitle()
    signal captionSelected(string id)
    signal clipSelected()
    color: "#191622"

    function trackAt(row) {
        return tracks[row - captionRows]?.id ?? -1
    }
    function dropTarget(x, y) {
        const row = Math.floor((y - rulerHeight) / rowHeight)
        return { frame: Math.round(x / pixels), track: y < scroller.contentY + rulerHeight ? -1 : trackAt(row) }
    }
    function previewFileDrop(source, x, y, url) {
        const point = scroller.mapFromItem(source, x, y)
        if (!visible || !url || !scroller.contains(point)) {
            filePlacement = ({})
            return
        }
        const target = dropTarget(point.x + scroller.contentX, point.y + scroller.contentY)
        filePlacement = editor.previewVideoDrop(url, target.frame, target.track, snapFrames)
    }
    function clearFileDrop() {
        filePlacement = ({})
        editor.clearVideoDrop()
    }
    function rowOf(id) {
        return tracks.findIndex(track => track.id === id) + captionRows
    }
    function revealTrack(id) {
        const row = rowOf(id)
        if (row < captionRows) return
        const top = row * rowHeight
        const bottom = top + rowHeight + rulerHeight
        if (top < scroller.contentY)
            scroller.contentY = top
        else if (bottom > scroller.contentY + scroller.height)
            scroller.contentY = bottom - scroller.height
    }
    function revealPaste() {
        if (selectedCaption)
            scroller.contentY = 0
        else
            revealTrack(editor.selection.track)
        revealPlayhead()
        timeline.forceActiveFocus()
    }
    function revealPlayhead() {
        const start = editor.position * pixels
        if (start < scroller.contentX || start >= scroller.contentX + scroller.width - 24)
            scroller.contentX = Math.max(0, Math.min(start - 24, scroller.contentWidth - scroller.width))
    }
    function zoomBy(factor) {
        const offset = editor.position * pixels - scroller.contentX
        pixels = Math.max(zoom.from, Math.min(zoom.to, pixels * factor))
        const anchor = offset >= 0 && offset < scroller.width ? offset : scroller.width / 2
        scroller.contentX = Math.max(0, Math.min(editor.position * pixels - anchor, scroller.contentWidth - scroller.width))
    }
    function zoomToFit() {
        pixels = fitPixels
        scroller.contentX = 0
    }
    function addVideoTrack() {
        if (editor.addVideoTrack())
            scroller.contentY = 0
    }
    function addAudioTrack() {
        if (editor.addAudioTrack())
            scroller.contentY = Math.max(0, scroller.contentHeight - scroller.height)
    }
    function trackLabel(track) {
        if (!track) return qsTr("CC  Captions")
        if (track.kind === "Title") return qsTr("T1   Titles")
        return track.kind === "Audio" ? qsTr("A%1   Audio").arg(track.number)
                                      : qsTr("V%1   Video").arg(track.number)
    }
    function trackColor(track) {
        if (!track) return "#efcb82"
        if (track.kind === "Title") return "#f0a9c3"
        if (track.kind === "Audio") return "#79c6a9"
        return track.number === 1 ? "#a79adf" : "#d19ed1"
    }
    function clipColor(id) {
        const track = tracks[rowOf(id) - captionRows]
        if (track?.kind === "Audio") return "#24463e"
        if (track?.kind === "Title") return "#63384f"
        return track?.number === 1 ? "#3b315e" : "#463453"
    }
    function stepFrame(direction) {
        if (editor.duration > 0)
            goToFrame(editor.position + direction)
    }
    function goToFrame(frame) {
        editor.seek(frame)
        revealPlayhead()
    }
    function goToEdit(forward) {
        // Boundaries on every track count, including both sides of a gap.
        let target = forward ? editor.duration - 1 : 0
        for (const clip of editor.clips) {
            for (const frame of [clip.start, clip.start + clip.frames]) {
                if (forward ? frame > editor.position && frame < target
                            : frame < editor.position && frame > target)
                    target = frame
            }
        }
        goToFrame(target)
    }
    function seekAt(x) {
        timeline.forceActiveFocus()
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
            Layout.preferredHeight: timeline.toolbarHeight
            color: "#221c2d"
            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 15
                anchors.rightMargin: 12
                spacing: 8
                Label { text: "Timeline"; color: "#f6eaf6"; font.pixelSize: 14; font.weight: Font.DemiBold }
                Item { Layout.preferredWidth: 10 }
                CutButton { objectName: "splitClip"; text: "Split"; toolIcon: "split"; enabled: !!editor.selection.id; onClicked: editor.split() }
                CutButton { objectName: "deleteClip"; text: "Delete"; toolIcon: "delete"; shortcutHint: timeline.deleteHint; enabled: !!editor.selection.id; onClicked: editor.remove() }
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
                        EditTool { objectName: "duplicateClipTool"; text: qsTr("Duplicate clip"); toolIcon: "duplicate"; onTriggered: editor.duplicateClip() }
                        EditTool { objectName: "rippleDeleteTool"; text: qsTr("Ripple delete clip"); toolIcon: "ripple"; onTriggered: editor.rippleDelete() }
                        MenuSeparator {}
                        EditTool { text: qsTr("Trim start to playhead"); toolIcon: "trimStart"; enabled: timeline.playheadInside; onTriggered: editor.trimToPlayhead(true) }
                        EditTool { text: qsTr("Trim end to playhead"); toolIcon: "trimEnd"; enabled: timeline.playheadInside; onTriggered: editor.trimToPlayhead(false) }
                    }
                }
                CutButton { objectName: "addTitle"; text: qsTr("Add title"); toolIcon: "title"; onClicked: timeline.addTitle() }
                CutButton {
                    objectName: "addTrack"
                    text: qsTr("Add track ▾")
                    toolIcon: "addTrack"
                    Accessible.name: qsTr("Add track")
                    onClicked: trackMenu.popup(0, height)
                    Menu {
                        id: trackMenu
                        EditTool {
                            objectName: "addVideoTrack"
                            text: qsTr("Add video track")
                            toolIcon: "video"
                            onTriggered: timeline.addVideoTrack()
                        }
                        EditTool {
                            objectName: "addAudioTrack"
                            text: qsTr("Add audio track")
                            toolIcon: "audio"
                            onTriggered: timeline.addAudioTrack()
                        }
                    }
                }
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
                    id: zoom
                    Layout.preferredWidth: 105
                    from: Math.min(0.15, timeline.fitPixels)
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

            Item {
                Layout.preferredWidth: timeline.headWidth
                Layout.fillHeight: true
                clip: true
                MouseArea {
                    anchors.fill: parent
                    acceptedButtons: Qt.NoButton
                    onWheel: wheel => {
                        const delta = wheel.pixelDelta.y || wheel.angleDelta.y * timeline.rowHeight / 120
                        scroller.scrollTo(scroller.contentY - delta)
                    }
                }
                Rectangle {
                    z: 1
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
                    model: timeline.rowCount
                    Rectangle {
                        id: header
                        required property int index
                        readonly property var track: timeline.tracks[index - timeline.captionRows]
                        readonly property bool audio: track?.kind === "Audio"
                        readonly property bool shown: track ? track.visible : editor.captionsVisible
                        objectName: track ? "trackHeader" + track.id : "captionHeader"
                        y: timeline.rulerHeight + index * timeline.rowHeight - scroller.contentY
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
                            color: timeline.trackColor(parent.track)
                        }
                        Label {
                            id: trackName
                            anchors.left: parent.left
                            anchors.leftMargin: 25
                            anchors.right: visibilityButton.left
                            anchors.rightMargin: 3
                            anchors.verticalCenter: parent.verticalCenter
                            text: timeline.trackLabel(header.track)
                            font.pixelSize: 12
                            elide: Text.ElideRight
                            color: header.shown ? "#e1d5e7" : "#a79ab3"
                        }
                        CutButton {
                            id: visibilityButton
                            objectName: header.track ? "trackVisibility" + header.track.id : "captionVisibility"
                            anchors.right: parent.right
                            anchors.rightMargin: 6
                            anchors.verticalCenter: parent.verticalCenter
                            width: 30
                            height: 30
                            leftPadding: 0
                            rightPadding: 0
                            quiet: true
                            selected: !header.shown
                            toolIcon: header.audio ? (header.shown ? "speaker" : "speakerOff")
                                                   : (header.shown ? "eye" : "eyeOff")
                            Accessible.name: header.audio
                                ? (header.shown ? qsTr("Mute %1") : qsTr("Unmute %1")).arg(trackName.text)
                                : (header.shown ? qsTr("Hide %1") : qsTr("Show %1")).arg(trackName.text)
                            shortcutHint: Accessible.name
                            onClicked: {
                                if (header.track)
                                    editor.setTrackVisible(header.track.id, !header.shown)
                                else
                                    editor.setCaptionsVisible(!header.shown)
                            }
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
                flickableDirection: Flickable.AutoFlickIfNeeded
                boundsBehavior: Flickable.StopAtBounds
                contentWidth: Math.max(width, (timeline.endFrame + 80) * timeline.pixels)
                contentHeight: timeline.rulerHeight + timeline.rowCount * timeline.rowHeight
                function scrollTo(y) {
                    contentY = Math.max(0, Math.min(y, contentHeight - height))
                }
                onContentHeightChanged: scrollTo(contentY)
                onHeightChanged: scrollTo(contentY)
                ScrollBar.horizontal: ScrollBar { policy: ScrollBar.AsNeeded }
                ScrollBar.vertical: ScrollBar {
                    policy: scroller.contentHeight > scroller.height ? ScrollBar.AlwaysOn : ScrollBar.AlwaysOff
                }

                Item {
                    id: sequence
                    width: scroller.contentWidth
                    height: scroller.contentHeight
                    property int tickSeconds: timeline.pixels < 0.15 ? 15 * Math.ceil(0.15 / timeline.pixels)
                        : timeline.pixels < 0.3 ? 15 : timeline.pixels < 1 ? 5 : timeline.pixels < 2.5 ? 2 : 1

                    Repeater {
                        model: timeline.rowCount
                        Rectangle {
                            required property int index
                            y: timeline.rulerHeight + index * timeline.rowHeight
                            height: timeline.rowHeight
                            width: sequence.width
                            color: index % 2 ? "#1b1724" : "#211b2b"
                            Rectangle { anchors.bottom: parent.bottom; height: 1; width: parent.width; color: "#33293f" }
                        }
                    }
                    component Scrubber: MouseArea {
                        anchors.fill: parent
                        preventStealing: true
                        onPressed: mouse => timeline.seekAt(mouse.x)
                        onPositionChanged: mouse => { if (pressed) timeline.seekAt(mouse.x) }
                    }
                    Scrubber {}
                    Rectangle {
                        id: ruler
                        y: scroller.contentY
                        width: parent.width
                        height: timeline.rulerHeight
                        color: "#221c2d"
                        z: 6
                        Scrubber {}
                    }
                    Repeater {
                        model: Math.ceil(scroller.width / (sequence.tickSeconds * 30 * timeline.pixels)) + 2
                        Item {
                            id: mark
                            required property int index
                            property int tick: index + Math.floor(scroller.contentX / (sequence.tickSeconds * 30 * timeline.pixels))
                            x: tick * sequence.tickSeconds * 30 * timeline.pixels
                            height: sequence.height
                            Rectangle { width: 1; height: parent.height; color: "#3c3047"; opacity: 0.65 }
                            Label {
                                parent: ruler
                                x: mark.x + 6
                                y: 6
                                text: timeline.secondsLabel(mark.tick * sequence.tickSeconds)
                                font.family: "Menlo"
                                font.pixelSize: 10
                                color: "#bdaec7"
                            }
                        }
                    }
                    Repeater {
                        model: editor.clips
                        Rectangle {
                            id: block
                            required property var modelData
                            readonly property int row: timeline.rowOf(modelData.track)
                            property int dx: 0
                            property int dy: 0
                            property int action: 0
                            property bool activeClip: editor.selection.id === modelData.id
                            readonly property real mixWidth: modelData.crossfade * timeline.pixels
                            x: modelData.start * timeline.pixels + (action === 2 ? 0 : dx)
                            y: timeline.rulerHeight + (row + dy) * timeline.rowHeight + 4
                            width: Math.max(6, modelData.frames * timeline.pixels + (action === 1 ? -dx : action === 2 ? dx : 0) - 1)
                            height: timeline.rowHeight - 8
                            // The incoming clip owns the shared frames, even after moving or splitting.
                            z: pointer.pressed ? 3 : 1 + modelData.start / Math.max(1, editor.duration)
                            opacity: timeline.tracks[row - timeline.captionRows]?.visible === false ? 0.5 : 1
                            radius: 4
                            color: modelData.missing ? "#63343b" : timeline.clipColor(modelData.track)
                            border.color: activeClip ? "#f8bad2" : "#675371"
                            border.width: activeClip ? 2 : 1
                            clip: true
                            Rectangle {
                                id: mix
                                visible: block.mixWidth > 0
                                x: 2
                                y: 2
                                width: Math.max(0, block.mixWidth - 2)
                                height: parent.height - 4
                                color: "#64435e"
                                Shape {
                                    anchors.fill: parent
                                    ShapePath {
                                        strokeColor: "#f8bad2"
                                        strokeWidth: 1.5
                                        fillColor: "transparent"
                                        startX: 0; startY: 0
                                        PathLine { x: mix.width; y: mix.height }
                                        PathMove { x: 0; y: mix.height }
                                        PathLine { x: mix.width; y: 0 }
                                    }
                                }
                            }
                            Shape {
                                visible: !!block.modelData.supportsAudio && (block.modelData.audioIn > 0 || block.modelData.audioOut > 0)
                                anchors.fill: parent
                                anchors.margins: 3
                                ShapePath {
                                    strokeColor: "#a3edd8"
                                    strokeWidth: 1.5
                                    fillColor: "transparent"
                                    startX: 0
                                    startY: block.modelData.audioIn ? block.height - 6 : 0
                                    PathLine { x: Math.min(block.width - 6, block.modelData.audioIn * timeline.pixels); y: 0 }
                                    PathMove { x: Math.max(0, block.width - 6 - block.modelData.audioOut * timeline.pixels); y: 0 }
                                    PathLine { x: block.width - 6; y: block.modelData.audioOut ? block.height - 6 : 0 }
                                }
                            }
                            Image {
                                id: clipThumb
                                visible: block.width - block.mixWidth >= 80 && status === Image.Ready
                                source: block.modelData.thumbnail
                                anchors.left: parent.left
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.leftMargin: block.mixWidth + 3
                                width: 36
                                height: parent.height - 6
                                fillMode: Image.PreserveAspectCrop
                                opacity: 0.75
                            }
                            Label {
                                anchors.left: parent.left
                                anchors.leftMargin: block.mixWidth + (clipThumb.visible ? 45 : 9)
                                anchors.right: parent.right
                                anchors.rightMargin: indicator.visible ? 27 : 8
                                anchors.verticalCenter: parent.verticalCenter
                                text: block.modelData.speed === 100 ? block.modelData.name
                                    : (block.modelData.speed / 100) + "×  " + block.modelData.name
                                font.pixelSize: 11
                                color: "#f9eef9"
                                elide: Text.ElideRight
                            }
                            ToolIcon {
                                id: indicator
                                visible: block.modelData.effectCount > 0 && block.width - block.mixWidth >= 100
                                anchors.right: parent.right
                                anchors.rightMargin: 9
                                anchors.verticalCenter: parent.verticalCenter
                                ink: "#ffd0e0"
                                name: "effects"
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
                                ToolTip.visible: containsMouse && !pressed && mouseX < block.mixWidth
                                ToolTip.text: qsTr("%1 · %2 frames").arg(block.modelData.kind === "Audio"
                                    ? qsTr("Audio crossfade · %1").arg(block.modelData.mixName) : block.modelData.mixName).arg(block.modelData.crossfade)
                                cursorShape: block.width > 18 && (mouseX < 7 || mouseX > width - 7)
                                    ? Qt.SizeHorCursor : pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor
                                onPressed: mouse => {
                                    timeline.forceActiveFocus()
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
                                        block.dy = Math.max(timeline.captionRows - block.row,
                                            Math.min(timeline.rowCount - 1 - block.row, Math.round((point.y - origin.y) / timeline.rowHeight)))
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
                                        editor.moveClip(clip.id, clip.start + delta, timeline.trackAt(block.row + dy), timeline.snapFrames)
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
                            border.width: timeline.selectedCaption === modelData.id ? 2 : 1
                            border.color: timeline.selectedCaption === modelData.id ? "#f8bad2" : "#9e794a"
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
                        property var mediaPlacement: ({})
                        readonly property var placement: timeline.filePlacement.frames ? timeline.filePlacement : mediaPlacement
                        property int assetIndex: -1
                        readonly property string assetName: placement.name ?? drag.source?.assetName ?? ""

                        function updatePlacement(event) {
                            assetIndex = event.source?.assetIndex ?? -1
                            const target = timeline.dropTarget(event.x, event.y)
                            mediaPlacement = editor.assetPlacement(assetIndex, target.frame, target.track, timeline.snapFrames)
                        }

                        onEntered: event => updatePlacement(event)
                        onPositionChanged: event => updatePlacement(event)
                        onExited: mediaPlacement = ({})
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

                        component DropPreview: Rectangle {
                            required property int track
                            property alias label: filename.text
                            readonly property bool valid: !!assetDropArea.placement.valid
                            x: (assetDropArea.placement.start ?? 0) * timeline.pixels
                            y: timeline.rulerHeight + timeline.rowOf(track) * timeline.rowHeight + 4
                            width: Math.max(6, (assetDropArea.placement.frames ?? 0) * timeline.pixels - 1)
                            height: timeline.rowHeight - 8
                            color: valid ? timeline.clipColor(track) : "#63343b"
                            border.color: valid ? "#f0b4ca" : "#ff9d9d"
                            radius: 4
                            opacity: 0.9
                            clip: true
                            Label {
                                id: filename
                                anchors.fill: parent
                                anchors.margins: 6
                                verticalAlignment: Text.AlignVCenter
                                textFormat: Text.PlainText
                                elide: Text.ElideRight
                                font.pixelSize: 11
                            }
                        }
                        DropPreview {
                            id: dropPreview
                            objectName: "assetDropPreview"
                            track: assetDropArea.placement.track ?? -1
                            visible: !!timeline.filePlacement.frames || (assetDropArea.containsDrag && !!assetDropArea.placement.frames)
                            label: valid && audioPreview.track >= timeline.tracks.length
                                   ? qsTr("New audio track · %1").arg(assetDropArea.assetName) : assetDropArea.assetName
                        }
                        DropPreview {
                            id: audioPreview
                            objectName: "audioDropPreview"
                            track: assetDropArea.placement.audioTrack ?? -1
                            visible: dropPreview.visible && valid && track >= 0 && track < timeline.tracks.length
                            label: assetDropArea.assetName
                        }
                    }
                    Rectangle {
                        objectName: "timelinePlayhead"
                        visible: editor.duration > 0
                        x: editor.position * timeline.pixels
                        z: 7
                        width: 1
                        height: parent.height
                        color: "#ffb5cd"
                        Rectangle {
                            width: 9
                            height: 9
                            x: -4
                            y: scroller.contentY + 1
                            radius: 2
                            color: parent.color
                        }
                    }
                }
            }
        }
    }
}
