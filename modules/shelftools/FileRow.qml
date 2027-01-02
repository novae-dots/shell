pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Caelestia.Config
import Caelestia.Scheme
import qs.components
import qs.components.controls
import qs.components.widgets
import qs.modules.nexus.common

// A file in the shelf's tools: the file itself, which can be dragged out from here as well, its name
// and a line about it, and then a tick to choose it by or how far along it is
ConnectedRect {
    id: root

    // The file on the shelf, or null for one that is not on it, which gets the glyph instead
    property var item: null
    property string glyph
    property color glyphColour: Colours.palette.onSurfaceVariant
    property alias text: label.text
    property alias subtext: subLabel.text
    property alias icon: tick.text
    property alias iconColour: tick.color
    property alias badge: badgeText.text
    property bool interactive: true
    property bool disabled
    // From 0 to 1, or under 0 for no bar. Endless for one that cannot tell how far it is
    property real progress: -1
    property bool endless

    signal clicked

    Layout.fillWidth: true
    implicitHeight: row.implicitHeight + Tokens.padding.small * 2

    StateLayer {
        visible: root.interactive
        disabled: root.disabled
        onClicked: root.clicked()
    }

    RowLayout {
        id: row

        anchors.left: parent.left
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        anchors.leftMargin: Tokens.padding.large
        anchors.rightMargin: Tokens.padding.large
        spacing: Tokens.spacing.medium
        opacity: root.disabled ? 0.5 : 1

        Loader {
            Layout.preferredWidth: 40
            Layout.preferredHeight: 40
            sourceComponent: root.item ? tile : mark
        }

        ColumnLayout {
            Layout.fillWidth: true
            spacing: 0

            StyledText {
                id: label

                Layout.fillWidth: true
                elide: Text.ElideMiddle
            }

            StyledText {
                id: subLabel

                Layout.fillWidth: true
                visible: text !== ""
                color: Colours.palette.outline
                font: Tokens.font.label.small
                elide: Text.ElideRight
            }

            StyledProgressBar {
                Layout.fillWidth: true
                Layout.topMargin: Tokens.spacing.extraSmall
                visible: root.progress >= 0 || root.endless
                value: Math.max(0, root.progress)
                indeterminate: root.endless
            }
        }

        StyledText {
            id: badgeText

            visible: text !== ""
            color: Colours.palette.tertiary
            font: Tokens.font.label.large
        }

        MaterialIcon {
            id: tick

            visible: text !== ""
            fill: 1
            fontStyle: Tokens.font.icon.medium
        }
    }

    Component {
        id: tile

        ShelfTile {
            item: root.item
            size: 40
        }
    }

    Component {
        id: mark

        MaterialIcon {
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
            text: root.glyph
            color: root.glyphColour
            fontStyle: Tokens.font.icon.large
        }
    }
}
