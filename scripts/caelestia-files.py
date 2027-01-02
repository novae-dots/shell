#!/usr/bin/env python3
"""The drop shelf's file tools: packs files into an archive, makes them smaller, or converts them.

    caelestia-files.py info -- PATH...
    caelestia-files.py archive FORMAT NAME -- PATH...
    caelestia-files.py shrink light|balanced|strong -- PATH...
    caelestia-files.py convert FORMAT -- PATH...

"info" prints one JSON object: what each file is and can be turned into, and which archives can be
made. The others print a JSON line as each thing happens:

    {"type": "start", "index": 0, "path": "/a/b.mp4"}
    {"type": "progress", "index": 0, "value": 0.42}
    {"type": "done", "index": 0, "path": "/a/b.mp4", "out": "/a/b-small.mp4", "before": 9, "after": 4}
    {"type": "error", "index": 0, "path": "/a/b.mp4", "reason": "no-gain" | "missing" | "unsupported" |
     "no-tool" | "no-sound" | "no-text" |
     "no-space" | "failed", "message": ...}

The original is never touched and nothing is overwritten: the result goes beside it under a name that
is free, or into the downloads folder where that one cannot be written to. The work is done in a
hidden folder next to the result, which goes away with it, also when this is told to stop.

The tools only ever see that folder and plain names in it. Several of them read meaning into a file
name (a % or a [0] in ImageMagick, an @ in bsdtar), which a name off the shelf must not set off.
"""

from __future__ import annotations

import errno
import json
import mimetypes
import os
import re
import shutil
import signal
import subprocess
import sys
import tempfile
from functools import cache
from pathlib import Path

ARCHIVES = {
    "zip": ["--format", "zip"],
    "7z": ["--format", "7zip"],
    "tar.gz": ["--format", "pax", "--gzip"],
    "tar.xz": ["--format", "pax", "--xz"],
    "tar.zst": ["--format", "pax", "--zstd"],
}

# What ImageMagick calls each kind of picture, and the ending it gets
IMAGES = {
    "image/jpeg": ("jpeg", "jpg"),
    "image/png": ("png", "png"),
    "image/webp": ("webp", "webp"),
    "image/avif": ("avif", "avif"),
    "image/heic": ("heic", "heic"),
    "image/heif": ("heic", "heic"),
    "image/jxl": ("jxl", "jxl"),
    "image/gif": ("gif", "gif"),
    "image/tiff": ("tiff", "tiff"),
    "image/bmp": ("bmp", "bmp"),
    "image/x-ms-bmp": ("bmp", "bmp"),
    "image/vnd.microsoft.icon": ("ico", "ico"),
    "image/x-icon": ("ico", "ico"),
    "image/svg+xml": ("svg", "svg"),
}
IMAGE_TARGETS = ["png", "jpg", "webp", "avif", "jxl", "gif", "tiff", "bmp", "ico", "pdf"]
VIDEO_TARGETS = ["mp4", "mkv", "webm", "mov", "gif", "mp3", "m4a", "opus"]
AUDIO_TARGETS = ["mp3", "m4a", "opus", "ogg", "flac", "wav"]
PDF_TARGETS = ["png", "jpg", "txt"]
OFFICE = [
    ({"docx", "doc", "odt", "rtf", "txt"}, ["pdf", "docx", "odt", "rtf", "txt"]),
    ({"xlsx", "xls", "ods", "csv"}, ["pdf", "xlsx", "ods", "csv"]),
    ({"pptx", "ppt", "odp"}, ["pdf", "pptx", "odp"]),
]

LEVELS = ["light", "balanced", "strong"]
IMAGE_QUALITY = {"light": 85, "balanced": 75, "strong": 60}
VIDEO_CRF = {"light": 23, "balanced": 27, "strong": 31}
AUDIO_RATE = {"light": "160k", "balanced": "128k", "strong": "96k"}
PDF_SETTINGS = {"light": "/printer", "balanced": "/ebook", "strong": "/screen"}

AUDIO_CODECS = {
    "mp3": ["-c:a", "libmp3lame"],
    "m4a": ["-c:a", "aac"],
    "aac": ["-c:a", "aac"],
    "opus": ["-c:a", "libopus"],
    "ogg": ["-c:a", "libvorbis"],
    "flac": ["-c:a", "flac"],
    "wav": ["-c:a", "pcm_s16le"],
}
# What each kind of video file can hold as it is, so changing only the file around it costs nothing
HOLDS = {
    "mp4": ({"h264", "hevc", "av1"}, {"aac", "mp3", "ac3", "eac3"}),
    "mov": ({"h264", "hevc"}, {"aac", "mp3"}),
    "webm": ({"vp8", "vp9", "av1"}, {"opus", "vorbis"}),
}
TEXT_SUBTITLES = {"subrip", "ass", "ssa", "webvtt", "mov_text"}

running: subprocess.Popen | None = None


class Problem(Exception):
    def __init__(self, reason: str, message: str = "") -> None:
        super().__init__(message)
        self.reason = reason
        self.message = message


def emit(**obj: object) -> None:
    print(json.dumps(obj, separators=(",", ":")), flush=True)


def stop(*_: object) -> None:
    # Leaves through the with-blocks, which take the work folder with them
    if running and running.poll() is None:
        running.terminate()
    sys.exit(1)


def have(tool: str) -> bool:
    return shutil.which(tool) is not None


def office() -> str | None:
    return shutil.which("soffice") or shutil.which("libreoffice")


def ask(command: list[str]) -> str:
    try:
        return subprocess.run(command, stdin=subprocess.DEVNULL, capture_output=True, text=True, errors="replace").stdout
    except OSError:
        return ""


@cache
def encoders() -> set[str]:
    return {line.split()[1] for line in ask(["ffmpeg", "-hide_banner", "-encoders"]).splitlines() if len(line.split()) > 1}


@cache
def writable() -> set[str]:
    """The picture formats this ImageMagick can write."""
    found = re.findall(r"^\s*(\w+)\*?\s+\w+\s+.w.", ask(["magick", "-list", "format"]), re.M)
    return {name.lower() for name in found}


# --- What a file is ---


def suffix(path: str) -> str:
    return Path(path).suffix[1:].lower()


def mimes(paths: list[str]) -> list[str]:
    lines = ask(["file", "-b", "-L", "--mime-type", "--", *paths]).splitlines() if paths else []
    return [line.strip() for line in lines] + [""] * (len(paths) - len(lines))


def kind_of(path: str, mime: str) -> str:
    """One of folder, image, video, audio, pdf, office and other."""
    ext = suffix(path)
    if os.path.isdir(path):
        return "folder"
    if any(ext in reads for reads, _ in OFFICE):
        return "office"
    if mime in ("application/octet-stream", "application/ogg", ""):
        mime = mimetypes.guess_type(path)[0] or mime
    if mime in IMAGES:
        return "image"
    if mime == "application/pdf":
        return "pdf"
    # An m4a is an mp4 with no picture in it, and is often called a video
    if mime.startswith("audio/") or (mime.startswith("video/") and ext in ("m4a", "m4b", "oga", "opus", "weba")):
        return "audio"
    if mime.startswith("video/"):
        return "video"
    return "other"


def image_type(path: str, mime: str) -> tuple[str, str]:
    return IMAGES.get(mime) or IMAGES[mimetypes.guess_type(path)[0] or ""]


def targets(path: str, kind: str, mime: str) -> list[str]:
    own = suffix(path)
    if kind == "image" and have("magick"):
        own = image_type(path, mime)[1]
        found = [t for t in IMAGE_TARGETS if t in writable()]
        if own == "gif" and have("ffmpeg"):
            found.append("mp4")
        if own == "svg" and not have("rsvg-convert"):
            return []
    elif kind == "video" and have("ffmpeg"):
        found = VIDEO_TARGETS
    elif kind == "audio" and have("ffmpeg"):
        found = AUDIO_TARGETS
    elif kind == "pdf" and have("pdftoppm"):
        found = PDF_TARGETS
    elif kind == "office" and office():
        found = next(writes for reads, writes in OFFICE if own in reads)
    else:
        found = []
    return [t for t in found if t != own]


def shrinkable(path: str, kind: str, mime: str) -> bool:
    if kind == "image":
        return have("magick") and image_type(path, mime)[1] in ("jpg", "png", "webp", "avif", "heic", "jxl", "gif", "tiff", "bmp")
    if kind in ("video", "audio"):
        return have("ffmpeg")
    return kind == "pdf" and have("gs")


def needs(kind: str) -> str:
    """The program that is missing for this kind of file, or nothing."""
    wanted = {"image": ("magick", "ImageMagick"), "video": ("ffmpeg", "FFmpeg"), "audio": ("ffmpeg", "FFmpeg"), "pdf": ("gs", "Ghostscript")}
    if kind == "office":
        return "" if office() else "LibreOffice"
    tool, name = wanted.get(kind, ("", ""))
    return name if tool and not have(tool) else ""


def info(paths: list[str]) -> None:
    files = []
    for path, mime in zip(paths, mimes(paths)):
        kind = kind_of(path, mime)
        try:
            size = os.stat(path).st_size if kind != "folder" else None
        except OSError:
            files.append({"path": path, "kind": "missing", "size": None, "targets": [], "shrink": False, "needs": ""})
            continue
        files.append({"path": path, "kind": kind, "size": size, "targets": targets(path, kind, mime), "shrink": shrinkable(path, kind, mime), "needs": needs(kind)})
    emit(type="info", files=files, archives=list(ARCHIVES) if have("bsdtar") else [])


# --- Running things ---


def run(command: list[str], cwd: Path, on_line=None) -> None:
    """Runs one of the tools in the work folder, and raises with what it said if it fails."""
    global running
    with open(cwd / ".log", "w+", errors="replace") as log:
        running = subprocess.Popen(command, cwd=cwd, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE if on_line else log, stderr=log, text=True, errors="replace", env={**os.environ, "LC_ALL": "C.UTF-8"})
        if on_line:
            for line in running.stdout:
                on_line(line)
        code = running.wait()
        running = None
        if code != 0:
            log.seek(0)
            said = [line.strip() for line in log.read().splitlines() if line.strip()]
            text = "\n".join(said)
            raise Problem("no-space" if "No space left" in text else "failed", said[-1] if said else "")


def folder_for(path: str) -> Path:
    folder = Path(path).parent
    if os.access(folder, os.W_OK | os.X_OK):
        return folder
    said = ask(["xdg-user-dir", "DOWNLOAD"]).strip()
    folder = Path(said) if said else Path.home() / "Downloads"
    folder.mkdir(parents=True, exist_ok=True)
    return folder


def place(made: Path, folder: Path, stem: str, ending: str) -> Path:
    """Moves a finished result to the first free name. Taking the name first is what keeps two of
    these running at once, or anything else, from being written over."""
    ending = f".{ending}" if ending else ""
    # Room for the number, in the 255 bytes a name can have
    stem = stem.encode()[: 240 - len(ending)].decode(errors="ignore")
    for n in range(1, 10000):
        out = folder / f"{stem}{f' ({n})' if n > 1 else ''}{ending}"
        try:
            if made.is_dir():
                out.mkdir()
            else:
                out.touch(exist_ok=False)
        except FileExistsError:
            continue
        os.replace(made, out)
        return out
    raise Problem("failed", "no free name")


def work_folder(folder: Path) -> tempfile.TemporaryDirectory:
    return tempfile.TemporaryDirectory(prefix=".caelestia-", dir=folder, ignore_cleanup_errors=True)


def size_of(path: Path) -> int:
    if path.is_dir():
        return sum(f.stat().st_size for f in path.rglob("*") if f.is_file())
    return path.stat().st_size


# --- Archives ---


def archive(fmt: str, name: str, paths: list[str]) -> None:
    emit(type="start", index=0, path=paths[0])
    gone = next((p for p in paths if not os.path.exists(p)), None)
    if gone:
        raise Problem("missing", gone)
    if not have("bsdtar"):
        raise Problem("no-tool", "bsdtar")
    # Beside the first that is not itself inside another of them, or the archive would be packing itself
    folders = [Path(p).resolve() for p in paths if os.path.isdir(p)]
    folder = folder_for(next(p for p in paths if not any(Path(p).resolve().parent.is_relative_to(f) for f in folders)))
    with work_folder(folder) as tmp:
        work = Path(tmp)
        # A link to each file, so files of one name from two folders can sit side by side, and the
        # archive holds the names alone rather than where they came from
        inside = work / "in"
        inside.mkdir()
        names = []
        for path in paths:
            whole = Path(path)
            entry, n = whole.name, 1
            while entry in names:
                n += 1
                entry = f"{whole.stem} ({n}){whole.suffix}"
            names.append(entry)
            (inside / entry).symlink_to(whole.resolve())
        # -H follows the links named here, and leaves any inside a folder as they are. The names are
        # read from a list, which has no switches in it to mistake one for
        (work / "names").write_bytes(b"\0".join(os.fsencode(n) for n in names) + b"\0")
        run(["bsdtar", "-c", "-H", "-f", "../out", *ARCHIVES[fmt], "--null", "-T", "../names"], inside)
        before = sum(size_of(Path(p)) for p in paths)
        made = work / "out"
        after = made.stat().st_size
        stem = name.replace("/", "-").strip().strip(".") or "Archive"
        out = place(made, folder, stem, fmt)
    emit(type="done", index=0, path=paths[0], out=str(out), before=before, after=after)


# --- One file at a time ---


def probe(work: Path, source: str) -> dict:
    said = ask(["ffprobe", "-v", "error", "-show_entries", "format=duration:stream=codec_type,codec_name,height:stream_disposition=attached_pic", "-of", "json", str(work / source)])
    try:
        found = json.loads(said)
    except ValueError:
        found = {}
    streams = found.get("streams", [])

    def first(kind: str) -> dict:
        return next((s for s in streams if s.get("codec_type") == kind and not s.get("disposition", {}).get("attached_pic")), {})

    try:
        length = float(found.get("format", {}).get("duration", 0))
    except ValueError:
        length = 0.0
    return {"length": length, "video": first("video"), "audio": first("audio"), "subtitles": [s.get("codec_name") for s in streams if s.get("codec_type") == "subtitle"]}


def ffmpeg(work: Path, index: int, length: float, args: list[str]) -> None:
    def on_line(line: str) -> None:
        key, _, value = line.strip().partition("=")
        if key == "out_time_us" and value.isdigit() and length > 0:
            emit(type="progress", index=index, value=round(min(1.0, int(value) / 1e6 / length), 3))

    run(["ffmpeg", "-v", "error", "-nostdin", "-y", "-protocol_whitelist", "file,pipe", "-progress", "pipe:1", "-stats_period", "0.3", *args], work, on_line)


def video_codec(ending: str, crf: int) -> list[str]:
    if ending != "webm" and "libx264" in encoders():
        return ["-c:v", "libx264", "-crf", str(crf), "-preset", "medium", "-pix_fmt", "yuv420p"]
    # Also where FFmpeg comes without x264, as Fedora's own does. Its scale runs higher for the same look
    return ["-c:v", "libvpx-vp9", "-crf", str(crf + 8), "-b:v", "0", "-row-mt", "1", "-cpu-used", "4", "-pix_fmt", "yuv420p"]


def subtitles(ending: str, found: dict) -> list[str]:
    if not found["subtitles"]:
        return []
    if ending == "mkv":
        return ["-map", "0:s", "-c:s", "copy"] if "mov_text" not in found["subtitles"] else ["-map", "0:s", "-c:s", "srt"]
    # The rest hold only text, and a picture of it cannot be made into any
    if set(found["subtitles"]) <= TEXT_SUBTITLES:
        return ["-map", "0:s", "-c:s", "webvtt" if ending == "webm" else "mov_text"]
    return []


def shrink(path: str, kind: str, mime: str, level: str, work: Path, index: int) -> tuple[Path, str]:
    if not shrinkable(path, kind, mime):
        raise Problem("no-tool" if needs(kind) else "unsupported", needs(kind))

    if kind == "image":
        name, ending = image_type(path, mime)
        quality = str(IMAGE_QUALITY[level])
        command = ["magick", f"{name}:in", "-auto-orient"]
        if ending in ("jpg", "webp", "avif", "heic", "jxl"):
            # The colour profile stays, or the colours change with it
            command += ["+profile", "!icc,*", "-quality", quality]
        elif ending == "png":
            # Only strong and balanced give up colours, the way pngquant would
            command += {"light": [], "balanced": ["-colors", "256"], "strong": ["-colors", "96"]}[level]
            command += ["-strip", "-define", "png:compression-level=9"]
        elif ending == "gif":
            command += ["-coalesce", "-fuzz", {"light": "2%", "balanced": "4%", "strong": "8%"}[level]]
            if level == "strong":
                command += ["-resize", "70%"]
            command += ["-layers", "optimize"]
        else:
            command += ["-compress", "lzw" if ending == "tiff" else "rle"]
        if level == "strong" and ending != "gif":
            command += ["-resize", "2560x2560>"]
        run([*command, f"{name}:out"], work)
        return work / "out", ending

    if kind == "pdf":
        run(["gs", "-q", "-dSAFER", "-dBATCH", "-dNOPAUSE", "-sDEVICE=pdfwrite", "-dCompatibilityLevel=1.6", f"-dPDFSETTINGS={PDF_SETTINGS[level]}", "-sOutputFile=out.pdf", "in"], work)
        return work / "out.pdf", "pdf"

    found = probe(work, "in")
    if kind == "audio":
        # A lossless file has no smaller version of itself, so it turns into an mp3
        ending = suffix(path) if suffix(path) in ("mp3", "m4a", "opus", "ogg") else "mp3"
        ffmpeg(work, index, found["length"], ["-i", "in", "-map", "0:a:0", "-map_metadata", "0", *AUDIO_CODECS[ending], "-b:a", AUDIO_RATE[level], f"out.{ending}"])
        return work / f"out.{ending}", ending

    ending = suffix(path) if suffix(path) in ("mp4", "mkv", "mov") else "mp4"
    # Even sides, which the codec insists on, and no more than 720 lines at the strongest
    limit = "min(720,ih)" if level == "strong" else "ih"
    args = ["-i", "in", "-map", "0:V:0", "-map", "0:a?", "-vf", f"scale=-2:'trunc({limit}/2)*2'", *video_codec(ending, VIDEO_CRF[level]), "-c:a", "aac", "-b:a", AUDIO_RATE[level], *subtitles(ending, found)]
    if ending != "mkv":
        args += ["-movflags", "+faststart"]
    ffmpeg(work, index, found["length"], [*args, f"out.{ending}"])
    return work / f"out.{ending}", ending


def convert(path: str, kind: str, mime: str, to: str, work: Path, index: int) -> tuple[Path, str]:
    if to not in targets(path, kind, mime):
        raise Problem("no-tool" if needs(kind) else "unsupported", needs(kind))
    out = f"out.{to}"

    if kind == "image" and to != "mp4":
        name, ending = image_type(path, mime)
        source = f"{name}:in"
        if ending == "svg":
            if to == "pdf":
                run(["rsvg-convert", "-f", "pdf", "-o", out, "in"], work)
                return work / out, to
            # Drawn large: it has no size of its own worth keeping
            run(["rsvg-convert", "--keep-aspect-ratio", "-w", "2048", "-o", "drawn.png", "in"], work)
            source = "png:drawn.png"
        # Only some of these can hold more than the one picture
        if to not in ("gif", "webp", "pdf", "tiff"):
            source += "[0]"
        command = ["magick", source, "-auto-orient"]
        if ending == "gif" and to in ("webp", "pdf", "tiff"):
            command.append("-coalesce")
        if to in ("jpg", "pdf", "bmp"):
            command += ["-background", "white", "-alpha", "remove", "-alpha", "off"]
        if to == "ico":
            command += ["-resize", "256x256>", "-background", "none", "-gravity", "center", "-extent", "%[fx:max(w,h)]x%[fx:max(w,h)]"]
        if to == "pdf":
            command += ["-compress", "jpeg"]
        if to in ("jpg", "webp", "avif", "jxl", "pdf"):
            command += ["-quality", "90"]
        run([*command, f"{to}:{out}"], work)
        return work / out, to

    if kind == "pdf":
        if to == "txt":
            run(["pdftotext", "-layout", "in", out], work)
            # A scan is only pictures of its pages
            if not (work / out).read_bytes().strip():
                raise Problem("no-text")
            return work / out, to
        pages = work / "pages"
        pages.mkdir()
        run(["pdftoppm", "-r", "150", "-jpeg" if to == "jpg" else "-png", "in", "pages/page"], work)
        made = sorted(pages.iterdir())
        if not made:
            raise Problem("failed")
        # A page each, in a folder unless there is only the one
        return (made[0], to) if len(made) == 1 else (pages, "")

    if kind == "office":
        source = f"in.{suffix(path)}"
        os.rename(work / "in", work / source)
        target = {"txt": "txt:Text (encoded):UTF8"}.get(to, to)
        # A profile of its own, or it hands the work to a LibreOffice that is already open
        run([office() or "", f"-env:UserInstallation={(work / 'profile').as_uri()}", "--headless", "--norestore", "--convert-to", target, "--outdir", "made", source], work)
        made = work / "made" / f"in.{to}"
        # It says it went well either way
        if not made.exists():
            raise Problem("failed", "LibreOffice could not read it")
        if to == "txt":
            # It marks the text as UTF-8 at the front, which most things show as a stray character
            made.write_bytes(made.read_bytes().removeprefix(b"\xef\xbb\xbf"))
        return made, to

    found = probe(work, "in")
    length = found["length"]
    if to in AUDIO_CODECS:
        if not found["audio"]:
            raise Problem("no-sound")
        rate = [] if to in ("flac", "wav") else ["-b:a", "192k"]
        ffmpeg(work, index, length, ["-i", "in", "-map", "0:a:0", "-map_metadata", "0", *AUDIO_CODECS[to], *rate, out])
    elif to == "gif":
        ffmpeg(work, index, length, ["-i", "in", "-filter_complex", "[0:V:0]fps=12,scale='min(480,iw)':-2:flags=lanczos,split[a][b];[a]palettegen=stats_mode=diff[p];[b][p]paletteuse=dither=bayer:bayer_scale=4", out])
    else:
        holds = HOLDS.get(to)
        video, audio = found["video"].get("codec_name"), found["audio"].get("codec_name")
        # The same picture in another kind of file, where that can hold it, loses nothing and takes no time
        if kind == "video" and (not holds or video in holds[0]):
            args = ["-c:v", "copy", *(["-tag:v", "hvc1"] if video == "hevc" and to != "mkv" else [])]
        else:
            args = ["-vf", "scale='trunc(iw/2)*2':'trunc(ih/2)*2'", *video_codec(to, 20)]
        if not holds or audio in holds[1]:
            args += ["-c:a", "copy"]
        else:
            args += ["-c:a", "libopus" if to == "webm" else "aac", "-b:a", "192k"]
        if to in ("mp4", "mov"):
            args += ["-movflags", "+faststart"]
        ffmpeg(work, index, length, ["-i", "in", "-map", "0:V:0", "-map", "0:a?", *args, *subtitles(to, found), out])
    return work / out, to


def each(paths: list[str], tool: str, how: str) -> None:
    for index, (path, mime) in enumerate(zip(paths, mimes(paths))):
        emit(type="start", index=index, path=path)
        try:
            if not os.path.exists(path):
                raise Problem("missing")
            kind = kind_of(path, mime)
            folder = folder_for(path)
            with work_folder(folder) as tmp:
                work = Path(tmp)
                (work / "in").symlink_to(Path(path).resolve())
                made, ending = (shrink if tool == "shrink" else convert)(path, kind, mime, how, work, index)
                before, after = os.stat(path).st_size, size_of(made)
                if after == 0:
                    raise Problem("failed")
                if tool == "shrink" and after >= before * 0.98:
                    raise Problem("no-gain")
                out = place(made, folder, Path(path).stem + ("-small" if tool == "shrink" else "" if ending else "-pages"), ending)
            emit(type="done", index=index, path=path, out=str(out), before=before, after=after)
        except Problem as e:
            emit(type="error", index=index, path=path, reason=e.reason, message=e.message)
        except OSError as e:
            emit(type="error", index=index, path=path, reason="no-space" if e.errno == errno.ENOSPC else "failed", message=e.strerror or "")


def main() -> int:
    signal.signal(signal.SIGTERM, stop)
    signal.signal(signal.SIGINT, stop)
    args = sys.argv[1:]
    if "--" not in args:
        print(__doc__, file=sys.stderr)
        return 2
    split = args.index("--")
    (tool, *options), paths = args[:split] or [""], [os.path.abspath(p) for p in args[split + 1 :]]

    if tool == "info" and not options:
        info(paths)
    elif tool == "archive" and len(options) == 2 and options[0] in ARCHIVES and paths:
        try:
            archive(options[0], options[1], paths)
        except Problem as e:
            emit(type="error", index=0, path=paths[0], reason=e.reason, message=e.message)
        except OSError as e:
            emit(type="error", index=0, path=paths[0], reason="no-space" if e.errno == errno.ENOSPC else "failed", message=e.strerror or "")
    elif tool == "shrink" and len(options) == 1 and options[0] in LEVELS:
        each(paths, tool, options[0])
    elif tool == "convert" and len(options) == 1:
        each(paths, tool, options[0])
    else:
        print(__doc__, file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main())
