// SPDX-License-Identifier: GPL-3.0-or-later
import QtQuick
import QtQuick.Controls

ComboBox {
    id: control
    hoverEnabled: true

    // Qt Basic paints the open field with mid and its arrow with dark.
    palette.mid: "#503854"
    palette.dark: "#f6eaf6"
    palette.light: "#f0b4ca"
    palette.midlight: "#d998ad"
    palette.highlight: "#f0b4ca"
    palette.highlightedText: "#20122d"

    delegate: ItemDelegate {
        id: row
        required property int index
        width: ListView.view.width
        text: control.textAt(index)
        font.weight: index === control.currentIndex ? Font.DemiBold : Font.Normal
        highlighted: index === control.highlightedIndex || down || visualFocus
        hoverEnabled: control.hoverEnabled
        palette: control.palette
        // Effect names such as "Black & white" are literal, without menu mnemonics.
        contentItem: Text {
            text: row.text
            textFormat: Text.PlainText
            color: row.highlighted ? row.palette.highlightedText : row.palette.text
            font: row.font
            elide: Text.ElideRight
            verticalAlignment: Text.AlignVCenter
        }
    }
}
