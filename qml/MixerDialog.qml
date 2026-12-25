// SPDX-License-Identifier: GPL-3.0-or-later
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

Popup {
    id: panel
    parent: Overlay.overlay
    anchors.centerIn: parent
    modal: true
    focus: true
    padding: 16
    width: 500
    closePolicy: Popup.CloseOnEscape
    background: Rectangle { radius: 12; color: "#211b2b"; border.color: "#57415e" }
    property var draft
    property var points: []
    property int lane
    readonly property var buses: ["direct", "dialogue", "music", "effects"]

    function storeTrack() {
        draft.tracks[lane] = {volume: gain.value, fadeIn: rise.value, fadeOut: fall.value,
                              bus: buses[bus.currentIndex], noise: noise.value, speech: speech.checked, keys: points}
    }
    function loadTrack(id) {
        lane = id
        let t = draft.tracks[id]
        gain.value = t.volume
        rise.value = t.fadeIn
        fall.value = t.fadeOut
        bus.currentIndex = buses.indexOf(t.bus)
        noise.value = t.noise
        speech.checked = t.speech
        points = t.keys
        frame.value = editor.position
        loadKey()
    }
    function loadKey() {
        let p = points.find(k => k.frame === frame.value)
        keyVolume.value = p ? p.volume : 100
    }
    onAboutToShow: {
        if (editor.playing) editor.togglePlayback()
        draft = JSON.parse(JSON.stringify(editor.mixer()))
        tracks.model = editor.tracks.filter(t => draft.tracks[t.id] !== undefined)
            .map(t => ({ id: t.id, name: t.kind + " " + t.number }))
        tracks.currentIndex = tracks.indexOfValue(editor.selection.track)
        loadTrack(editor.selection.track)
        dialogue.value = draft.dialogue
        music.value = draft.music
        effects.value = draft.effects
        duck.value = draft.duck
    }
    component Level: RowLayout {
        id: row
        required property string label
        property alias value: number.value
        property int maximum: 100
        Layout.fillWidth: true
        Label { text: row.label; Layout.preferredWidth: 148 }
        Slider {
            Layout.fillWidth: true
            Accessible.name: row.label
            to: row.maximum
            stepSize: 1
            value: number.value
            onMoved: number.value = Math.round(value)
        }
        SpinBox {
            id: number
            Accessible.name: row.label
            Layout.preferredWidth: 134
            to: row.maximum
            editable: true
        }
    }

    contentItem: ColumnLayout {
        spacing: 4
        RowLayout {
            Label { text: qsTr("Audio mixer"); font.pixelSize: 18; font.bold: true; Layout.fillWidth: true }
            CutComboBox {
                id: tracks
                Accessible.name: qsTr("Track")
                valueRole: "id"
                textRole: "name"
                onActivated: { panel.storeTrack(); panel.loadTrack(currentValue) }
            }
            CutComboBox {
                id: bus
                objectName: "mixBus"
                Accessible.name: qsTr("Submix bus")
                model: [qsTr("Direct"), qsTr("Dialogue"), qsTr("Music"), qsTr("Effects")]
            }
        }
        Level { id: gain; label: qsTr("Track volume %"); objectName: "trackGain" }
        Level { id: rise; label: qsTr("Fade in (frames)"); maximum: 300 }
        Level { id: fall; label: qsTr("Fade out (frames)"); maximum: 300 }
        Level { id: noise; label: qsTr("Noise reduction %") }
        CheckBox { id: speech; text: qsTr("Speech cleanup · gate and compress voice") }
        Label { text: qsTr("Volume keyframes"); font.bold: true; color: "#f0b4ca" }
        RowLayout {
            Label { text: qsTr("Frame") }
            SpinBox {
                id: frame
                Accessible.name: qsTr("Timeline frame")
                editable: true
                to: Math.max(0, editor.duration - 1, panel.points.length ? panel.points[panel.points.length - 1].frame : 0)
                Layout.preferredWidth: 150
                onValueModified: panel.loadKey()
            }
            SpinBox { id: keyVolume; Layout.preferredWidth: 134; objectName: "mixKeyVolume"; Accessible.name: qsTr("Keyframe volume percent"); to: 100; editable: true }
            Label { text: "%" }
            CutButton {
                objectName: "mixSetKey"
                text: qsTr("Set key")
                onClicked: {
                    let list = panel.points.filter(k => k.frame !== frame.value)
                    list.push({frame: frame.value, volume: keyVolume.value})
                    panel.points = list.sort((a,b) => a.frame - b.frame)
                }
            }
        }
        RowLayout {
            CutComboBox {
                id: keys
                Layout.fillWidth: true
                Accessible.name: qsTr("Volume keyframes")
                model: panel.points.map(k => qsTr("Frame %1   ·   %2%").arg(k.frame).arg(k.volume))
                currentIndex: panel.points.findIndex(k => k.frame === frame.value)
                displayText: currentIndex < 0 ? qsTr("%1 saved keys").arg(panel.points.length) : currentText
                onActivated: { frame.value = panel.points[currentIndex].frame; panel.loadKey() }
            }
            CutButton {
                text: qsTr("Remove key")
                visible: keys.currentIndex >= 0
                onClicked: panel.points = panel.points.filter(k => k.frame !== frame.value)
            }
        }
        Label { text: qsTr("Shared submix levels"); font.bold: true; color: "#f0b4ca" }
        Level { id: dialogue; label: qsTr("Dialogue %") }
        Level { id: music; label: qsTr("Music %") }
        Level { id: effects; label: qsTr("Effects %") }
        Level { id: duck; label: qsTr("Duck music by %") }
        Label { text: qsTr("Dialogue activity lowers all tracks routed to Music."); color: "#b8a9c1" }
        RowLayout {
            CutButton {
                text: qsTr("Reset track")
                onClicked: {
                    panel.draft.tracks[panel.lane] = {volume: 100, fadeIn: 0, fadeOut: 0, noise: 0,
                                                      speech: false, keys: [], bus: "direct"}
                    panel.loadTrack(panel.lane)
                }
            }
            Item { Layout.fillWidth: true }
            CutButton { text: qsTr("Cancel"); onClicked: panel.close() }
            CutButton {
                text: qsTr("Apply")
                objectName: "applyMixer"
                primary: true
                onClicked: {
                    forceActiveFocus()
                    panel.storeTrack()
                    if (editor.applyMixer({tracks: panel.draft.tracks, dialogue: dialogue.value,
                                           music: music.value, effects: effects.value, duck: duck.value}))
                        panel.close()
                }
            }
        }
    }
}
