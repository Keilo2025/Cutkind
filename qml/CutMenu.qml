// SPDX-License-Identifier: GPL-3.0-or-later
import QtQuick.Controls

Menu {
    // Qt creates rows for both Action objects and nested menus.
    delegate: CutMenuItem {}
}
