// SPDX-License-Identifier: GPL-3.0-or-later
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

Popup {
    id: options
    objectName: "exportOptions"
    parent: Overlay.overlay
    anchors.centerIn: parent
    width: 466
    padding: 22
    modal: true
    focus: true
    closePolicy: Popup.CloseOnEscape
    background: Rectangle { radius: 12; color: "#211b2b"; border.color: "#57415e" }

    property var format: editor.exportFormats[0]
    property int resolution: 1080
    property bool compact: false
    readonly property size customSize: Qt.size(Number(widthInput.text), Number(heightInput.text))
    readonly property var summary: visible && editor.duration > 0
        ? editor.exportSummary(format.extension, resolution, compact, customSize) : ({})
    readonly property bool valid: !!summary.estimate
    readonly property string fileName: editor.exportFileName(nameInput.text, format.extension)
    property string exportError: ""
    signal chooseFolder()

    function exportTo(folder, replace = false) {
        exportError = ""
        editor.exportVideo(folder, nameInput.text, format.extension, resolution, compact, customSize, replace)
        if (editor.exporting)
            close()
        else if (!replaceDialog.visible)
            exportError = editor.status
    }

    Connections {
        target: editor
        function onExportReplacementRequested(folder, fileName) {
            replaceDialog.folder = folder
            replaceDialog.fileName = fileName
            replaceDialog.open()
        }
    }

    Dialog {
        id: replaceDialog
        parent: Overlay.overlay
        anchors.centerIn: parent
        property url folder
        property string fileName
        title: qsTr("Replace existing video?")
        modal: true
        closePolicy: Popup.CloseOnEscape
        onAccepted: options.exportTo(folder, true)
        ColumnLayout {
            spacing: 16
            Label {
                Layout.preferredWidth: 340
                text: qsTr("“%1” already exists in this folder.").arg(replaceDialog.fileName)
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
            }
            RowLayout {
                Layout.alignment: Qt.AlignRight
                CutButton {
                    objectName: "cancelReplaceExport"
                    text: qsTr("Cancel")
                    onClicked: replaceDialog.reject()
                }
                CutButton {
                    objectName: "replaceExport"
                    text: qsTr("Replace")
                    primary: true
                    onClicked: replaceDialog.accept()
                }
            }
        }
    }

    function selectPreset(size) {
        resolution = size.height
        widthInput.text = String(editor.vertical ? size.height : size.width)
        heightInput.text = String(editor.vertical ? size.width : size.height)
    }

    onAboutToShow: {
        nameInput.text = editor.projectName
        exportError = ""
        if (resolution !== 0)
            selectPreset(editor.exportSizes.find(size => size.height === resolution))
    }

    component ExportField: TextField {
        id: field
        Layout.fillWidth: true
        implicitHeight: 32
        selectByMouse: true
        background: Rectangle {
            radius: 5
            color: "#191520"
            border.color: field.activeFocus ? "#f0b4ca" : "#51435e"
        }
    }

    component Dimension: ExportField {
        Layout.preferredWidth: 72
        horizontalAlignment: TextInput.AlignHCenter
        inputMethodHints: Qt.ImhDigitsOnly
        validator: RegularExpressionValidator { regularExpression: /[0-9]{0,9}/ }
        onTextEdited: options.resolution = 0
    }

    component Choice: CutButton {
        Layout.fillWidth: true
        Layout.preferredWidth: 1
        Accessible.checkable: true
        Accessible.checked: selected
    }

    contentItem: ColumnLayout {
        spacing: 10
        RowLayout {
            Layout.fillWidth: true
            Layout.bottomMargin: 6
            spacing: 14
            Label { text: qsTr("Export video"); font.pixelSize: 21; font.weight: Font.DemiBold }
            Label {
                text: editor.projectName
                textFormat: Text.PlainText
                color: "#b8a9c1"
                Layout.fillWidth: true
                horizontalAlignment: Text.AlignRight
                elide: Text.ElideMiddle
            }
        }
        RowLayout {
            Label { text: qsTr("File name"); font.weight: Font.DemiBold }
            ExportField {
                id: nameInput
                objectName: "exportName"
                Accessible.name: qsTr("File name")
                Layout.preferredWidth: 1
                onTextChanged: options.exportError = ""
            }
            Label {
                objectName: "exportSuffix"
                text: "." + options.format.extension
                visible: !nameInput.text.trim().toLowerCase().endsWith(text)
                color: "#b8a9c1"
            }
        }
        Label {
            Layout.fillWidth: true
            visible: !options.fileName || !!options.exportError
            color: "#f0b4ca"
            wrapMode: Text.Wrap
            textFormat: Text.PlainText
            text: options.exportError || qsTr("Enter a file name without a path or extension.")
        }
        RowLayout {
            Label { text: qsTr("Format"); font.weight: Font.DemiBold; Layout.fillWidth: true }
            Label { text: options.format.codecs; color: "#b8a9c1" }
        }
        RowLayout {
            spacing: 6
            Repeater {
                model: editor.exportFormats
                Choice {
                    required property var modelData
                    objectName: "exportFormat_" + modelData.extension
                    text: modelData.name
                    selected: options.format.extension === modelData.extension
                    onClicked: {
                        const name = nameInput.text.trim()
                        const suffix = "." + options.format.extension
                        if (name.toLowerCase().endsWith(suffix))
                            nameInput.text = name.slice(0, -suffix.length)
                        options.format = modelData
                        options.exportError = ""
                    }
                }
            }
        }
        RowLayout {
            Layout.topMargin: 8
            Label { text: qsTr("Resolution"); font.weight: Font.DemiBold; Layout.fillWidth: true }
            Label {
                objectName: "exportAspect"
                text: options.valid ? options.summary.aspect + "  ·  30 fps" : "30 fps"
                color: "#b8a9c1"
            }
        }
        GridLayout {
            columns: 3
            columnSpacing: 6
            rowSpacing: 6
            Repeater {
                model: editor.exportSizes
                Choice {
                    id: preset
                    required property size modelData
                    readonly property int pixels: modelData.height
                    readonly property string dimensions: editor.vertical
                        ? pixels + " × " + modelData.width : modelData.width + " × " + pixels
                    objectName: "exportSize_" + pixels
                    text: pixels === 2160 ? "4K UHD" : pixels + "p"
                    implicitHeight: 55
                    Accessible.name: text + ", " + dimensions
                    selected: options.resolution === pixels
                    onClicked: options.selectPreset(modelData)
                    contentItem: Column {
                        anchors.centerIn: parent
                        Label {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: preset.text
                            color: preset.selected ? "#f0b4ca" : "#f5eaf5"
                            font.weight: Font.DemiBold
                        }
                        Label {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: preset.dimensions
                            color: preset.selected ? "#f5eaf5" : "#b8a9c1"
                            font.pixelSize: 12
                        }
                    }
                }
            }
        }
        RowLayout {
            Layout.fillWidth: true
            spacing: 9
            CutButton {
                objectName: "exportCustom"
                text: qsTr("Custom")
                selected: options.resolution === 0
                Accessible.checkable: true
                Accessible.checked: selected
                onClicked: {
                    options.resolution = 0
                    widthInput.forceActiveFocus()
                    widthInput.selectAll()
                }
            }
            Label { text: qsTr("Width"); color: "#b8a9c1" }
            Dimension {
                id: widthInput
                objectName: "exportWidth"
                Accessible.name: qsTr("Width in pixels")
                onAccepted: { heightInput.forceActiveFocus(); heightInput.selectAll() }
            }
            Label { text: "×"; color: "#b8a9c1" }
            Label { text: qsTr("Height"); color: "#b8a9c1" }
            Dimension {
                id: heightInput
                objectName: "exportHeight"
                Accessible.name: qsTr("Height in pixels")
            }
            Label { text: "px"; color: "#b8a9c1" }
        }
        Label {
            objectName: "exportSizeHint"
            color: options.valid ? "#b8a9c1" : "#f0b4ca"
            text: options.valid && options.resolution === 0
                ? qsTr("Each clip keeps its Fit or Fill setting in the new frame.")
                : qsTr("Enter even numbers from 16 to 4096 for both dimensions.")
            font.pixelSize: 12
        }
        Label { text: qsTr("Quality"); font.weight: Font.DemiBold; Layout.topMargin: 8 }
        RowLayout {
            spacing: 6
            Choice {
                objectName: "exportHigh"
                text: qsTr("High quality")
                selected: !options.compact
                onClicked: options.compact = false
            }
            Choice {
                objectName: "exportCompact"
                text: qsTr("Smaller file")
                selected: options.compact
                onClicked: options.compact = true
            }
        }
        Rectangle { Layout.fillWidth: true; Layout.topMargin: 10; height: 1; color: "#45364f" }
        RowLayout {
            Layout.fillWidth: true
            Label { text: qsTr("Estimated file size"); Layout.fillWidth: true; font.weight: Font.DemiBold }
            Label {
                objectName: "exportEstimate"
                text: options.summary.estimate || "—"
                color: "#f0b4ca"
                font.weight: Font.DemiBold
                font.pixelSize: 16
            }
        }
        Label {
            text: qsTr("Actual size varies with motion and detail.")
            color: "#b8a9c1"
            font.pixelSize: 12
            Layout.topMargin: -6
        }
        RowLayout {
            Layout.alignment: Qt.AlignRight
            Layout.topMargin: 6
            spacing: 8
            CutButton { text: qsTr("Cancel"); quiet: true; onClicked: options.close() }
            CutButton {
                objectName: "chooseExportFolder"
                text: qsTr("Choose folder…")
                primary: true
                enabled: options.valid && !!options.fileName
                onClicked: options.chooseFolder()
            }
        }
    }
}
