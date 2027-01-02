import QtQuick
import Quickshell
import Caelestia.Config
import Caelestia.Scheme
import qs.components
import qs.services

// NOTE(fork): the notch's drop shelf, in the bar while the notch is not showing it - the same fallback the
// download ring takes (see modules/bar/components/DownloadRing.qml). Hovering it opens what is on the shelf,
// pressing it the shelf's tools, and while a file is dragged over the bar it is where to let go
StyledRect {
    id: root

    required property ShellScreen screen
    property bool dropping

    implicitWidth: Tokens.sizes.bar.innerWidth
    implicitHeight: Tokens.sizes.bar.innerWidth

    color: root.dropping ? Colours.palette.primary : Colours.tPalette.surfaceContainer
    radius: Tokens.rounding.full

    MaterialIcon {
        anchors.centerIn: parent
        text: root.dropping ? "move_to_inbox" : "inventory_2"
        color: root.dropping ? Colours.palette.onPrimary : Colours.palette.primary
        fontStyle: Tokens.font.icon.small
    }

    StyledRect {
        anchors.right: parent.right
        anchors.bottom: parent.bottom

        visible: Shelf.count > 0 && !root.dropping
        implicitWidth: Math.max(implicitHeight, count.implicitWidth + Tokens.padding.small)
        implicitHeight: count.implicitHeight
        radius: Tokens.rounding.full
        color: Colours.palette.primary

        StyledText {
            id: count

            anchors.centerIn: parent
            text: Shelf.count
            color: Colours.palette.onPrimary
            font: Tokens.font.label.small
        }
    }

    StateLayer {
        radius: Tokens.rounding.full
        color: Colours.palette.primary
        onClicked: ShelfTools.show(root.screen)
    }
}
