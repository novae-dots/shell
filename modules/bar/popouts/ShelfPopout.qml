pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Caelestia.Config
import Caelestia.I18n
import Caelestia.Scheme
import qs.components
import qs.components.controls
import qs.components.widgets
import qs.services
import qs.modules.shelftools as ShelfToolsModule

// NOTE(fork): the drop shelf out of the bar: the files on it, to drag back out, and its tools in their place
// once those are asked for
Loader {
    id: root

    required property bool tools

    sourceComponent: root.tools ? toolsComp : filesComp

    Component {
        id: toolsComp

        ShelfToolsModule.Content {}
    }

    Component {
        id: filesComp

        ColumnLayout {
            spacing: Tokens.spacing.medium

            StyledText {
                text: Shelf.count > 0 ? Tr.tr("Shelf · %1").arg(Shelf.count) : Tr.tr("Shelf")
                color: Colours.palette.onSurfaceVariant
                font: Tokens.font.label.medium
            }

            GridLayout {
                columns: 4
                columnSpacing: Tokens.spacing.small
                rowSpacing: Tokens.spacing.small

                Repeater {
                    model: Shelf.items.slice(-12).reverse()

                    ShelfTile {
                        required property var modelData

                        Layout.preferredWidth: 68
                        item: modelData
                        size: 48
                        showName: true
                    }
                }
            }

            RowLayout {
                Layout.fillWidth: true
                Layout.minimumWidth: 200
                spacing: Tokens.spacing.extraSmall

                IconTextButton {
                    icon: "handyman"
                    text: Tr.trCtx("Tools", "button")
                    type: IconTextButton.Tonal
                    onClicked: ShelfTools.show(ShelfTools.screenOf(root))
                }

                StyledText {
                    Layout.fillWidth: true
                    Layout.leftMargin: Tokens.spacing.small
                    text: Shelf.count > 12 ? Tr.trCtx("+%1 more", "files on the shelf").arg(Shelf.count - 12) : ""
                    color: Colours.palette.outline
                    font: Tokens.font.label.small
                }

                Repeater {
                    model: Shelf.files.length === 0 ? [] : Plugins.shareTargets

                    IconButton {
                        required property var modelData

                        icon: modelData.icon
                        type: IconButton.Text
                        padding: Tokens.padding.extraSmall
                        font: Tokens.font.icon.small
                        onClicked: Shelf.sendTo(modelData)
                    }
                }

                IconButton {
                    icon: "delete_sweep"
                    type: IconButton.Text
                    padding: Tokens.padding.extraSmall
                    font: Tokens.font.icon.small
                    onClicked: Shelf.clear()
                }
            }
        }
    }
}
