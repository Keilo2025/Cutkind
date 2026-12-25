// SPDX-License-Identifier: GPL-3.0-or-later
pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls

MenuBar {
    id: bar
    required property var host
    required property Menu fileMenu
    required property Timeline timeline
    required property CaptionPanel captions
    required property ClipEffects effects
    required property Dialog shortcuts
    required property Dialog guide
    required property Dialog about
    required property bool reframing
    signal useMedia(int index)
    Component.onCompleted: insertMenu(0, fileMenu)

    delegate: MenuBarItem {
        hoverEnabled: true
        palette.mid: down ? "#d998ad" : "#f0b4ca"
        palette.buttonText: highlighted || down ? "#20122d" : "#f6eaf6"
    }

    readonly property bool ready: host.fileCommandsAvailable && !reframing
    readonly property bool workspace: ready && !host.previewExpanded
    readonly property bool editing: workspace && !host.editingText
    readonly property bool clipSelected: editing && !!host.selected.id
    readonly property bool picture: clipSelected && effects.imageAdjustmentsSupported
    readonly property bool transport: ready && !host.editingText && editor.duration > 0
    readonly property bool before: transport && editor.position > 0
    readonly property bool after: transport && editor.position + 1 < editor.duration
    readonly property var asset: host.selectedAsset >= 0 ? editor.media[host.selectedAsset] : null
    readonly property var field: host.editingText ? host.activeFocusItem : null
    readonly property bool selectedText: !!field && field.selectionStart !== field.selectionEnd
    readonly property bool removable: editing && host.hasSelection && !asset?.inUse
    readonly property bool fullScreen: host.visibility === Window.FullScreen
    property bool wasMaximized: false

    // Selecting an active radio item must keep its checkmark, even when the
    // project value stays the same and no change signal is emitted.
    property ActionGroup sizing: ActionGroup {}
    property ActionGroup orientation: ActionGroup {}
    property ActionGroup styles: ActionGroup {}
    property ActionGroup inspectors: ActionGroup {}

    function removeSelection() {
        if (asset)
            editor.removeAsset(host.selectedAsset)
        else if (host.selectedCaption)
            editor.removeCaption(host.selectedCaption)
        else
            editor.remove()
    }

    function showInspector(showEffects) {
        host.captionsOpen = false
        host.effectsOpen = showEffects
        timeline.forceActiveFocus()
    }

    // The native action owns the primary key. Only additional platform bindings
    // need a separate Shortcut. Text controls keep their own key handling.
    component Command: Action {
        id: command
        property var keys: []
        property string label: text
        property string displayKeys: shortcutText.nativeBindings(keys)
        readonly property string tooltip: qsTr("%1 (%2)").arg(label).arg(displayKeys)
        shortcut: bar.field || !keys.length ? "" : keys[0]
        property Shortcut alternatives: Shortcut {
            sequences: command.keys.slice(1)
            enabled: command.enabled && !bar.field
            autoRepeat: false
            onActivated: command.trigger()
        }
    }
    readonly property var shortcutEntries: [
        undo, redo, cut, copy, paste, remove, selectAll, duplicate, ripple, split,
        trimStart, trimEnd, addTitle, snap, play, reverse, pause, forward, previous,
        next, previousEdit, nextEdit, start, end, zoomIn, zoomOut, fit, minimize, help
    ]
    property alias undoKey: undo
    property alias redoKey: redo
    property alias deleteKey: remove
    property alias playKey: play
    property alias previousFrameKey: previous
    property alias nextFrameKey: next

    CutMenu {
        title: qsTr("&Edit")
        objectName: "editMenu"
        Command {
            id: undo
            objectName: "editUndo"
            text: qsTr("Undo")
            keys: shortcutText.standardBindings(StandardKey.Undo)
            enabled: bar.workspace && (bar.field ? bar.field.canUndo : editor.canUndo)
            onTriggered: bar.field ? bar.field.undo() : editor.undo()
        }
        Command {
            id: redo
            objectName: "editRedo"
            text: qsTr("Redo")
            keys: shortcutText.standardBindings(StandardKey.Redo)
            enabled: bar.workspace && (bar.field ? bar.field.canRedo : editor.canRedo)
            onTriggered: bar.field ? bar.field.redo() : editor.redo()
        }
        MenuSeparator {}
        Command {
            id: cut
            objectName: "editCut"
            text: qsTr("Cut")
            keys: shortcutText.standardBindings(StandardKey.Cut)
            enabled: bar.field ? bar.workspace && bar.selectedText && !bar.field.readOnly : bar.removable
            onTriggered: {
                if (bar.field)
                    bar.field.cut()
                else if (editor.copySelection(bar.host.selectedAsset, bar.host.selectedCaption))
                    bar.removeSelection()
            }
        }
        Command {
            id: copy
            objectName: "editCopy"
            text: qsTr("Copy")
            keys: shortcutText.standardBindings(StandardKey.Copy)
            enabled: bar.workspace && (bar.field ? bar.selectedText : bar.host.hasSelection)
            onTriggered: bar.field ? bar.field.copy() : editor.copySelection(bar.host.selectedAsset, bar.host.selectedCaption)
        }
        Command {
            id: paste
            objectName: "editPaste"
            text: qsTr("Paste")
            keys: shortcutText.standardBindings(StandardKey.Paste)
            enabled: bar.workspace && (bar.field ? bar.field.canPaste : editor.canPaste)
            onTriggered: bar.field ? bar.field.paste() : editor.paste()
        }
        Command {
            id: remove
            objectName: "editDelete"
            text: qsTr("Delete")
            label: qsTr("Delete selection")
            keys: ["Backspace", "Delete"]
            displayKeys: keys.join(" / ")
            enabled: bar.field ? bar.workspace && bar.selectedText && !bar.field.readOnly : bar.removable
            onTriggered: bar.field ? bar.field.remove(bar.field.selectionStart, bar.field.selectionEnd) : bar.removeSelection()
        }
        Command {
            id: selectAll
            objectName: "selectAllText"
            text: qsTr("Select All")
            label: qsTr("Select all text")
            keys: shortcutText.standardBindings(StandardKey.SelectAll)
            enabled: bar.workspace && !!bar.field && bar.field.length > 0
            onTriggered: bar.field.selectAll()
        }
        MenuSeparator {}
        Command {
            id: duplicate
            objectName: "editDuplicate"
            text: qsTr("Duplicate Clip")
            keys: ["Ctrl+D"]
            enabled: bar.clipSelected
            onTriggered: {
                editor.duplicateClip()
                bar.timeline.revealPlayhead()
            }
        }
        Command {
            id: ripple
            objectName: "editRipple"
            text: qsTr("Ripple Delete Clip")
            keys: ["Shift+Delete"]
            enabled: bar.clipSelected
            onTriggered: editor.rippleDelete()
        }
    }

    CutMenu {
        title: qsTr("&Clip")
        objectName: "clipMenu"
        Action {
            objectName: "appendMedia"
            text: qsTr("Append Media to Timeline")
            enabled: bar.editing && !!bar.asset && !bar.asset.missing
            onTriggered: bar.useMedia(bar.host.selectedAsset)
        }
        Action {
            objectName: "relinkMedia"
            text: qsTr("Relink Missing Media…")
            enabled: bar.editing && !!bar.asset?.missing
            onTriggered: bar.useMedia(bar.host.selectedAsset)
        }
        MenuSeparator {}
        Command {
            id: split
            objectName: "clipSplit"
            text: qsTr("Split at Playhead")
            keys: ["Ctrl+B"]
            enabled: bar.clipSelected && bar.timeline.playheadInside
                     && editor.position > bar.host.selected.start + bar.host.selected.crossfade
                     && editor.position < bar.host.selected.start + bar.host.selected.frames - bar.host.selected.outgoingCrossfade
            onTriggered: editor.split()
        }
        Command {
            id: trimStart
            objectName: "clipTrimStart"
            text: qsTr("Trim Start to Playhead")
            keys: ["Q"]
            enabled: bar.clipSelected && bar.timeline.playheadInside
            onTriggered: editor.trimToPlayhead(true)
        }
        Command {
            id: trimEnd
            objectName: "clipTrimEnd"
            text: qsTr("Trim End to Playhead")
            keys: ["W"]
            enabled: bar.clipSelected && bar.timeline.playheadInside
            onTriggered: editor.trimToPlayhead(false)
        }
        MenuSeparator {}
        Action {
            objectName: "clipFit"
            ActionGroup.group: bar.sizing
            text: qsTr("Fit to Canvas")
            enabled: bar.picture
            checkable: true
            checked: bar.picture && !bar.host.selected.fill
            onTriggered: editor.setClipFill(false)
        }
        Action {
            objectName: "clipFill"
            ActionGroup.group: bar.sizing
            text: qsTr("Fill Canvas")
            enabled: bar.picture
            checkable: true
            checked: bar.picture && !!bar.host.selected.fill
            onTriggered: editor.setClipFill(true)
        }
        MenuSeparator {}
        Action {
            objectName: "clipEffect"
            text: qsTr("Add Effect…")
            enabled: bar.clipSelected && !!bar.host.selected.canAddEffect
            onTriggered: {
                bar.showInspector(true)
                bar.effects.browse(false)
            }
        }
        Action {
            objectName: "clipTransition"
            text: qsTr("Choose Video Transition…")
            enabled: bar.picture && bar.effects.canCrossfade
            onTriggered: {
                bar.showInspector(true)
                bar.effects.browse(true)
            }
        }
        Action {
            objectName: "removeTransition"
            text: qsTr("Remove Transition")
            enabled: bar.clipSelected && bar.host.selected.crossfade > 0
            onTriggered: editor.setCrossfade(0)
        }
    }

    CutMenu {
        title: qsTr("&Timeline")
        objectName: "timelineMenu"
        Command {
            id: addTitle
            objectName: "timelineTitle"
            text: qsTr("Add Title at Playhead")
            keys: ["Ctrl+T"]
            enabled: bar.editing
            onTriggered: bar.timeline.addTitle()
        }
        Action {
            objectName: "timelineVideoTrack"
            text: qsTr("Add Video Track")
            enabled: bar.editing
            onTriggered: bar.timeline.addVideoTrack()
        }
        Action {
            objectName: "timelineAudioTrack"
            text: qsTr("Add Audio Track")
            enabled: bar.editing
            onTriggered: bar.timeline.addAudioTrack()
        }
        MenuSeparator {}
        Command {
            id: snap
            objectName: "timelineSnap"
            text: qsTr("Snapping")
            keys: ["S"]
            checkable: true
            checked: bar.timeline.snapping
            enabled: bar.editing
            onTriggered: bar.timeline.snapping = !bar.timeline.snapping
        }
        MenuSeparator {}
        Action {
            objectName: "timelinePortrait"
            ActionGroup.group: bar.orientation
            text: qsTr("Vertical Canvas (9:16)")
            checkable: true
            checked: editor.vertical
            enabled: bar.editing
            onTriggered: editor.setVertical(true)
        }
        Action {
            objectName: "timelineLandscape"
            ActionGroup.group: bar.orientation
            text: qsTr("Landscape Canvas (16:9)")
            checkable: true
            checked: !editor.vertical
            enabled: bar.editing
            onTriggered: editor.setVertical(false)
        }
    }

    CutMenu {
        title: qsTr("&Playback")
        objectName: "playbackMenu"
        Command {
            id: play
            objectName: "playPause"
            text: editor.playing ? qsTr("Pause") : qsTr("Play")
            label: qsTr("Play / Pause")
            keys: ["Space"]
            enabled: bar.transport
            onTriggered: editor.togglePlayback()
        }
        Command {
            id: reverse
            objectName: "playReverse"
            text: qsTr("Play in Reverse")
            keys: ["J"]
            enabled: bar.before
            onTriggered: editor.togglePlayback(-1)
        }
        Command {
            id: pause
            objectName: "playStop"
            text: qsTr("Stop Playback")
            keys: ["K"]
            enabled: bar.transport && editor.playing
            onTriggered: editor.togglePlayback(0)
        }
        Command {
            id: forward
            objectName: "playForward"
            text: qsTr("Play Forward")
            keys: ["L"]
            enabled: bar.transport
            onTriggered: editor.togglePlayback(1)
        }
        MenuSeparator {}
        Command {
            id: previous
            objectName: "previousFrame"
            text: qsTr("Previous Frame")
            keys: ["Left"]
            enabled: bar.before
            onTriggered: bar.timeline.stepFrame(-1)
        }
        Command {
            id: next
            objectName: "nextFrame"
            text: qsTr("Next Frame")
            keys: ["Right"]
            enabled: bar.after
            onTriggered: bar.timeline.stepFrame(1)
        }
        Command {
            id: previousEdit
            objectName: "previousEdit"
            text: qsTr("Previous Edit")
            keys: ["Ctrl+Left"]
            enabled: bar.before
            onTriggered: bar.timeline.goToEdit(false)
        }
        Command {
            id: nextEdit
            objectName: "nextEdit"
            text: qsTr("Next Edit")
            keys: ["Ctrl+Right"]
            enabled: bar.after
            onTriggered: bar.timeline.goToEdit(true)
        }
        MenuSeparator {}
        Command {
            id: start
            objectName: "timelineStart"
            text: qsTr("Go to Start")
            keys: ["Home"]
            enabled: bar.before
            onTriggered: bar.timeline.goToFrame(0)
        }
        Command {
            id: end
            objectName: "timelineEnd"
            text: qsTr("Go to End")
            keys: ["End"]
            enabled: bar.after
            onTriggered: bar.timeline.goToFrame(editor.duration - 1)
        }
    }

    CutMenu {
        title: qsTr("Cap&tions")
        objectName: "captionsMenu"
        Action {
            objectName: "captionAdd"
            text: qsTr("Add Caption at Playhead")
            enabled: bar.editing && editor.duration > 0
            onTriggered: {
                bar.host.captionsOpen = true
                bar.captions.addCue()
            }
        }
        Action {
            objectName: "captionGenerate"
            text: editor.captions.length ? qsTr("Regenerate Captions…") : qsTr("Generate Captions")
            enabled: bar.editing && editor.duration > 0 && !editor.exporting && !editor.captionBusy
            onTriggered: {
                bar.host.captionsOpen = true
                bar.host.confirmCaptionReplacement(true)
            }
        }
        Action {
            objectName: "captionCancel"
            text: qsTr("Cancel Generation")
            enabled: bar.workspace && editor.captionBusy
            onTriggered: editor.cancelCaptionJob()
        }
        Action {
            objectName: "captionModel"
            text: qsTr("Choose Transcription Model…")
            enabled: bar.workspace && !editor.captionBusy
            onTriggered: {
                bar.host.captionsOpen = true
                bar.captions.chooseModel()
            }
        }
        MenuSeparator {}
        Action {
            objectName: "captionVisible"
            text: qsTr("Show Captions on Video")
            checkable: true
            checked: editor.captionsVisible
            enabled: bar.editing && editor.captions.length > 0
            onTriggered: editor.setCaptionsVisible(!editor.captionsVisible)
        }
        CutMenu {
            title: qsTr("Caption Style")
            Action {
                objectName: "captionClean"
                ActionGroup.group: bar.styles
                text: qsTr("Clean")
                checkable: true
                checked: editor.captionStyle === 0
                enabled: bar.editing && editor.captions.length > 0
                onTriggered: editor.setCaptionStyle(0)
            }
            Action {
                objectName: "captionPunch"
                ActionGroup.group: bar.styles
                text: qsTr("Punch")
                checkable: true
                checked: editor.captionStyle === 1
                enabled: bar.editing && editor.captions.length > 0
                onTriggered: editor.setCaptionStyle(1)
            }
        }
    }

    CutMenu {
        title: qsTr("&View")
        objectName: "viewMenu"
        Command {
            id: zoomIn
            objectName: "timelineZoomIn"
            text: qsTr("Zoom In on Timeline")
            keys: ["Ctrl++", "Ctrl+="]
            enabled: bar.editing && bar.timeline.canZoomIn
            onTriggered: bar.timeline.zoomBy(1.5)
        }
        Command {
            id: zoomOut
            objectName: "timelineZoomOut"
            text: qsTr("Zoom Out on Timeline")
            keys: ["Ctrl+-"]
            enabled: bar.editing && bar.timeline.canZoomOut
            onTriggered: bar.timeline.zoomBy(1 / 1.5)
        }
        Command {
            id: fit
            objectName: "timelineFit"
            text: qsTr("Fit Timeline to Window")
            keys: ["Ctrl+0"]
            enabled: bar.editing && bar.timeline.endFrame > 0
            onTriggered: bar.timeline.zoomToFit()
        }
        MenuSeparator {}
        Action {
            objectName: "viewPreview"
            text: bar.host.previewExpanded ? qsTr("Back to Editor") : qsTr("Expand Preview")
            enabled: bar.ready && editor.duration > 0
            onTriggered: bar.host.previewExpanded = !bar.host.previewExpanded
        }
        Action {
            objectName: "viewFullScreen"
            text: bar.fullScreen ? qsTr("Exit Full Screen") : qsTr("Enter Full Screen")
            enabled: bar.ready
            onTriggered: {
                if (bar.fullScreen) {
                    bar.wasMaximized ? bar.host.showMaximized() : bar.host.showNormal()
                } else {
                    bar.wasMaximized = bar.host.visibility === Window.Maximized
                    bar.host.showFullScreen()
                }
            }
        }
    }

    CutMenu {
        title: qsTr("&Window")
        objectName: "windowMenu"
        Command {
            id: minimize
            objectName: "windowMinimize"
            text: qsTr("Minimize")
            keys: ["Ctrl+M"]
            enabled: bar.ready && !bar.fullScreen && bar.host.visibility !== Window.Minimized
            onTriggered: bar.host.showMinimized()
        }
        Action {
            objectName: "windowZoom"
            text: bar.host.visibility === Window.Maximized ? qsTr("Restore Window") : qsTr("Zoom")
            enabled: bar.ready && !bar.fullScreen
            onTriggered: bar.host.visibility === Window.Maximized ? bar.host.showNormal() : bar.host.showMaximized()
        }
        MenuSeparator {}
        Action {
            objectName: "windowInspector"
            ActionGroup.group: bar.inspectors
            text: qsTr("Clip Inspector")
            enabled: bar.workspace
            checkable: true
            checked: !bar.host.captionsOpen && !bar.host.effectsOpen && !bar.host.previewExpanded
            onTriggered: bar.showInspector(false)
        }
        Action {
            objectName: "windowEffects"
            ActionGroup.group: bar.inspectors
            text: qsTr("Effects Inspector")
            enabled: bar.workspace && !!bar.host.selected.id
            checkable: true
            checked: !bar.host.captionsOpen && bar.host.effectsOpen && !bar.host.previewExpanded
            onTriggered: bar.showInspector(true)
        }
        Action {
            objectName: "windowCaptions"
            text: qsTr("Captions Panel")
            enabled: bar.workspace
            checkable: true
            checked: bar.host.captionsOpen && !bar.host.previewExpanded
            onTriggered: bar.host.captionsOpen = !bar.host.captionsOpen
        }
    }

    CutMenu {
        title: qsTr("&Help")
        objectName: "helpMenu"
        Action {
            objectName: "helpGuide"
            text: qsTr("Cutkind Help")
            enabled: bar.ready
            onTriggered: {
                if (editor.playing) editor.togglePlayback()
                bar.guide.open()
            }
        }
        Command {
            id: help
            objectName: "helpShortcuts"
            text: qsTr("Keyboard Shortcuts")
            keys: ["?", "Shift+?"]
            displayKeys: keys[0]
            enabled: bar.ready
            onTriggered: bar.shortcuts.open()
        }
        // Qt moves this action to the macOS application menu by its About title.
        Action {
            objectName: "aboutCutkind"
            text: qsTr("About Cutkind")
            enabled: bar.ready
            onTriggered: bar.about.open()
        }
    }
}
