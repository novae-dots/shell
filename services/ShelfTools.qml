pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import Caelestia
import Caelestia.I18n
import qs.services

// NOTE(fork): the drop shelf's file tools: archives, smaller copies and other formats, made from what
// is on the shelf (services/Shelf.qml) through scripts/caelestia-files.py. The originals stay as they
// are; what is made lands beside them, and on the shelf to be dragged on from there.
//
// They open out of whichever of the notch and the bar has the shelf (modules/shelftools). The work belongs
// to the shell rather than to that panel, so it can be closed on a long video and says how it went when it
// is opened again.
Singleton {
    id: root

    readonly property string scriptPath: Quickshell.shellPath("scripts/caelestia-files.py")

    property bool open
    // Where they are open: the screen, and out of its "notch" or its "bar"
    property ShellScreen screen
    property string host: "notch"

    // What each file on the shelf is and can be turned into, by its path:
    // { kind, size, targets, shrink, needs }
    property var info: ({})
    property list<string> archives
    // Whether that has been looked at yet, so nothing is called missing before it is
    property bool known

    // One for each thing being made, in order:
    // { path, name, state: "waiting" | "working" | "done" | "same" | "error" | "stopped", value, out, before, after, text },
    // where "same" is a file that would not have got any smaller
    property var jobs: []
    readonly property bool busy: proc.running
    readonly property int finished: jobs.filter(j => j.state === "done").length
    readonly property int failed: jobs.filter(j => j.state === "error").length

    // On the screen asked for, or the one in use. Asked again, it puts them away
    function show(on: ShellScreen): void {
        const parts = on ? ShellState.componentsFor(on) : ShellState.componentsForActive();
        if (!parts)
            return;
        if (root.openOn(parts.modelData, root.host)) {
            root.close();
            return;
        }
        root.open = false;
        root.screen = parts.modelData;
        root.host = !parts.panels?.notch?.takesShelf && parts.bar?.takesShelf ? "bar" : "notch";
        root.open = true;
        Shelf.peek = false;
    }

    function openOn(screen: ShellScreen, host: string): bool {
        return root.open && root.screen === screen && root.host === host;
    }

    function screenOf(item: Item): ShellScreen {
        return (item.QsWindow.window as QsWindow)?.screen ?? null;
    }

    // How the last of it went has been seen by now, unless it is still going
    function close(): void {
        root.open = false;
        root.clear();
    }

    function archive(paths: var, format: string, name: string): void {
        root.start(["archive", format, name], paths, [root.job(paths[0], `${name}.${format}`)]);
    }

    function shrink(paths: var, level: string): void {
        root.start(["shrink", level], paths, paths.map(p => root.job(p, root.nameOf(p))));
    }

    function convert(paths: var, format: string): void {
        root.start(["convert", format], paths, paths.map(p => root.job(p, root.nameOf(p))));
    }

    function cancel(): void {
        proc.running = false;
    }

    function clear(): void {
        if (!root.busy)
            root.jobs = [];
    }

    function nameOf(path: string): string {
        return path.slice(path.lastIndexOf("/") + 1);
    }

    function job(path: string, name: string): var {
        return {
            path,
            name,
            state: "waiting",
            value: -1,
            out: "",
            before: 0,
            after: 0,
            text: ""
        };
    }

    function start(tool: var, paths: var, jobs: var): void {
        if (root.busy || paths.length === 0)
            return;
        root.jobs = jobs;
        proc.command = ["python3", root.scriptPath, ...tool, "--", ...paths];
        proc.running = true;
    }

    function update(index: int, change: var): void {
        root.jobs = root.jobs.map((j, i) => i === index ? Object.assign({}, j, change) : j);
    }

    function problem(reason: string, message: string): string {
        switch (reason) {
        case "no-gain":
            return Tr.tr("Already as small as it gets");
        case "missing":
            return Tr.tr("The file is gone");
        case "no-tool":
            // TRANSLATORS: %1 = the name of a program
            return Tr.tr("Needs %1").arg(message);
        case "no-sound":
            return Tr.tr("It has no sound");
        case "no-text":
            return Tr.tr("It has no text in it, only pictures");
        case "no-space":
            return Tr.tr("The disk is full");
        case "unsupported":
            return Tr.tr("Not possible with this file");
        default:
            return message || Tr.tr("It did not work");
        }
    }

    function read(line: string): void {
        let said;
        try {
            said = JSON.parse(line);
        } catch (e) {
            return;
        }
        if (said.type === "start") {
            root.update(said.index, {
                state: "working"
            });
        } else if (said.type === "progress") {
            root.update(said.index, {
                value: said.value
            });
        } else if (said.type === "done") {
            root.update(said.index, {
                state: "done",
                out: said.out,
                name: root.nameOf(said.out),
                before: said.before,
                after: said.after
            });
            Shelf.add([said.out]);
        } else if (said.type === "error") {
            root.update(said.index, {
                state: said.reason === "no-gain" ? "same" : "error",
                text: root.problem(said.reason, said.message)
            });
        }
    }

    // Looks at what is on the shelf again
    function refresh(): void {
        if (!root.open)
            return;
        if (infoProc.running) {
            infoProc.again = true;
            return;
        }
        infoProc.command = ["python3", root.scriptPath, "info", "--", ...Shelf.items.map(i => i.path)];
        infoProc.running = true;
    }

    onOpenChanged: refresh()

    Connections {
        function onItemsChanged(): void {
            root.refresh();
        }

        target: Shelf
    }

    Process {
        id: infoProc

        property bool again

        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const said = JSON.parse(text);
                    const info = {};
                    for (const f of said.files)
                        info[f.path] = f;
                    root.info = info;
                    root.archives = said.archives;
                    root.known = true;
                } catch (e) {
                    console.warn("Shelf tools: could not look at the files:", e);
                }
            }
        }
        onExited: {
            if (!again)
                return;
            again = false;
            root.refresh();
        }
    }

    Process {
        id: proc

        stdout: SplitParser {
            onRead: line => root.read(line)
        }
        stderr: StdioCollector {
            id: said
        }
        onExited: code => {
            if (code !== 0 && said.text.trim())
                console.warn("Shelf tools:", said.text.trim());
            root.jobs = root.jobs.map(j => j.state === "waiting" || j.state === "working" ? Object.assign({}, j, {
                state: "stopped"
            }) : j);
            if (root.open || root.jobs.some(j => j.state === "stopped"))
                return;
            if (root.failed > 0)
                Toaster.toast(Tr.tr("Some files did not work"), Tr.tr("Open the shelf's tools to see why"), "error", Toast.Warning);
            else if (root.finished === 0)
                Toaster.toast(Tr.tr("Nothing made smaller"), Tr.tr("The files are already as small as they get"), "inventory_2");
            else
                Toaster.toast(Tr.tr("Files ready"), root.finished === 1 ? root.jobs.find(j => j.state === "done").name : Tr.tr("They are on the shelf"), "inventory_2", Toast.Success);
        }
    }
}
