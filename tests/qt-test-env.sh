#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Sourced by UI tests. Direct launches can resolve qt.conf relative to
# Contents/MacOS instead of Contents. Leave unbundled Qt builds alone.
if [[ "$1" == */Contents/MacOS/* ]]; then
    contents="$(cd "$(dirname "$1")/.." && pwd)"
    if [[ -d "$contents/Frameworks/QtCore.framework" ]]; then
        if [[ "${QT_QPA_PLATFORM:-}" == offscreen && ! -f "$contents/PlugIns/platforms/libqoffscreen.dylib" &&
              -z "${QT_PLUGIN_PATH:-}" && -z "${QT_QPA_PLATFORM_PLUGIN_PATH:-}" ]]; then
            echo "Missing libqoffscreen.dylib in $contents/PlugIns/platforms. Use a test bundle with Qt's offscreen plugin." >&2
            return 1
        fi
        export QT_PLUGIN_PATH="$contents/PlugIns${QT_PLUGIN_PATH:+:$QT_PLUGIN_PATH}"
        export QML_IMPORT_PATH="$contents/Resources/qml${QML_IMPORT_PATH:+:$QML_IMPORT_PATH}"
    fi
fi
