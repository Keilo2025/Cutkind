// SPDX-License-Identifier: GPL-3.0-or-later
import QtQuick
import QtQuick.Shapes

Item {
    id: icon
    required property string name
    required property color ink
    implicitWidth: 16
    implicitHeight: 16
    clip: true

    readonly property var paths: ({
        split: "M6 6a3 3 0 1 0 0 6a3 3 0 1 0 0-6 M6 16a3 3 0 1 0 0 6a3 3 0 1 0 0-6 M8.5 11l11 9 M8.5 17l11-9",
        delete: "M4 6h16 M9 6V3h6v3 M6 6l1 15h10l1-15 M10 10v7 M14 10v7",
        tools: "M4 6h5m4 0h7 M4 12h10m4 0h2 M4 18h2m4 0h10 M9 4v4 M14 10v4 M6 16v4",
        title: "M4 6V4h16v2 M12 4v16 M8 20h8",
        addTrack: "M3 4h18v5H3z M3 14h8v5H3z M18 13v8 M14 17h8",
        video: "M3 6h12v12H3z M15 10l6-3v10l-6-3",
        audio: "M3 10v4 M7 6v12 M11 3v18 M15 8v8 M19 5v14 M22 10v4",
        eye: "M2 12Q6 5 12 5T22 12Q18 19 12 19T2 12Z M15 12a3 3 0 1 1-6 0a3 3 0 1 1 6 0",
        eyeOff: "M3 3l18 18 M9 5.5Q10.5 5 12 5Q18 5 22 12Q21 14 19 16 M5 8Q3 10 2 12Q6 19 12 19Q14 19 16 18 M9 10a3 3 0 0 0 5 5",
        speaker: "M3 9h4l5-4v14l-5-4H3Z M16 9q3 3 0 6 M19 6q6 6 0 12",
        speakerOff: "M3 9h4l5-4v14l-5-4H3Z M16 9l6 6 M22 9l-6 6",
        snap: "M5 4h4v9a3 3 0 0 0 6 0V4h4v9a7 7 0 0 1-14 0z M5 8h4 M15 8h4",
        duplicate: "M8 8h12v12H8z M16 4H4v12 M14 11v6 M11 14h6",
        ripple: "M20 5v14 M4 12h12 M8 8l-4 4 4 4 M13 9v6",
        trimStart: "M5 4v16 M20 12H9 M13 8l-4 4 4 4",
        trimEnd: "M19 4v16 M4 12h11 M11 8l4 4-4 4",
        effects: "M12 3l2.3 6.7L21 12l-6.7 2.3L12 21l-2.3-6.7L3 12l6.7-2.3z M19 3v4 M17 5h4",
        captions: "M3 5h18v14H3z M10 10c-3-2-4 5 0 4 M17 10c-3-2-4 5 0 4",
        speed: "M4 17a8 8 0 1 1 16 0H4z M12 15l4-4 M7 12l1 1 M12 8v1",
        marker: "M5 3h14v10l-7 7-7-7z M9 9h6 M12 6v6",
        removeMarker: "M5 3h14v10l-7 7-7-7z M9 9h6",
        layers: "M2 7l10-5 10 5-10 5z M2 12l10 5 10-5 M2 17l10 5 10-5",
        fade: "M4 20V4 M4 20h16 M7 17l5-5 4-2 4-1",
        crop: "M7 3v14h14 M3 7h14v14 M10 14l4-4",
        zoomIn: "M17 10a7 7 0 1 1-14 0a7 7 0 1 1 14 0 M15 15l6 6 M7 10h6 M10 7v6",
        zoomOut: "M17 10a7 7 0 1 1-14 0a7 7 0 1 1 14 0 M15 15l6 6 M7 10h6",
        expand: "M9 3H3v6 M15 3h6v6 M3 15v6h6 M21 15v6h-6",
        collapse: "M3 9h6V3 M21 9h-6V3 M9 21v-6H3 M15 21v-6h6",
        key: "M12 3l9 9-9 9-9-9z",
        addKey: "M12 3l9 9-9 9-9-9z M9 12h6 M12 9v6",
        removeKey: "M12 3l9 9-9 9-9-9z M9 12h6",
        undo: "M8 5l-5 5 5 5 M3 10h11a5 5 0 0 1 0 10h-3",
        redo: "M16 5l5 5-5 5 M21 10H10a5 5 0 0 0 0 10h3",
        previous: "M15 5l-7 7 7 7",
        next: "M9 5l7 7-7 7",
        play: "M7 4l13 8-13 8z",
        pause: "M9 5v14 M15 5v14",
        check: "M5 12l4 4L19 6",
        up: "M5 15l7-7 7 7",
        down: "M5 9l7 7 7-7",
        close: "M5 5l14 14M19 5L5 19",
        external: "M6 18L18 6M7 6h11v11",
        transition: "M3 5h18v14H3z M3 5l18 14 M3 19L21 5"
    })

    Shape {
        width: 24
        height: 24
        layer.enabled: true
        transform: Scale { xScale: icon.width / 24; yScale: icon.height / 24 }
        ShapePath {
            strokeWidth: 1.8
            strokeColor: icon.ink
            fillColor: "transparent"
            capStyle: ShapePath.RoundCap
            joinStyle: ShapePath.RoundJoin
            PathSvg { path: icon.paths[icon.name] || "" }
        }
    }
}
