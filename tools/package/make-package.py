#!/usr/bin/env python3
"""make-package.py - collect the finished Plasma files into an installable package.

Reads a Craft build (default C:\\CraftRoot) and writes, without changing it:

    <out>\\PlasmaWin-<version>\\
        Install.cmd, install.ps1     per-user installer, no admin rights
        payload\\                     what ends up in C:\\PlasmaWin
    <out>\\PlasmaWin-<version>.zip    the same folder, for another PC

Usage (any Python 3.9+, no Craft shell needed):

    C:\\CraftRoot\\bin\\python.exe tools\\package\\make-package.py
        [--craft-root DIR] [--out DIR] [--languages hu,en] [--no-zip]
        [--dry-run]                  only report what would be packed

What goes in: the programs in EXES, all runtime plugins and QML modules, and
only the DLLs these import (worked out from the files themselves, so compilers,
Perl, Python and the like stay out). Debug symbols, import libraries,
documentation and unused languages are left out.

Relocation: a few KDE libraries, D-Bus service files and .desktop files contain
the build folder as an absolute path. If they kept it, the installed copy would
start programs from C:\\CraftRoot, or fail on a PC without it. The install folder
C:\\PlasmaWin was chosen to be exactly as long as C:\\CraftRoot, so the path can
be replaced inside binaries without moving anything. The install folder is
therefore fixed; it cannot be chosen at install time.
"""

import argparse
import ctypes
import datetime
import json
import os
import re
import shutil
import struct
import subprocess
import sys
import zipfile

INSTALL_ROOT = "C:/PlasmaWin"

# Programs Plasma runs, directly or on demand. Missing optional ones are only
# reported; REQUIRED ones stop the packaging.
REQUIRED = [
    "plasmashell.exe", "kded6.exe", "kactivitymanagerd.exe", "kglobalacceld.exe", "gdbus.exe",
    "plasma-start.exe",
    "krunner.exe", "kbuildsycoca6.exe", "dbus-daemon.exe", "kioworker.exe",
    "systemsettings.exe", "trayhost.exe", "kquitapp6.exe",
]
OPTIONAL = [
    "dbus-send.exe", "gspawn-win64-helper.exe",
    "gspawn-win64-helper-console.exe", "kcmshell6.exe", "kcolorschemeeditor.exe",
    "kconf_update.exe", "kde-geo-uri-handler.exe", "kiconfinder6.exe",
    "knewstuff-dialog6.exe", "knighttimed.exe", "kpackagetool6.exe",
    "kreadconfig6.exe", "kwriteconfig6.exe", "kscreen_backend_launcher.exe",
    "ksecretd.exe", "ksplashqml.exe", "ktelnetservice6.exe", "ktrash6.exe",
    "plasma-activities-cli6.exe", "plasma-apply-colorscheme.exe",
    "plasma-apply-desktoptheme.exe", "plasma-apply-lookandfeel.exe",
    "plasma-apply-wallpaperimage.exe", "plasma-changeicons.exe",
    "plasma_waitforname.exe", "snoretoast.exe", "update-mime-database.exe",
]
# Loaded by name at run time, so no import table mentions them, and the
# Visual C++ runtime, which a PC without Visual Studio may not have.
EXTRA_DLLS = [
    r"libssl-.*", r"libcrypto-.*", r"vcruntime140.*", r"msvcp140.*", r"concrt140",
]
PLUGIN_DIRS_OUT = {"designer", "help", "qmllint", "qmlls", "qmltooling"}
QML_DIRS_OUT = {"QmlTime", "QtTest"}
DATA_DIRS_OUT = {
    "aclocal", "bash-completion", "common-lisp", "doc", "gettext", "gettext-1.0",
    "gnupg", "icu", "info", "kdevappwizard", "libgpg-error", "locale", "man",
    "metainfo", "pkgconfig", "sddm", "wayland-sessions", "xml", "zsh",
}
FILES_OUT = re.compile(r"\.(pdb|lib|exp|a|prl|qmltypes|craft_autoremove)$", re.I)
# Scripts of this repository that the installed session uses.
TOOLS = [
    "plasma-common.cmd", "plasma-processes.ps1", "build-startmenu-desktops.ps1",
    "toast-mirror.ps1", "taskbar-hider.ps1",
]
# A file each patched component builds, to notice a patch that is not built in.
# Others are looked up as bin/KF6<component>.dll or bin/<component>.exe.
BUILT_FILE = {
    "kinfocenter": "plugins/plasma/kcms/kcm_about-distro.dll",
    "kio": "bin/KF6KIOCore.dll",
    "kwindowsystem": "plugins/kf6/org.kde.kwindowsystem.platforms/KF6WindowSystemWindowsPlugin.dll",
    "kconfig": "bin/KF6ConfigCore.dll",
    "kded": "bin/kded6.exe",
    "libkscreen": "bin/KF6Screen.dll",
    "libplasma": "bin/PlasmaQuick.dll",
    "plasma-desktop": "plugins/plasma/applets/org.kde.plasma.taskmanager.dll",
    "plasma-workspace": "bin/plasmashell.exe",
}
NO_PATHS_INSIDE = (".svg", ".svgz", ".png", ".jpg", ".jpeg", ".webp", ".mo", ".qm", ".ttf", ".ogg", ".oga")


def long_path(path):
    """Lets Windows open paths longer than 260 characters."""
    path = os.path.abspath(path)
    if os.name == "nt" and not path.startswith("\\\\"):
        return "\\\\?\\" + path
    return path


def imported_dlls(path):
    """Names of the DLLs a PE file imports, normally and delay-loaded."""
    names = set()
    with open(long_path(path), "rb") as f:
        head = f.read(4096)
        if head[:2] != b"MZ":
            return names
        pe = struct.unpack_from("<I", head, 0x3C)[0]
        if pe + 1024 > len(head):
            f.seek(0)
            head = f.read(pe + 8192)
        if head[pe:pe + 4] != b"PE\0\0":
            return names
        count, opt_size = struct.unpack_from("<H12xH", head, pe + 6)
        opt = pe + 24
        plus = struct.unpack_from("<H", head, opt)[0] == 0x20B
        dirs = opt + (112 if plus else 96)
        sections = []
        for i in range(count):
            vsize, va, rsize, raw = struct.unpack_from("<4I", head, opt + opt_size + 40 * i + 8)
            sections.append((va, max(vsize, rsize), raw))

        def read(rva, size):
            for va, length, raw in sections:
                if va <= rva < va + length:
                    f.seek(raw + rva - va)
                    return f.read(size)
            return b""

        for index, entry_size, name_at in ((1, 20, 12), (13, 32, 4)):
            rva, size = struct.unpack_from("<2I", head, dirs + 8 * index)
            while rva:
                entry = read(rva, entry_size)
                if len(entry) < entry_size:
                    break
                name_rva = struct.unpack_from("<I", entry, name_at)[0]
                if not name_rva:
                    break
                names.add(read(name_rva, 260).split(b"\0")[0].decode("latin-1").lower())
                rva += entry_size
    return names


def walk(top, _parents=()):
    """All files below top as paths relative to it; follows links, not loops."""
    real = os.path.realpath(top)
    if real in _parents:
        return
    with os.scandir(long_path(top)) as entries:
        for entry in sorted(entries, key=lambda e: e.name):
            if entry.is_dir():
                for rel in walk(os.path.join(top, entry.name), _parents + (real,)):
                    yield entry.name + "/" + rel
            elif entry.is_file():
                yield entry.name


def ui_languages():
    """The Windows display language, plus English."""
    langs = ["en"]
    try:
        buf = ctypes.create_unicode_buffer(85)
        lcid = ctypes.windll.kernel32.GetUserDefaultUILanguage()
        if ctypes.windll.kernel32.LCIDToLocaleName(lcid, buf, 85, 0):
            langs.insert(0, buf.value.split("-")[0])
    except AttributeError:  # not on Windows
        pass
    return langs


class Collector:
    def __init__(self, root):
        self.root = root
        self.files = {}  # relative destination -> absolute source
        self.problems = []

    def add(self, rel, src=None):
        self.files[rel] = src or os.path.join(self.root, *rel.split("/"))

    def add_tree(self, rel_dir, skip_dirs=(), keep=lambda rel: True):
        top = os.path.join(self.root, *rel_dir.split("/"))
        if not os.path.isdir(top):
            self.problems.append("folder not found: " + rel_dir)
            return
        for rel in walk(top):
            if "/" in rel and rel.split("/")[0] in skip_dirs:
                continue
            if FILES_OUT.search(rel) or not keep(rel):
                continue
            self.add(rel_dir + "/" + rel)


def collect(root, languages):
    c = Collector(root)
    bin_dir = os.path.join(root, "bin")
    in_bin = {name.lower(): name for name in os.listdir(bin_dir)}

    for exe in REQUIRED + OPTIONAL:
        if exe.lower() in in_bin:
            c.add("bin/" + in_bin[exe.lower()])
        elif exe in REQUIRED:
            sys.exit("ERROR: %s is not in %s. Finish the build first%s." % (
                exe, bin_dir, " (tools\\build-windows-applets.ps1)" if exe in ("trayhost.exe", "plasma-start.exe") else ""))
        else:
            c.problems.append("optional program not built: " + exe)

    c.add_tree("bin/kpackagehandlers")
    c.add_tree("plugins", PLUGIN_DIRS_OUT)
    c.add_tree("qml", QML_DIRS_OUT)
    c.add_tree("bin/data", DATA_DIRS_OUT)
    c.add_tree("etc/xdg")
    c.add_tree("licenses")

    # en_GB for "en", pt_BR for "pt" and so on.
    def wanted(name):
        return any(name == lang or name.startswith((lang + "_", lang + "@")) for lang in languages)

    c.add_tree("bin/data/locale", keep=lambda rel: wanted(rel.split("/")[0]))
    c.add_tree("translations", keep=lambda rel: rel.endswith(".qm")
               and any(re.search(r"_%s(_\w+)?\.qm$" % re.escape(lang), rel) for lang in languages))

    # DLLs: everything imported by what is in already, and what that imports.
    for name in in_bin.values():
        if any(re.fullmatch(pat + r"\.dll", name, re.I) for pat in EXTRA_DLLS):
            c.add("bin/" + name)
    packed = {rel.rsplit("/", 1)[-1].lower() for rel in c.files}
    queue = [src for rel, src in c.files.items() if rel.lower().endswith((".dll", ".exe"))]
    outside = {}
    while queue:
        src = queue.pop()
        for dll in imported_dlls(src):
            if dll in in_bin:
                rel = "bin/" + in_bin[dll]
                if rel not in c.files:
                    c.add(rel)
                    queue.append(c.files[rel])
            elif dll not in packed:
                outside.setdefault(dll, os.path.basename(src))
    c.outside = outside
    c.dlls_left_out = sorted(n for low, n in in_bin.items()
                             if low.endswith(".dll") and "bin/" + n not in c.files)
    return c


def relocator(craft_root):
    """Returns a function that swaps the build folder for the install folder."""
    old_name = craft_root.replace("\\", "/").rstrip("/")
    if len(old_name) != len(INSTALL_ROOT) or old_name[1:3] != ":/" or "/" in old_name[3:]:
        sys.exit("ERROR: the build folder must be as long as %s (like C:\\CraftRoot), "
                 "because its name is replaced inside programs. It is %s." % (INSTALL_ROOT, craft_root))
    old, new = old_name[3:].encode("ascii"), INSTALL_ROOT[3:].encode("ascii")
    drive = old_name[:1].encode("ascii")
    narrow = re.compile(rb"(?i)(" + drive + rb":[/\\]{1,2})" + re.escape(old) + rb"(?![A-Za-z0-9_-])")

    def wide(text):
        return b"".join(bytes((ch, 0)) for ch in text)

    wide_re = re.compile(rb"(?i)(" + wide(drive + b":") + rb"(?:[/\\]\0){1,2})"
                         + re.escape(wide(old)) + rb"(?![A-Za-z0-9_-]\0)")
    left = re.compile(b"(?i)" + re.escape(old) + b"|" + re.escape(wide(old)))

    def relocate(data):
        data, n = narrow.subn(lambda m: m.group(1) + new, data)
        data, w = wide_re.subn(lambda m: m.group(1) + wide(new), data)
        return data, n + w, len(left.findall(data))

    return relocate


def unbuilt_patches(root, patches):
    """Patches that are newer than what was built from their component."""
    found = []
    for component in sorted(os.listdir(patches)):
        folder = os.path.join(patches, component)
        if not os.path.isdir(folder):
            continue
        candidates = [BUILT_FILE.get(component, ""), "bin/KF6%s.dll" % component[1:], "bin/%s.exe" % component]
        built = [p for p in (os.path.join(root, *c.split("/")) for c in candidates if c) if os.path.isfile(p)]
        if not built:
            continue
        when = os.path.getmtime(built[0])
        found += ["%s/%s" % (component, name) for name in sorted(os.listdir(folder))
                  if name.endswith(".patch") and os.path.getmtime(os.path.join(folder, name)) > when]
    return found


def git_revision(repo):
    try:
        run = lambda *a: subprocess.run(["git", "-C", repo, *a], capture_output=True, text=True, check=True).stdout.strip()
        return run("rev-parse", "--short", "HEAD") + ("-modified" if run("status", "--porcelain") else "")
    except (OSError, subprocess.CalledProcessError):
        return "unknown"


def main():
    here = os.path.dirname(os.path.abspath(__file__))
    tools = os.path.dirname(here)
    repo = os.path.dirname(tools)
    ap = argparse.ArgumentParser(description="Collect Plasma into an installable package.")
    ap.add_argument("--craft-root", default="C:\\CraftRoot")
    ap.add_argument("--out", default="C:\\CraftRoot\\package")
    ap.add_argument("--languages", help="comma separated; default: Windows display language and English")
    ap.add_argument("--no-zip", action="store_true")
    ap.add_argument("--dry-run", action="store_true")
    args = ap.parse_args()

    languages = args.languages.split(",") if args.languages else ui_languages()
    root = os.path.abspath(args.craft_root)
    print("Collecting files from %s (languages: %s)..." % (root, ", ".join(languages)), flush=True)
    c = collect(root, languages)
    total = sum(os.path.getsize(long_path(src)) for src in c.files.values())
    print("%d files, %.0f MB" % (len(c.files), total / 1e6))
    for problem in c.problems:
        print("note: " + problem)
    unbuilt = unbuilt_patches(root, os.path.join(repo, "patches"))
    if unbuilt:
        print("WARNING: these patches are newer than the build, so they are probably not in it:")
        for patch in unbuilt:
            print("  " + patch)
        print("Rebuild with: craft --ignoreInstalled " + " ".join(sorted({p.split("/")[0] for p in unbuilt})))

    if args.dry_run:
        areas = {}
        for rel, src in c.files.items():
            area = "/".join(rel.split("/")[:3 if rel.startswith("bin/data") else 1])
            areas[area] = areas.get(area, 0) + os.path.getsize(long_path(src))
        for area, size in sorted(areas.items(), key=lambda kv: -kv[1])[:20]:
            print("%8.1f MB  %s" % (size / 1e6, area))
        print("DLLs left out: " + " ".join(c.dlls_left_out))
        print("Expected from Windows: " + " ".join(sorted(c.outside)))
        print("Longest path: %d" % max(len(rel) for rel in c.files))
        return

    now = datetime.datetime.now()
    with open(os.path.join(repo, "upstream-versions.json"), encoding="utf-8") as f:
        plasma = json.dumps(json.load(f))
    match = re.search(r"plasma-workspace-(\d+\.\d+\.\d+)", plasma)
    version = "%s.%s" % (match.group(1) if match else "6.7.4", now.strftime("%Y%m%d%H%M"))
    name = "PlasmaWin-" + version
    out = os.path.join(os.path.abspath(args.out), name)
    payload = os.path.join(out, "payload")
    if os.path.exists(out):
        sys.exit("ERROR: %s exists already." % out)

    relocate = relocator(root)
    changed, leftovers, made = 0, [], set()

    def put(rel, data=None, src=None):
        dest = long_path(os.path.join(payload, *rel.split("/")))
        folder = os.path.dirname(dest)
        if folder not in made:
            os.makedirs(folder, exist_ok=True)
            made.add(folder)
        if data is None:
            shutil.copyfile(src, dest)
        else:
            with open(dest, "wb") as f:
                f.write(data)

    print("Writing %s ..." % out, flush=True)
    for i, (rel, src) in enumerate(sorted(c.files.items())):
        if i and i % 5000 == 0:
            print("  %d of %d" % (i, len(c.files)), flush=True)
        src = long_path(src)
        if rel.lower().endswith(NO_PATHS_INSIDE):
            put(rel, src=src)
            continue
        with open(src, "rb") as f:
            data = f.read()
        data, hits, left = relocate(data)
        changed += bool(hits)
        if left:
            leftovers.append(rel)
        put(rel, data)

    for tool in TOOLS:
        put("tools/" + tool, src=os.path.join(tools, tool))
    for script in ("plasma-session.ps1", "autostart.ps1", "uninstall.ps1", "check-install.ps1", "session-plasma.conf"):
        put("tools/" + script, src=os.path.join(here, script))
    put("LICENSE.txt", src=os.path.join(repo, "LICENSE"))
    revision = git_revision(repo)
    put("SOURCE.txt", ("KDE Plasma for Windows, unofficial build %s\n"
                       "Source and patches: https://github.com/MKKrisz/plasma-windows (revision %s)\n"
                       "Component licenses: licenses\\\n" % (version, revision)).encode())
    sizes = [os.path.getsize(os.path.join(d, f)) for d, _, fs in os.walk(long_path(payload)) for f in fs]
    put("package.json", json.dumps({"version": version, "revision": revision, "built": now.isoformat(timespec="seconds"),
                                    "files": len(sizes), "bytes": sum(sizes)}, indent=1).encode())

    for script in ("Install.cmd", "install.ps1"):
        shutil.copyfile(os.path.join(here, script), os.path.join(out, script))

    print("Replaced the build folder's path in %d files." % changed)
    if leftovers:
        print("note: the name %s is still in these files (in a form that is not a full path):" % os.path.basename(root))
        for rel in leftovers[:30]:
            print("  " + rel)
    if not args.no_zip:
        print("Packing %s.zip (takes a few minutes)..." % name, flush=True)
        with zipfile.ZipFile(out + ".zip.part", "w", zipfile.ZIP_DEFLATED, compresslevel=5) as z:
            base = long_path(out)
            for folder, _, names in os.walk(base):
                for n in names:
                    full = os.path.join(folder, n)
                    z.write(full, name + "/" + os.path.relpath(full, base).replace("\\", "/"))
        os.replace(out + ".zip.part", out + ".zip")
        print("Zip: %.0f MB" % (os.path.getsize(out + ".zip") / 1e6))
    print("\nDone. To install or update on this PC, run:\n  %s" % os.path.join(out, "Install.cmd"))


if __name__ == "__main__":
    main()
