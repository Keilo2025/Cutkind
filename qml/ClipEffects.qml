// SPDX-License-Identifier: GPL-3.0-or-later
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

ColumnLayout {
    id: panel
    required property var selectedClip
    required property EffectBrowser browser
    required property color muted
    property bool visual: selectedClip.kind !== "Audio"
    property bool speedSupported: !selectedClip.hasTiming && (selectedClip.kind === "Video" || selectedClip.kind === "Audio")
    signal editTiming()
    property bool imageAdjustmentsSupported: selectedClip.kind === "Video" || selectedClip.kind === "Image"
    readonly property bool canCrossfade: editor.crossfadeLimit > 0
    readonly property bool grading: gradeDialog.visible
    GradeDialog { id: gradeDialog }
    property var framing: ({})
    property point panLimits
    spacing: 7

    function browse(transitions) {
        browser.browse(transitions, transitions ? crossfade.value : 15)
    }

    function loadFraming() {
        framing = editor.framingAtPlayhead()
        panLimits = editor.clipPanLimits(framing.zoom ?? 100)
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
        curve.currentIndex = selectedClip.easing || 0
        soundStyle.currentIndex = Math.max(0, soundStyle.indexOfValue(selectedClip.mixStyle || "dissolve"))
        blend.currentIndex = Math.max(0, blend.indexOfValue(selectedClip.blend || "normal"))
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

    RowLayout {
        Layout.fillWidth: true
        CutButton {
            objectName: "browseEffects"
            text: panel.visual ? qsTr("Add effect") : qsTr("Add sound effect")
            toolIcon: "effects"
            Layout.fillWidth: true
            leftPadding: 7
            rightPadding: 7
            enabled: !!panel.selectedClip.canAddEffect
            shortcutHint: qsTr("Browse effects for this clip")
            onClicked: panel.browse(false)
        }
        CutButton {
            objectName: "browseTransitions"
            visible: panel.imageAdjustmentsSupported
            text: qsTr("Transitions")
            toolIcon: "transition"
            Layout.fillWidth: true
            leftPadding: 7
            rightPadding: 7
            shortcutHint: qsTr("Choose a transition from the preceding clip")
            onClicked: panel.browse(true)
        }
    }
    EffectStack {
        Layout.fillWidth: true
        entries: panel.selectedClip.stack || []
        inside: editor.position >= panel.selectedClip.start
                && editor.position < panel.selectedClip.start + panel.selectedClip.frames
        visible: entries.length > 0
    }
    Section {
        text: (panel.visual ? (panel.selectedClip.mixName || qsTr("Cross dissolve"))
                            : qsTr("Audio crossfade")) + qsTr(" (fr)")
        visible: panel.canCrossfade
    }
    CutComboBox {
        id: soundStyle
        objectName: "audioTransition"
        visible: panel.canCrossfade && !panel.visual
        Layout.fillWidth: true
        model: editor.audioTransitions
        textRole: "name"
        valueRole: "id"
        Accessible.name: qsTr("Audio transition style")
    }
    RowLayout {
        visible: panel.canCrossfade
        Layout.fillWidth: true
        Field {
            id: crossfade
            objectName: "crossfadeFrames"
            from: 2
            to: Math.max(2, editor.crossfadeLimit)
            // Recompute after the range changes when switching tracks or undoing an edit.
            value: panel.selectedClip.crossfade || Math.min(15, to)
            Accessible.name: qsTr("Transition length in frames")
        }
        CutButton {
            objectName: "applyCrossfade"
            text: panel.selectedClip.crossfade ? qsTr("Set") : qsTr("Add")
            enabled: crossfade.value !== panel.selectedClip.crossfade
                     || (panel.visual ? curve.currentIndex !== panel.selectedClip.easing
                                      : soundStyle.currentValue !== panel.selectedClip.mixStyle)
            Accessible.name: qsTr("Apply transition from previous clip")
            shortcutHint: qsTr("Overlap this clip with the previous one and shift later clips on this track by the same amount.")
            onClicked: {
                forceActiveFocus()
                editor.setClipTransition(crossfade.value,
                    panel.visual ? panel.selectedClip.mixStyle : soundStyle.currentValue,
                    panel.visual ? curve.currentIndex : 0)
            }
        }
        CutButton {
            objectName: "removeCrossfade"
            visible: !!panel.selectedClip.crossfade
            toolIcon: "delete"
            Accessible.name: qsTr("Remove transition")
            shortcutHint: qsTr("Remove transition and restore the cut")
            onClicked: { forceActiveFocus(); editor.setCrossfade(0) }
        }
    }
    RowLayout {
        Layout.fillWidth: true
        visible: panel.canCrossfade && panel.visual && !!panel.selectedClip.crossfade
        FieldLabel { text: qsTr("Picture easing") }
        CutComboBox {
            id: curve
            Layout.fillWidth: true
            model: panel.browser.curves
            Accessible.name: qsTr("Picture easing")
        }
    }
    Section { text: qsTr("Playback speed (%)"); visible: panel.speedSupported }
    RowLayout {
        visible: panel.speedSupported
        Layout.fillWidth: true
        Field { id: speed; objectName: "clipSpeed"; from: 25; to: 400; stepSize: 25; Accessible.name: qsTr("Playback speed percentage") }
        CutButton {
            objectName: "applySpeed"
            text: qsTr("Apply")
            toolIcon: "speed"
            Accessible.name: qsTr("Apply speed")
            onClicked: { forceActiveFocus(); editor.setClipSpeed(speed.value) }
        }
    }

    CutButton {
        objectName: "openEffectTiming"
        visible: panel.selectedClip.kind === "Video"
        Layout.fillWidth: true
        text: qsTr("Speed ramp & freeze…")
        toolIcon: "speed"
        selected: !!panel.selectedClip.hasTiming
        onClicked: panel.editTiming()
    }
    Section { text: panel.visual ? qsTr("Clip fades") : qsTr("Audio fades") }
    GridLayout {
        columns: 2
        Layout.fillWidth: true
        FieldLabel { text: qsTr("Fade in (fr)") }
        Field {
            id: enter
            objectName: "fadeIn"
            to: Math.max(0, (panel.selectedClip.frames ?? 1) - (panel.visual ? 1 : 0))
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
    CutComboBox {
        id: transition
        objectName: "edgeStyle"
        visible: panel.visual
        Layout.fillWidth: true
        model: editor.fadeNames
        Accessible.name: qsTr("Transition type")
        ToolTip.visible: hovered
        ToolTip.text: qsTr("The clip enters with this effect and exits in reverse. Set either length to zero to skip that edge.")
    }
    CheckBox {
        id: audioFade
        visible: panel.selectedClip.kind === "Video" && !!panel.selectedClip.supportsAudio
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

    FieldLabel {
        visible: panel.selectedClip.kind !== "Title" && !panel.canCrossfade
        Layout.fillWidth: true
        wrapMode: Text.Wrap
        text: qsTr("For a transition, select the second of two clips that touch on the same track. Each needs at least 3 free frames.")
    }

    Section { text: qsTr("Layer blend mode"); visible: panel.visual }
    CutComboBox {
        id: blend
        objectName: "blendMode"
        Layout.fillWidth: true
        visible: panel.visual
        model: editor.blendModes
        textRole: "name"
        valueRole: "id"
        Accessible.name: qsTr("Layer blend mode")
        onActivated: editor.setBlendMode(currentValue)
        ToolTip.visible: hovered
        ToolTip.text: qsTr("Combine this clip with the picture on the tracks below.")
    }

    CutButton {
        objectName: "colorGrade"
        text: panel.selectedClip.graded ? qsTr("Edit color grade") : qsTr("Color correction & grading")
        Layout.fillWidth: true
        visible: panel.imageAdjustmentsSupported
        onClicked: gradeDialog.open()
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
    CutComboBox {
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
        Field {
            id: horizontal
            objectName: "framingX"
            to: Math.max(100, panel.panLimits.x, Math.abs(panel.framing.x ?? 0))
            from: -to
            stepSize: 5
            Accessible.name: qsTr("Horizontal offset percentage")
        }
        FieldLabel { text: qsTr("Y offset %") }
        Field {
            id: vertical
            objectName: "framingY"
            to: Math.max(100, panel.panLimits.y, Math.abs(panel.framing.y ?? 0))
            from: -to
            stepSize: 5
            Accessible.name: qsTr("Vertical offset percentage")
        }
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
