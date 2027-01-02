import QtQuick
import QtQuick.Layouts
import Caelestia.Config
import Caelestia.I18n
import Caelestia.Scheme
import qs.components
import qs.components.controls
import qs.components.filedialog
import qs.utils

// NOTE(fork): a folder, with a button to pick another and one to go back to the usual one
ConnectedRect {
    id: root

    property alias label: label.text
    property string folder
    property bool resettable

    signal chosen(path: string)
    signal reset

    searchLabel: root.label
    Layout.fillWidth: true
    implicitHeight: row.implicitHeight + Tokens.padding.medium * 2

    FileDialog {
        id: dialog

        // The dialog's path is the folder split into its parts, the first being empty for the root
        initialDir: root.folder.replace(/\/+$/, "").split("/")
        title: Tr.tr("Select a folder")
        folderMode: true
        onAccepted: path => root.chosen(path)
    }

    RowLayout {
        id: row

        anchors.fill: parent
        anchors.margins: Tokens.padding.medium
        anchors.leftMargin: Tokens.padding.largeIncreased
        spacing: Tokens.spacing.medium

        ColumnLayout {
            Layout.fillWidth: true
            spacing: 0

            StyledText {
                id: label

                Layout.fillWidth: true
                font: Tokens.font.body.small
                elide: Text.ElideRight
            }

            StyledText {
                Layout.fillWidth: true
                text: Paths.shortenHome(root.folder)
                color: Colours.palette.outline
                font: Tokens.font.label.small
                elide: Text.ElideMiddle
            }
        }

        IconButton {
            visible: root.resettable
            icon: "restart_alt"
            type: IconButton.Text
            onClicked: root.reset()
        }

        IconButton {
            icon: "folder_open"
            type: IconButton.Text
            onClicked: dialog.open()
        }
    }
}
