// SPDX-License-Identifier: GPL-3.0-or-later
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

ColumnLayout {
    id: panel
    required property var selectedClip
    required property color muted
    property bool visual: selectedClip.kind !== "Audio"
    property bool speedSupported: selectedClip.kind === "Video" || selectedClip.kind === "Audio"
    property bool imageAdjustmentsSupported: selectedClip.kind === "Video" || selectedClip.kind === "Image"
    property var framing: ({})
    spacing: 7

    function loadFraming() {
        framing = editor.framingAtPlayhead()
        horizontal.value = framing.x ?? 0
        vertical.value = framing.y ?? 0
        zoom.value = framing.zoom ?? 100
    }

    function loadImageAdjustments() {
        brightness.value = selectedClip.brightness ?? 0
        contrast.value = selectedClip.contrast ?? 0
        saturation.value = selectedClip.saturation ?? 0
    }

    function loadClip() {
        if (!selectedClip)
            return
        speed.value = selectedClip.speed ?? 100
        enter.value = selectedClip.fadeIn ?? 0
        leave.value = selectedClip.fadeOut ?? 0
        transition.currentIndex = selectedClip.transition ?? 0
        audioFade.checked = selectedClip.fadeAudio ?? false
        scaleMode.currentIndex = selectedClip.fill ? 1 : 0
        loadImageAdjustments()
        loadFraming()
    }

    onSelectedClipChanged: loadClip()
    Component.onCompleted: loadClip()
    Connections {
        target: editor
        function onPositionChanged() { panel.loadFraming() }
    }

    component Section: Label {
        font.pixelSize: 13
        font.weight: Font.DemiBold
        Layout.topMargin: 6
    }

    component Field: SpinBox {
        editable: true
        Layout.fillWidth: true
        font.pixelSize: 11
    }

    component FieldLabel: Label {
        color: panel.muted
        font.pixelSize: 12
    }

    Section { text: qsTr("Speed"); visible: panel.speedSupported }
    RowLayout {
        visible: panel.speedSupported
        Layout.fillWidth: true
        FieldLabel { text: qsTr("Rate %") }
        Field { id: speed; objectName: "clipSpeed"; from: 25; to: 400; stepSize: 25; Accessible.name: qsTr("Playback speed percentage") }
        CutButton {
            objectName: "applySpeed"
            text: qsTr("Apply")
            toolIcon: "speed"
            Accessible.name: qsTr("Apply speed")
            onClicked: { forceActiveFocus(); editor.setClipSpeed(speed.value) }
        }
    }

    Section { text: panel.visual ? qsTr("Transitions") : qsTr("Audio fades") }
    GridLayout {
        columns: 2
        Layout.fillWidth: true
        FieldLabel { text: qsTr("Fade in (fr)") }
        Field {
            id: enter
            objectName: "fadeIn"
            to: Math.max(0, (panel.selectedClip.frames ?? 1) - 1)
            Accessible.name: qsTr("Fade in length in frames")
        }
        FieldLabel { text: qsTr("Fade out (fr)") }
        Field {
            id: leave
            objectName: "fadeOut"
            to: enter.to
            Accessible.name: qsTr("Fade out length in frames")
        }
    }
    ComboBox {
        id: transition
        visible: panel.visual
        Layout.fillWidth: true
        model: [qsTr("Dissolve"), qsTr("Fade through black")]
        Accessible.name: qsTr("Transition type")
        ToolTip.visible: hovered
        ToolTip.text: qsTr("Overlap clips on V1 and V2 to dissolve into the lower video.")
    }
    CheckBox {
        id: audioFade
        visible: panel.selectedClip.kind === "Video"
        text: qsTr("Fade audio too")
    }
    CutButton {
        objectName: "applyFades"
        Layout.alignment: Qt.AlignRight
        text: qsTr("Apply fades")
        toolIcon: "fade"
        onClicked: {
            forceActiveFocus()
            editor.setClipFades(enter.value, leave.value, transition.currentIndex, audioFade.checked)
        }
    }

    Section { text: qsTr("Image adjustments"); visible: panel.imageAdjustmentsSupported }
    GridLayout {
        visible: panel.imageAdjustmentsSupported
        columns: 3
        Layout.fillWidth: true

        component AdjustmentSlider: Slider {
            from: -100
            to: 100
            stepSize: 1
            snapMode: Slider.SnapAlways
            Layout.fillWidth: true
        }

        component AdjustmentValue: FieldLabel {
            Layout.preferredWidth: 31
            horizontalAlignment: Text.AlignRight
        }

        FieldLabel { text: qsTr("Brightness") }
        AdjustmentSlider { id: brightness; objectName: "imageBrightness"; Accessible.name: qsTr("Brightness") }
        AdjustmentValue { text: brightness.value }
        FieldLabel { text: qsTr("Contrast") }
        AdjustmentSlider { id: contrast; objectName: "imageContrast"; Accessible.name: qsTr("Contrast") }
        AdjustmentValue { text: contrast.value }
        FieldLabel { text: qsTr("Saturation") }
        AdjustmentSlider { id: saturation; objectName: "imageSaturation"; Accessible.name: qsTr("Saturation") }
        AdjustmentValue { text: saturation.value }
    }
    RowLayout {
        visible: panel.imageAdjustmentsSupported
        Layout.fillWidth: true
        Item { Layout.fillWidth: true }
        CutButton {
            objectName: "resetImageAdjustments"
            text: qsTr("Reset")
            Accessible.name: qsTr("Reset image adjustments")
            enabled: brightness.value !== 0 || contrast.value !== 0 || saturation.value !== 0
                     || !!panel.selectedClip.brightness || !!panel.selectedClip.contrast || !!panel.selectedClip.saturation
            onClicked: {
                editor.setClipImageAdjustments(0, 0, 0)
                panel.loadImageAdjustments()
            }
        }
        CutButton {
            objectName: "applyImageAdjustments"
            text: qsTr("Apply")
            Accessible.name: qsTr("Apply image adjustments")
            enabled: brightness.value !== panel.selectedClip.brightness
                     || contrast.value !== panel.selectedClip.contrast
                     || saturation.value !== panel.selectedClip.saturation
            onClicked: editor.setClipImageAdjustments(brightness.value, contrast.value, saturation.value)
        }
    }

    Section { text: qsTr("Crop & reframe"); visible: panel.visual }
    ComboBox {
        id: scaleMode
        visible: panel.visual
        Layout.fillWidth: true
        model: [qsTr("Fit to canvas"), qsTr("Fill canvas")]
        Accessible.name: qsTr("Framing mode")
    }
    GridLayout {
        visible: panel.visual
        columns: 2
        Layout.fillWidth: true
        FieldLabel { text: qsTr("Zoom %") }
        Field { id: zoom; objectName: "framingZoom"; from: 25; to: 400; stepSize: 5; Accessible.name: qsTr("Framing zoom percentage") }
        FieldLabel { text: qsTr("X offset %") }
        Field { id: horizontal; objectName: "framingX"; from: -100; to: 100; stepSize: 5; Accessible.name: qsTr("Horizontal offset percentage") }
        FieldLabel { text: qsTr("Y offset %") }
        Field { id: vertical; from: -100; to: 100; stepSize: 5; Accessible.name: qsTr("Vertical offset percentage") }
    }
    CutButton {
        objectName: "applyFraming"
        visible: panel.visual
        Layout.fillWidth: true
        text: qsTr("Set static framing")
        toolIcon: "crop"
        ToolTip.visible: hovered
        ToolTip.text: qsTr("Replace framing keyframes with one setting for the whole clip.")
        onClicked: {
            forceActiveFocus()
            editor.setClipFraming(scaleMode.currentIndex === 1, horizontal.value, vertical.value, zoom.value, false)
        }
    }
    Section { text: qsTr("Framing keyframes"); visible: panel.visual }
    RowLayout {
        visible: panel.visual
        Layout.fillWidth: true
        CutButton {
            toolIcon: "previous"
            Accessible.name: qsTr("Previous framing keyframe")
            enabled: !!panel.framing.previous
            onClicked: editor.seekFramingKey(false)
        }
        CutButton {
            objectName: "setFramingKey"
            Layout.fillWidth: true
            text: panel.framing.keyed ? qsTr("Update key") : qsTr("Add key")
            toolIcon: panel.framing.keyed ? "key" : "addKey"
            Accessible.name: panel.framing.keyed ? qsTr("Update framing keyframe") : qsTr("Add framing keyframe")
            enabled: !!panel.framing.inside
            onClicked: {
                forceActiveFocus()
                editor.setClipFraming(scaleMode.currentIndex === 1, horizontal.value, vertical.value, zoom.value, true)
            }
        }
        CutButton {
            toolIcon: "next"
            Accessible.name: qsTr("Next framing keyframe")
            enabled: !!panel.framing.next
            onClicked: editor.seekFramingKey(true)
        }
    }
    CutButton {
        visible: panel.visual
        Layout.fillWidth: true
        text: qsTr("Remove key at playhead")
        toolIcon: "removeKey"
        enabled: !!panel.framing.keyed
        onClicked: editor.removeFramingKey()
    }
}
