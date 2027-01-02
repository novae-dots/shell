pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Caelestia.Config
import qs.components
import qs.services

// NOTE(fork): the shelf's tools opening out of the notch (see services/ShelfTools.qml). The notch steps aside
// and this takes its place at its size, grows into the panel, and shrinks back into it on the way out. Its
// surface is drawn with every other panel's (modules/drawers/ContentWindow.qml). Out of the bar they are one
// of its popouts instead (modules/bar/popouts/ShelfPopout.qml)
Item {
    id: root

    required property ShellScreen screen
    // The notch, or where it would be: how big it was when last seen, bubbles and all
    required property var notch
    required property real insetLeft
    required property real insetRight

    readonly property bool shouldBeActive: ShelfTools.openOn(root.screen, "notch")
    property real offsetScale: shouldBeActive ? 0 : 1
    readonly property real prog: 1 - offsetScale

    readonly property real padding: Tokens.padding.large
    readonly property real fullWidth: ((content.item as Item)?.implicitWidth ?? 0) + padding * 2
    readonly property real fullHeight: ((content.item as Item)?.implicitHeight ?? 0) + padding * 2

    // Nothing to grow out of where the notch is put away: it comes out of the edge itself
    readonly property bool fromNotch: Config.notch.enabled && root.notch.emptyWorkspace && root.notch.coverW > 0
    readonly property real baseWidth: fromNotch ? root.notch.coverL + root.notch.coverW + root.notch.coverR : 200
    readonly property real baseHeight: fromNotch ? root.notch.coverH : 0
    readonly property real baseX: fromNotch ? root.notch.coverLeft - root.insetLeft - root.notch.coverL : (parent.width - baseWidth + root.insetRight - root.insetLeft) / 2

    // On the notch's own alignment, kept inside the frame
    readonly property real fullX: Math.max(0, Math.min(parent.width - fullWidth, baseX + (baseWidth - fullWidth) / 2))

    // Follows the content as it changes, but is not behind it on the way in
    property real easedHeight: fullHeight

    visible: offsetScale < 0.999
    clip: true

    x: baseX + (fullX - baseX) * prog
    y: 0
    width: Math.max(0, baseWidth + (fullWidth - baseWidth) * prog)
    height: Math.max(0, baseHeight + (easedHeight - baseHeight) * prog)

    focus: shouldBeActive
    Keys.onEscapePressed: ShelfTools.close()

    Behavior on offsetScale {
        Anim {}
    }

    Behavior on easedHeight {
        enabled: root.prog > 0.9

        Anim {}
    }

    Loader {
        id: content

        anchors.top: parent.top
        anchors.topMargin: root.padding
        anchors.horizontalCenter: parent.horizontalCenter

        active: root.shouldBeActive || root.visible
        opacity: Math.max(0, Math.min(1, (root.prog - 0.4) / 0.6))

        sourceComponent: Content {}
    }
}
