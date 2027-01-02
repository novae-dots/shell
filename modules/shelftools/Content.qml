pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Caelestia.Config
import Caelestia.I18n
import Caelestia.Scheme
import qs.components
import qs.components.containers
import qs.components.controls
import qs.services
import qs.utils

// The shelf's tools: which one along the top, the files it is for, and what to make of them. While it
// works, and until it is told that is enough, what is being made takes their place
Item {
    id: root

    // How tall the list of files gets before it scrolls
    readonly property real maxListHeight: 300
    readonly property list<string> tools: ["archive", "shrink", "convert"]
    property string tool: "archive"
    property string format: "zip"
    property string level: "balanced"
    property string target

    // Paths that have been unticked. Everything on the shelf starts out ticked, what is dropped later too
    property var unticked: []

    readonly property var items: Shelf.items.slice().reverse()
    readonly property var chosen: items.filter(i => canUse(i.path) && !unticked.includes(i.path)).map(i => i.path)
    readonly property bool working: ShelfTools.jobs.length > 0

    // Every format one of the ticked files can be turned into. Picking one leaves out those that cannot
    readonly property var targets: {
        const found = [];
        for (const i of items.filter(i => !unticked.includes(i.path)))
            found.push(...(ShelfTools.info[i.path]?.targets ?? []).filter(t => !found.includes(t)));
        return found;
    }
    readonly property string activeTarget: targets.includes(target) ? target : ""
    readonly property string archiveName: nameField.text.trim() || nameField.placeholder

    readonly property bool ready: chosen.length > 0 && (tool === "archive" ? ShelfTools.archives.length > 0 : tool === "shrink" || activeTarget !== "")

    function canUse(path: string): bool {
        const info = ShelfTools.info[path];
        if (!info || info.kind === "missing")
            return false;
        if (tool === "convert")
            return activeTarget ? info.targets.includes(activeTarget) : info.targets.length > 0;
        return tool === "archive" || info.shrink;
    }

    // Under a file's name: its size, or why this tool has nothing for it
    function describe(path: string): string {
        const info = ShelfTools.info[path];
        if (!info)
            return "";
        if (canUse(path))
            return info.kind === "folder" ? Tr.tr("Folder") : Strings.bytes(info.size ?? 0);
        if (info.kind === "missing")
            return ShelfTools.problem("missing", "");
        if (info.needs)
            return ShelfTools.problem("no-tool", info.needs);
        if (tool === "convert" && info.targets.length > 0) {
            const own = path.slice(path.lastIndexOf(".") + 1).toLowerCase().replace(/^jpeg$/, "jpg");
            // TRANSLATORS: %1 = a file format, such as PNG
            return (own === activeTarget ? Tr.tr("Already %1") : Tr.tr("Cannot be made into %1")).arg(activeTarget.toUpperCase());
        }
        return tool === "shrink" ? Tr.tr("Can only be made smaller in an archive") : Tr.tr("Nothing to convert it to");
    }

    function start(): void {
        if (!ready || ShelfTools.busy)
            return;
        if (tool === "archive")
            ShelfTools.archive(chosen, format, archiveName);
        else if (tool === "shrink")
            ShelfTools.shrink(chosen, level);
        else
            ShelfTools.convert(chosen, activeTarget);
    }

    implicitWidth: 460
    implicitHeight: layout.implicitHeight

    // So Escape puts them away from the start
    Component.onCompleted: root.forceActiveFocus()

    ColumnLayout {
        id: layout

        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        spacing: Tokens.spacing.medium

        SegmentedBar {
            Layout.fillWidth: true
            enabled: !ShelfTools.busy
            opacity: enabled ? 1 : 0.5
            model: [
                {
                    icon: "folder_zip",
                    text: Tr.tr("Archive")
                },
                {
                    icon: "compress",
                    text: Tr.trCtx("Shrink", "file size")
                },
                {
                    icon: "swap_horiz",
                    text: Tr.tr("Convert")
                }
            ]
            currentIndex: root.tools.indexOf(root.tool)
            onActivated: index => {
                root.tool = root.tools[index];
                ShelfTools.clear();
            }
        }

        VerticalFadeFlickable {
            id: flickable

            Layout.fillWidth: true
            Layout.preferredHeight: Math.min(contentHeight, root.maxListHeight)
            contentHeight: root.working ? jobList.implicitHeight : fileList.implicitHeight
            clip: true

            ColumnLayout {
                id: fileList

                width: flickable.width
                visible: !root.working
                spacing: Tokens.spacing.extraSmall / 2

                StyledText {
                    Layout.fillWidth: true
                    Layout.topMargin: Tokens.padding.large
                    Layout.bottomMargin: Tokens.padding.large
                    visible: Shelf.count === 0
                    horizontalAlignment: Text.AlignHCenter
                    text: Tr.tr("Drop files on the shelf to use them here")
                    color: Colours.palette.onSurfaceVariant
                    wrapMode: Text.WordWrap
                }

                Repeater {
                    model: root.items

                    FileRow {
                        required property var modelData
                        required property int index

                        readonly property bool usable: root.canUse(modelData.path)

                        first: index === 0
                        last: index === root.items.length - 1
                        item: modelData
                        text: modelData.name
                        subtext: root.describe(modelData.path)
                        disabled: !usable
                        icon: usable && !root.unticked.includes(modelData.path) ? "check_circle" : "radio_button_unchecked"
                        iconColour: usable && !root.unticked.includes(modelData.path) ? Colours.palette.primary : Colours.palette.outline
                        onClicked: root.unticked = root.unticked.includes(modelData.path) ? root.unticked.filter(p => p !== modelData.path) : [...root.unticked, modelData.path]
                    }
                }
            }

            ColumnLayout {
                id: jobList

                width: flickable.width
                visible: root.working
                spacing: Tokens.spacing.extraSmall / 2

                Repeater {
                    // By number, so a row stays itself while what it shows moves on
                    model: ShelfTools.jobs.length

                    FileRow {
                        required property int index

                        readonly property var job: ShelfTools.jobs[index] ?? null
                        readonly property string stage: job?.state ?? ""

                        first: index === 0
                        last: index === ShelfTools.jobs.length - 1
                        interactive: false
                        item: Shelf.items.find(i => i.path === job?.out) ?? null
                        glyph: stage === "error" ? "error" : stage === "stopped" ? "block" : stage === "same" ? "check" : "draft"
                        glyphColour: stage === "error" ? Colours.palette.error : Colours.palette.onSurfaceVariant
                        text: job?.name ?? ""
                        subtext: {
                            switch (stage) {
                            case "waiting":
                                return Tr.tr("Waiting");
                            case "stopped":
                                return Tr.tr("Stopped");
                            case "error":
                            case "same":
                                return job.text;
                            case "done":
                                // TRANSLATORS: %1 = the size before, %2 = the size after
                                return Tr.tr("%1 → %2").arg(Strings.bytes(job.before)).arg(Strings.bytes(job.after));
                            default:
                                return job?.value >= 0 ? Strings.percentOne(job.value) : Tr.tr("Working…");
                            }
                        }
                        progress: stage === "working" ? Math.max(0, job.value) : -1
                        endless: stage === "working" && job.value < 0
                        badge: {
                            if (stage !== "done" || root.tool === "convert" || job.before <= 0 || job.after >= job.before)
                                return "";
                            return "−" + Strings.percentOne(1 - job.after / job.before);
                        }
                    }
                }
            }
        }

        // What to make of them
        ColumnLayout {
            Layout.fillWidth: true
            visible: !root.working && Shelf.count > 0
            spacing: Tokens.spacing.small

            StyledText {
                Layout.fillWidth: true
                visible: text !== ""
                text: {
                    if (root.tool === "archive")
                        return ShelfTools.archives.length > 0 || !ShelfTools.known ? Tr.tr("Format") : ShelfTools.problem("no-tool", "bsdtar");
                    if (root.tool === "shrink")
                        return Tr.tr("How much smaller");
                    return root.targets.length > 0 ? Tr.tr("Convert to") : "";
                }
                color: Colours.palette.onSurfaceVariant
                font: Tokens.font.label.medium
                wrapMode: Text.WordWrap
            }

            Flow {
                Layout.fillWidth: true
                spacing: Tokens.spacing.extraSmall

                Repeater {
                    model: root.tool === "archive" ? ShelfTools.archives : root.tool === "convert" ? root.targets : ["light", "balanced", "strong"]

                    TextButton {
                        required property string modelData

                        text: {
                            switch (modelData) {
                            case "light":
                                return Tr.trCtx("A little", "file size");
                            case "balanced":
                                return Tr.trCtx("Balanced", "file size");
                            case "strong":
                                return Tr.trCtx("As small as possible", "file size");
                            default:
                                return modelData.startsWith("tar") ? modelData : modelData.toUpperCase();
                            }
                        }
                        isToggle: true
                        optimistic: false
                        checked: modelData === (root.tool === "archive" ? root.format : root.tool === "convert" ? root.activeTarget : root.level)
                        onClicked: {
                            if (root.tool === "archive")
                                root.format = modelData;
                            else if (root.tool === "convert")
                                root.target = modelData;
                            else
                                root.level = modelData;
                        }
                    }
                }
            }

            StyledText {
                Layout.fillWidth: true
                visible: root.tool === "shrink"
                text: root.level === "light" ? Tr.tr("Hard to tell from the original") : root.level === "balanced" ? Tr.tr("Some detail goes, which is rarely noticed") : Tr.tr("Visibly rougher, and large pictures and videos are scaled down")
                color: Colours.palette.outline
                font: Tokens.font.label.small
                wrapMode: Text.WordWrap
            }

            StyledTextField {
                id: nameField

                // A lone file's own name, without its ending
                readonly property string placeholder: {
                    if (root.chosen.length !== 1)
                        return Tr.tr("Archive");
                    const name = ShelfTools.nameOf(root.chosen[0]);
                    return ShelfTools.info[root.chosen[0]]?.kind === "folder" ? name : name.replace(/(.)\.[^.]+$/, "$1");
                }

                Layout.fillWidth: true
                Layout.topMargin: Tokens.spacing.small
                visible: root.tool === "archive"
                verticalPadding: Tokens.padding.medium
                // TRANSLATORS: %1 = the name the archive gets if the field is left empty
                placeholderText: activeFocus || text ? Tr.tr("Name") : Tr.tr("Name: %1").arg(placeholder)
                maximumLength: 120
                onAccepted: root.start()
            }
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: Tokens.spacing.medium

            StyledText {
                Layout.fillWidth: true
                text: {
                    if (!root.working)
                        return Shelf.count > 0 ? Tr.tr("The originals stay as they are") : "";
                    if (ShelfTools.busy)
                        return Tr.tr("You can close this while it works");
                    return ShelfTools.finished > 0 ? Tr.tr("Saved beside the original, and on the shelf") : "";
                }
                color: Colours.palette.onSurfaceVariant
                font: Tokens.font.label.small
                wrapMode: Text.WordWrap
            }

            TextButton {
                type: ShelfTools.busy ? TextButton.Tonal : TextButton.Filled
                isRound: true
                horizontalPadding: Tokens.padding.large
                disabled: !root.working && !root.ready
                text: {
                    if (ShelfTools.busy)
                        return Tr.trCtx("Stop", "button");
                    if (root.working)
                        return Tr.trCtx("Done", "button");
                    return root.tool === "archive" ? Tr.trCtx("Create archive", "button") : root.tool === "shrink" ? Tr.trCtx("Shrink", "button") : Tr.trCtx("Convert", "button");
                }
                onClicked: {
                    if (ShelfTools.busy)
                        ShelfTools.cancel();
                    else if (root.working)
                        ShelfTools.clear();
                    else
                        root.start();
                }
            }
        }
    }
}
