#!/usr/bin/env python3
"""craft-overlay.py - apply the plasma-windows changes to a Craft blueprint checkout.

The original port made these changes by hand inside the maintainer's
CraftRoot, so a fresh Craft install could not reproduce the build. This
script makes them repeatable:

  1. pins KDE Frameworks (6.28.0) and Plasma (6.7.4) to the versions the
     patches were written for; everything else (Qt, libraries, tools)
     comes from current Craft and its prebuilt package cache,
  2. copies patches/<component>/*.patch into each recipe and adds a
     patchToApply entry for the pinned version,
  3. lifts the Linux-only platform restriction on the recipes the port
     needs (kded, kauth, krunner, libplasma, ...),
  4. drops dependencies on recipes that cannot build on Windows (kwin, ...),
  5. adds the recipes Craft does not ship (plasma-desktop, plasma5support,
     kactivitymanagerd, libkscreen, knighttime, kglobalacceld, milou),
  6. adds dependencies the upstream recipes leave out (plasma-workspace),
  7. installs stub CMake configs + D-Bus XML for KWin and kscreenlocker
     (stubs/dbus-interfaces) into CraftRoot, since neither builds on Windows.

It is idempotent: running it twice leaves the same result. Every edited
recipe line carries the marker "# plasma-windows".

Usage (from a Craft shell, or any Python 3):
  python tools/craft-overlay.py --blueprints C:/CraftRoot/etc/blueprints/locations/craft-blueprints-kde
"""

import argparse
import json
import re
import shutil
import sys
from pathlib import Path

MARK = "# plasma-windows"
PLASMA_VERSION = "6.7.4"
FRAMEWORKS_VERSION = "6.28.0"

# component name in patches/ -> recipe directory in craft-blueprints-kde
RECIPES = {
    "karchive": "kde/frameworks/tier1/karchive",
    "kconfig": "kde/frameworks/tier1/kconfig",
    "kcoreaddons": "kde/frameworks/tier1/kcoreaddons",
    "kwindowsystem": "kde/frameworks/tier1/kwindowsystem",
    "kauth": "kde/frameworks/tier2/kauth",
    "kpackage": "kde/frameworks/tier2/kpackage",
    "kded": "kde/frameworks/tier3/kded",
    "kiconthemes": "kde/frameworks/tier3/kiconthemes",
    "kio": "kde/frameworks/tier3/kio",
    "krunner": "kde/frameworks/tier3/krunner",
    "ksvg": "kde/frameworks/tier3/ksvg",
    "libplasma": "kde/plasma/libplasma",
    "plasma-activities-stats": "kde/plasma/plasma-activities-stats",
    "plasma-workspace": "kde/plasma/plasma-workspace",
    "plasma-desktop": "kde/plasma/plasma-desktop",
    "plasma5support": "kde/plasma/plasma5support",
    "kactivitymanagerd": "kde/plasma/kactivitymanagerd",
    "libkscreen": "kde/plasma/libkscreen",
    "kglobalacceld": "kde/plasma/kglobalacceld",
    "systemsettings": "kde/plasma/systemsettings",
    "kinfocenter": "kde/plasma/kinfocenter",
}

# Not handled here: qtbase's only patch is a fallback for the Windows 10
# SDK 19041, which the Windows 11 SDK makes unnecessary.
SKIPPED = {"qtbase"}

# Recipes restricted to Linux/Unix upstream that the port builds on Windows.
UNLOCK = [
    "kde/frameworks/tier2/kauth",
    "kde/frameworks/tier3/kded",
    "kde/frameworks/tier3/krunner",
    "kde/frameworks/tier3/kglobalaccel",
    "kde/plasma/libplasma",
    "kde/plasma/plasma-activities-stats",
]

# Dependencies the upstream recipes do not list but CMake requires.
EXTRA_DEPS = {
    "kde/plasma/plasma-workspace": [
        "libs/qt6/qtlocation",
        "libs/qt6/qtpositioning",
        "libs/qt6/qtshadertools",
        "libs/qt/qtsvg",
        "libs/qt/qtdeclarative",
        "libs/dbus",
        "qt-libs/qcoro",
        "kde/frameworks/tier1/kholidays",
        "kde/frameworks/tier1/kirigami",
        "kde/frameworks/tier2/kcolorscheme",
        "kde/frameworks/tier2/kstatusnotifieritem",
        "kde/frameworks/tier3/kded",
        "kde/frameworks/tier3/kparts",
        "kde/frameworks/tier3/ksvg",
        "kde/frameworks/tier3/ktexteditor",
        "kde/plasma/libkscreen",
        "kde/plasma/knighttime",
        # Global shortcuts daemon (Windows backend in patches/kglobalacceld).
        "kde/plasma/kglobalacceld",
        # KRunner's window imports org.kde.milou; without it the window is blank.
        "kde/plasma/milou",
        # QML-only at build time, but Kickoff and the notifications applet
        # fail to load without them.
        "kde/unreleased/kirigami-addons",
        "kde/frameworks/tier1/kquickcharts",
        # KDE look for config dialogs and widgets: the org.kde.desktop
        # Qt Quick Controls style, and the Breeze widget style/colors
        # (Breeze also ships the default "Next" wallpaper).
        "kde/frameworks/tier3/qqc2-desktop-style",
        "kde/plasma/breeze",
    ],
}

# System Settings with the Windows-relevant pages only (patches/systemsettings;
# the KCMs come from plasma-workspace 0019 and plasma-desktop 0005).
EXTRA_DEPS["kde/plasma/systemsettings"] = [
    "kde/frameworks/tier2/kauth",
    "kde/frameworks/tier3/krunner",
    "kde/frameworks/tier3/kxmlgui",
    "kde/frameworks/tier3/kio",
    "kde/frameworks/tier3/qqc2-desktop-style",
    "kde/unreleased/kirigami-addons",
    "kde/plasma/plasma-workspace",
    "kde/plasma/plasma-desktop",
]

# Recipes whose dependency lists are pruned of Windows-incapable packages.
PRUNE = ["kde/plasma/plasma-workspace", "kde/plasma/plasma-desktop", "kde/plasma/systemsettings"]

PLATFORM_RE = re.compile(r"^(\s*)self\.parent\.package\.categoryInfo\.platforms\s*=.*$", re.M)

NEW_RECIPES = {
    "kde/plasma/plasma5support": """\
import info
from Blueprints.CraftPackageObject import CraftPackageObject


class subinfo(info.infoclass):  {mark}: recipe not shipped by Craft
    def setTargets(self):
        self.versionInfo.setDefaultValues()

    def setDependencies(self):
        self.buildDependencies["kde/frameworks/extra-cmake-modules"] = None
        self.runtimeDependencies["libs/qt/qtbase"] = None
        self.runtimeDependencies["libs/qt/qtdeclarative"] = None
        self.runtimeDependencies["kde/frameworks/tier1/kconfig"] = None
        self.runtimeDependencies["kde/frameworks/tier1/kcoreaddons"] = None
        self.runtimeDependencies["kde/frameworks/tier1/kguiaddons"] = None
        self.runtimeDependencies["kde/frameworks/tier1/ki18n"] = None
        self.runtimeDependencies["kde/frameworks/tier1/kidletime"] = None
        self.runtimeDependencies["kde/frameworks/tier1/solid"] = None
        self.runtimeDependencies["kde/frameworks/tier2/kunitconversion"] = None
        self.runtimeDependencies["kde/frameworks/tier3/knotifications"] = None
        self.runtimeDependencies["kde/frameworks/tier3/kservice"] = None
        self.runtimeDependencies["kde/frameworks/tier3/kio"] = None
        self.runtimeDependencies["kde/frameworks/tier1/kholidays"] = None
        self.runtimeDependencies["kde/plasma/plasma-activities"] = None


class Package(CraftPackageObject.get("kde/plasma").pattern):
    def __init__(self, **kwargs):
        super().__init__(**kwargs)
""",
    "kde/plasma/kactivitymanagerd": """\
import info
from Blueprints.CraftPackageObject import CraftPackageObject


class subinfo(info.infoclass):  {mark}: recipe not shipped by Craft
    def setTargets(self):
        self.versionInfo.setDefaultValues()

    def setDependencies(self):
        self.buildDependencies["kde/frameworks/extra-cmake-modules"] = None
        self.runtimeDependencies["libs/qt/qtbase"] = None
        self.runtimeDependencies["kde/frameworks/tier1/kdbusaddons"] = None
        self.runtimeDependencies["kde/frameworks/tier1/ki18n"] = None
        self.runtimeDependencies["kde/frameworks/tier2/kcrash"] = None
        self.runtimeDependencies["kde/frameworks/tier3/kio"] = None
        self.runtimeDependencies["kde/frameworks/tier3/kglobalaccel"] = None
        self.buildDependencies["libs/boost"] = None
        self.runtimeDependencies["kde/plasma/plasma-activities"] = None


class Package(CraftPackageObject.get("kde/plasma").pattern):
    def __init__(self, **kwargs):
        super().__init__(**kwargs)
""",
    "kde/plasma/plasma-desktop": """\
import info
from Blueprints.CraftPackageObject import CraftPackageObject


class subinfo(info.infoclass):  {mark}: recipe not shipped by Craft
    def setTargets(self):
        self.versionInfo.setDefaultValues()

    def setDependencies(self):
        self.buildDependencies["kde/frameworks/extra-cmake-modules"] = None
        self.runtimeDependencies["libs/qt/qtbase"] = None
        self.runtimeDependencies["libs/qt/qtdeclarative"] = None
        self.runtimeDependencies["libs/qt/qtsvg"] = None
        self.runtimeDependencies["libs/qt6/qt5compat"] = None
        self.runtimeDependencies["libs/qt6/qtshadertools"] = None
        self.runtimeDependencies["kde/frameworks/tier1/attica"] = None
        self.runtimeDependencies["kde/frameworks/tier1/kcodecs"] = None
        self.runtimeDependencies["kde/frameworks/tier1/kconfig"] = None
        self.runtimeDependencies["kde/frameworks/tier1/kcoreaddons"] = None
        self.runtimeDependencies["kde/frameworks/tier1/kdbusaddons"] = None
        self.runtimeDependencies["kde/frameworks/tier1/kguiaddons"] = None
        self.runtimeDependencies["kde/frameworks/tier1/ki18n"] = None
        self.runtimeDependencies["kde/frameworks/tier1/kwidgetsaddons"] = None
        self.runtimeDependencies["kde/frameworks/tier1/sonnet"] = None
        self.runtimeDependencies["kde/frameworks/tier3/ksvg"] = None
        self.runtimeDependencies["kde/frameworks/tier2/kauth"] = None
        self.runtimeDependencies["kde/frameworks/tier2/kcrash"] = None
        self.runtimeDependencies["kde/frameworks/tier2/kpackage"] = None
        self.runtimeDependencies["kde/frameworks/tier3/kcmutils"] = None
        self.runtimeDependencies["kde/frameworks/tier3/kglobalaccel"] = None
        self.runtimeDependencies["kde/frameworks/tier3/kiconthemes"] = None
        self.runtimeDependencies["kde/frameworks/tier3/kio"] = None
        self.runtimeDependencies["kde/frameworks/tier3/knewstuff"] = None
        self.runtimeDependencies["kde/frameworks/tier3/knotifications"] = None
        self.runtimeDependencies["kde/frameworks/tier3/knotifyconfig"] = None
        self.runtimeDependencies["kde/frameworks/tier3/krunner"] = None
        self.runtimeDependencies["kde/frameworks/tier3/kxmlgui"] = None
        self.runtimeDependencies["kde/plasma/libplasma"] = None
        self.runtimeDependencies["kde/plasma/plasma-activities"] = None
        self.runtimeDependencies["kde/plasma/plasma-activities-stats"] = None
        self.runtimeDependencies["kde/plasma/plasma-workspace"] = None
        self.runtimeDependencies["kde/plasma/plasma5support"] = None


class Package(CraftPackageObject.get("kde/plasma").pattern):
    def __init__(self, **kwargs):
        super().__init__(**kwargs)
""",
    "kde/plasma/libkscreen": """\
import info
from Blueprints.CraftPackageObject import CraftPackageObject


class subinfo(info.infoclass):  {mark}: recipe not shipped by Craft
    def setTargets(self):
        self.versionInfo.setDefaultValues()

    def setDependencies(self):
        self.buildDependencies["kde/frameworks/extra-cmake-modules"] = None
        self.runtimeDependencies["libs/qt/qtbase"] = None


class Package(CraftPackageObject.get("kde/plasma").pattern):
    def __init__(self, **kwargs):
        super().__init__(**kwargs)
""",
    "kde/plasma/kglobalacceld": """\
import info
from Blueprints.CraftPackageObject import CraftPackageObject


class subinfo(info.infoclass):  {mark}: recipe not shipped by Craft
    def setTargets(self):
        self.versionInfo.setDefaultValues()

    def setDependencies(self):
        self.buildDependencies["kde/frameworks/extra-cmake-modules"] = None
        self.runtimeDependencies["libs/qt/qtbase"] = None
        self.runtimeDependencies["kde/frameworks/tier1/kconfig"] = None
        self.runtimeDependencies["kde/frameworks/tier1/kcoreaddons"] = None
        self.runtimeDependencies["kde/frameworks/tier1/kdbusaddons"] = None
        self.runtimeDependencies["kde/frameworks/tier1/kwindowsystem"] = None
        self.runtimeDependencies["kde/frameworks/tier2/kcrash"] = None
        self.runtimeDependencies["kde/frameworks/tier3/kglobalaccel"] = None
        self.runtimeDependencies["kde/frameworks/tier3/kservice"] = None
        self.runtimeDependencies["kde/frameworks/tier3/kio"] = None
        self.runtimeDependencies["kde/frameworks/tier2/kjobwidgets"] = None


class Package(CraftPackageObject.get("kde/plasma").pattern):
    def __init__(self, **kwargs):
        super().__init__(**kwargs)
""",
    "kde/plasma/milou": """\
import info
from Blueprints.CraftPackageObject import CraftPackageObject


class subinfo(info.infoclass):  {mark}: recipe not shipped by Craft
    def setTargets(self):
        self.versionInfo.setDefaultValues()

    def setDependencies(self):
        self.buildDependencies["kde/frameworks/extra-cmake-modules"] = None
        self.runtimeDependencies["libs/qt/qtbase"] = None
        self.runtimeDependencies["libs/qt/qtdeclarative"] = None
        self.runtimeDependencies["kde/frameworks/tier1/kconfig"] = None
        self.runtimeDependencies["kde/frameworks/tier1/ki18n"] = None
        self.runtimeDependencies["kde/frameworks/tier3/krunner"] = None
        self.runtimeDependencies["kde/frameworks/tier3/ksvg"] = None
        self.runtimeDependencies["kde/plasma/libplasma"] = None


class Package(CraftPackageObject.get("kde/plasma").pattern):
    def __init__(self, **kwargs):
        super().__init__(**kwargs)
""",
    "kde/plasma/knighttime": """\
import info
from Blueprints.CraftPackageObject import CraftPackageObject


class subinfo(info.infoclass):  {mark}: recipe not shipped by Craft
    def setTargets(self):
        self.versionInfo.setDefaultValues()

    def setDependencies(self):
        self.buildDependencies["kde/frameworks/extra-cmake-modules"] = None
        self.runtimeDependencies["libs/qt/qtbase"] = None
        self.runtimeDependencies["libs/qt6/qtpositioning"] = None
        self.runtimeDependencies["kde/frameworks/tier1/kconfig"] = None
        self.runtimeDependencies["kde/frameworks/tier1/kcoreaddons"] = None
        self.runtimeDependencies["kde/frameworks/tier1/kdbusaddons"] = None
        self.runtimeDependencies["kde/frameworks/tier1/kholidays"] = None
        self.runtimeDependencies["kde/frameworks/tier1/ki18n"] = None


class Package(CraftPackageObject.get("kde/plasma").pattern):
    def __init__(self, **kwargs):
        super().__init__(**kwargs)
""",
}


# Per-package Craft options (etc/BlueprintSettings.ini). Merged into any
# section the file already has, so no section is ever duplicated.
BLUEPRINT_SETTINGS = {
    # Off by default outside Linux/BSD. Without it KConfigWatcher never fires,
    # so running programs miss settings changed elsewhere (a new Plasma style
    # only showed after restarting plasmashell).
    "kde/frameworks/tier1/kconfig": {"args": "-DUSE_DBUS=ON"},
    "kde/frameworks/tier2/kauth": {"args": "-DKF_IGNORE_PLATFORM_CHECK=ON", "buildTests": "False"},
    "kde/frameworks/tier3/kded": {"args": "-DKF_IGNORE_PLATFORM_CHECK=ON", "buildTests": "False"},
    "kde/frameworks/tier3/krunner": {"args": "-DKF_IGNORE_PLATFORM_CHECK=ON", "buildTests": "False"},
    "kde/frameworks/tier3/kglobalaccel": {"args": "-DKF_IGNORE_PLATFORM_CHECK=ON -DWITH_X11=OFF", "buildTests": "False"},
    "kde/plasma/libplasma": {"buildTests": "False"},
    "kde/plasma/plasma-activities-stats": {"buildTests": "False"},
    "kde/plasma/plasma-workspace": {"args": "-DWITH_X11=OFF -DWITH_X11_SESSION=OFF -DWITH_WAYLAND=OFF", "buildTests": "False"},
    "kde/plasma/plasma-desktop": {"args": "-DBUILD_KCM_MOUSE_X11=OFF -DBUILD_KCM_MOUSE_KWIN_WAYLAND=OFF -DBUILD_KCM_TOUCHPAD_KWIN_WAYLAND=OFF", "buildTests": "False"},
    "kde/plasma/plasma5support": {"buildTests": "False"},
    "kde/plasma/libkscreen": {"buildTests": "False"},
    "kde/plasma/knighttime": {"buildTests": "False"},
    "kde/plasma/kglobalacceld": {"args": "-DWITH_X11=OFF", "buildTests": "False"},
    "kde/plasma/milou": {"buildTests": "False"},
    "kde/plasma/systemsettings": {"buildTests": "False"},
    # Only "About this System" (kcm_about-distro), see patches/kinfocenter
    "kde/plasma/kinfocenter": {"args": "-DBUILD_DOC=OFF", "buildTests": "False"},
    # The sqlite plugin owns the resources database that Kickoff's recent /
    # frequent lists read (plasma-activities-stats). Without it plasmashell
    # logs "There is no database" thousands of times. Patch 0005 drops its
    # only KIO D-Bus dependency (KDirNotify).
    "kde/plasma/kactivitymanagerd": {"args": "-DBUILD_KAMD_SQLITE_PLUGIN=ON", "buildTests": "False"},
    # The icons library build step (generate-symbolic-dark/qrcAlias/rcc)
    # crashes with 0xC0000409 on Windows 11. The port loads icons from
    # installed files (bin/data/icons, see the kiconthemes patch), so skip
    # the library and install the plain files instead.
    "kde/frameworks/tier1/breeze-icons": {"args": "-DWITH_ICONS_LIBRARY=OFF -DSKIP_INSTALL_ICONS=OFF -DWITH_ICON_GENERATION=OFF", "buildTests": "False"},
    "kde/frameworks/tier3/kiconthemes": {"args": "-DUSE_BreezeIcons=OFF"},
    # Thumbnails (kio_thumbnail + thumbcreators) for wallpaper previews.
    # The activities:/ and recentlyused:/ workers don't configure against
    # our plasma-activities build (Qt::Sql / Plasma::Activities targets
    # missing) and aren't needed beside Explorer.
    # (BUILD_ACTIVITIES itself is forced off in the recipe, see
    # kio_extras_without_activities: the recipe's own args come after these.)
    "kde/kdenetwork/kio-extras": {"buildTests": "False"},
}
BLOCK_BEGIN = "; >>> plasma-windows"
BLOCK_END = "; <<< plasma-windows"


def write_blueprint_settings(path: Path):
    """Set our keys in etc/BlueprintSettings.ini without duplicating sections.

    Every line this writes follows a "; plasma-windows" marker line, so a
    re-run removes exactly those lines first. Values carry no inline
    comments: Craft passes them on verbatim (args end up on the cmake
    command line).
    """
    marker = f"; {MARK.lstrip('# ')}"
    lines = path.read_text(encoding="utf-8-sig").splitlines() if path.exists() else []
    # 1. drop what earlier runs wrote: the old managed block and marked lines
    out, skipping, drop_next = [], False, False
    for line in lines:
        if line.startswith(BLOCK_BEGIN):
            skipping = True
            continue
        if skipping:
            if line.startswith(BLOCK_END):
                skipping = False
            continue
        if drop_next:
            drop_next = False
            continue
        if line.strip() == marker:
            drop_next = True
            continue
        out.append(line)
    # 2. merge into existing sections; fold duplicate sections into comments
    header_re = re.compile(r"^\s*\[([^\]]+)\]\s*$")
    merged, seen, current, dup = [], set(), None, False
    for line in out:
        m = header_re.match(line)
        if m:
            current = m.group(1).strip()
            dup = current in seen
            seen.add(current)
            if dup:
                merged.append(f"; (plasma-windows: duplicate section) {line.strip()}")
                continue
            merged.append(line)
            for k, v in BLUEPRINT_SETTINGS.get(current, {}).items():
                merged += [marker, f"{k} = {v}"]
            continue
        stripped = line.strip()
        is_key = "=" in stripped and not stripped.startswith((";", "#"))
        key = stripped.split("=", 1)[0].strip() if is_key else None
        if dup and stripped and not stripped.startswith((";", "#")):
            merged.append(f"; (plasma-windows: duplicate section) {stripped}")
            continue
        if key and key in BLUEPRINT_SETTINGS.get(current, {}):
            merged.append(f"; (plasma-windows: replaced) {stripped}")
            continue
        merged.append(line)
    # 3. new sections for the rest
    missing = [sec for sec in BLUEPRINT_SETTINGS if sec not in seen]
    for sec in missing:
        merged += ["", marker, f"[{sec}]"]
        for k, v in BLUEPRINT_SETTINGS[sec].items():
            merged += [marker, f"{k} = {v}"]
    # collapse runs of blank lines
    final = []
    for line in merged:
        if line.strip() or (final and final[-1].strip()):
            final.append(line)
    path.write_text("\r\n".join(final).rstrip() + "\r\n", encoding="utf-8")
    log(f"BlueprintSettings.ini: {len(BLUEPRINT_SETTINGS)} sections set ({len(missing)} new)")


def log(msg):
    print(msg)


def pin_plasma(bp: Path):
    ini = bp / "kde/plasma/version.ini"
    text = ini.read_text(encoding="utf-8")
    text = re.sub(r"^tarballs\s*=.*$", f"tarballs = {PLASMA_VERSION}", text, flags=re.M)
    text = re.sub(r"^defaulttarget\s*=.*$", f"defaulttarget = {PLASMA_VERSION}", text, flags=re.M)
    ini.write_text(text, encoding="utf-8")
    log(f"pinned kde/plasma to {PLASMA_VERSION}")


BREEZE_UNPACK = """\
    def unpack(self):  # plasma-windows: resolve directory symlinks
        if not super().unpack():
            return False
        import os
        import shutil

        def resolve(link):
            seen = 0
            while os.path.islink(link) and seen < 40:
                target = os.readlink(link)
                if target.startswith(chr(92) * 2 + "?" + chr(92)):  # strip the long-path prefix
                    target = target[4:]
                link = target if os.path.isabs(target) else os.path.join(os.path.dirname(link), target)
                seen += 1
            return os.path.normpath(link)

        for _ in range(20):  # links can point at links; repeat until none are left
            pending = []
            for root, dirs, files in os.walk(self.sourceDir()):
                pending += [os.path.join(root, d) for d in dirs if os.path.islink(os.path.join(root, d))]
            if not pending:
                return True
            for link in pending:
                target = resolve(link)
                if os.path.islink(target) or not os.path.isdir(target):
                    continue
                try:
                    os.unlink(link)
                except OSError:
                    os.rmdir(link)
                shutil.copytree(target, link, symlinks=False)
        return True"""


def breeze_icons_without_symlinks(bp: Path):
    """Unpack breeze-icons with symlinks resolved to plain copies.

    With Windows Developer Mode on, Craft keeps the tarball's symlinks.
    generate-symbolic-dark then "copies" each one with QFile::link, which
    on Windows writes a .lnk shortcut instead of a symlink, and the next
    step fails to parse that shortcut as SVG ("incorrectly encoded content").
    """
    f = recipe_file(bp, "kde/frameworks/tier1/breeze-icons")
    text = f.read_text(encoding="utf-8")
    new = re.sub(r"^(\s*)self\.subinfo\.options\.unpack\.keepSymlinksOnWindows\s*=.*$",
                 lambda m: f"{m.group(1)}self.subinfo.options.unpack.keepSymlinksOnWindows = False  {MARK}",
                 text, flags=re.M)
    # Craft's replaceSymlinksWithCopies() only sees symlinks that os.walk lists
    # as files; directory symlinks such as status/16@2x stay links and later
    # break Craft's install scan with "Access denied". Resolve them here.
    if "def unpack(self):  " + MARK not in new:
        new = new.rstrip("\n") + "\n\n" + BREEZE_UNPACK + "\n"
    # The recipe passes -DSKIP_INSTALL_ICONS=ON after BlueprintSettings args,
    # so flip it here: the port needs the icon files installed.
    new = new.replace('"-DSKIP_INSTALL_ICONS=ON",', f'"-DSKIP_INSTALL_ICONS=OFF",  {MARK}')
    if new != text:
        f.write_text(new, encoding="utf-8")
        log("breeze-icons: unpack symlinks as plain files, install icon files")


TAR_UNPACK = """\
    def unpack(self):  # plasma-windows: unpack without symlinks
        # Without Windows Developer Mode, Craft falls back to Python's tarfile,
        # which fails on the tarball's symlinks (cursor aliases in breeze).
        # Extract regular members, then turn each link into a plain copy.
        import os
        import shutil
        import tarfile

        utils.cleanDirectory(self.workDir())
        if not self.checkDigest(3):
            return False
        work = str(self.workDir())
        for archive in self.localFilePath():
            with tarfile.open(archive) as tar:
                links = []
                for m in tar.getmembers():
                    if m.issym() or m.islnk():
                        links.append(m)
                    else:
                        tar.extract(m, work, filter="fully_trusted")
            for _ in range(10):  # links can point at links
                left = []
                for m in links:
                    dest = os.path.join(work, m.name)
                    if m.issym():
                        src = os.path.normpath(os.path.join(os.path.dirname(dest), m.linkname))
                    else:
                        src = os.path.join(work, m.linkname)
                    if os.path.isdir(src):
                        shutil.copytree(src, dest, dirs_exist_ok=True)
                    elif os.path.isfile(src):
                        os.makedirs(os.path.dirname(dest), exist_ok=True)
                        shutil.copy2(src, dest)
                    else:
                        left.append(m)
                if not left or len(left) == len(links):
                    break
                links = left
        return self.applyPatches()"""


def unpack_without_symlinks(bp: Path, rel: str):
    """Give a recipe an unpack() that copies symlinked files instead of linking."""
    f = recipe_file(bp, rel)
    text = f.read_text(encoding="utf-8")
    if "def unpack(self):  # plasma-windows: unpack without symlinks" in text:
        return
    f.write_text(text.rstrip("\n") + "\n\n" + TAR_UNPACK + "\n", encoding="utf-8")
    log(f"{rel}: unpack symlinks as plain copies")


def pin_frameworks(bp: Path):
    ini = bp / "kde/frameworks/version.ini"
    text = ini.read_text(encoding="utf-8")
    m = re.search(r"^tarballs\s*=\s*(.*)$", text, flags=re.M)
    versions = [v.strip() for v in m.group(1).split(";") if v.strip()] if m else []
    if FRAMEWORKS_VERSION not in versions:
        versions.insert(0, FRAMEWORKS_VERSION)
        text = re.sub(r"^tarballs\s*=.*$", "tarballs = " + ";".join(versions), text, flags=re.M)
    text = re.sub(r"^defaulttarget\s*=.*$", f"defaulttarget = {FRAMEWORKS_VERSION}", text, flags=re.M)
    ini.write_text(text, encoding="utf-8")
    log(f"pinned kde/frameworks to {FRAMEWORKS_VERSION}")


def recipe_file(bp: Path, rel: str) -> Path:
    return bp / rel / (Path(rel).name + ".py")


def kio_extras_without_activities(bp: Path):
    """Build kio-extras (thumbnailers) without activities:/ and recentlyused:/.

    The recipe passes -DBUILD_ACTIVITIES=ON whenever plasma-activities-stats
    is active, after any BlueprintSettings args, and those workers don't
    configure against our plasma-activities build (Qt::Sql and
    Plasma::Activities targets missing).
    """
    f = recipe_file(bp, "kde/kdenetwork/kio-extras")
    if not f.exists():
        log("kio-extras: recipe not found, skipped")
        return
    text = f.read_text(encoding="utf-8")
    new = re.sub(r'f"-DBUILD_ACTIVITIES=\{[^"\n]*\}"', '"-DBUILD_ACTIVITIES=OFF"', text)
    if new == text and '"-DBUILD_ACTIVITIES=OFF"' not in text:
        sys.exit(f"ERROR: no BUILD_ACTIVITIES argument found in {f}")
    f.write_text(new, encoding="utf-8")
    log("kio-extras: activities workers off")


def add_new_recipes(bp: Path):
    for rel, body in NEW_RECIPES.items():
        f = recipe_file(bp, rel)
        if f.exists() and MARK not in f.read_text(encoding="utf-8"):
            log(f"kept upstream recipe {rel} (Craft ships it now)")
            continue
        f.parent.mkdir(parents=True, exist_ok=True)
        f.write_text(body.replace("{mark}", MARK), encoding="utf-8")
        log(f"wrote recipe {rel}")


def unlock(bp: Path, rel: str):
    f = recipe_file(bp, rel)
    text = f.read_text(encoding="utf-8")
    # Remove the restriction rather than naming "all platforms": Craft's
    # Platforms enum has no stable "All" member across versions.
    new, n = PLATFORM_RE.subn(lambda m: f"{m.group(1)}pass  {MARK}: platform restriction removed", text)
    if n and new != text:
        f.write_text(new, encoding="utf-8")
        log(f"unlocked platform restriction on {rel}")


def windows_incapable(bp: Path, dep: str) -> bool:
    f = recipe_file(bp, dep)
    if not f.exists():
        return False
    m = PLATFORM_RE.search(f.read_text(encoding="utf-8"))
    if not m or MARK in m.group(0):
        return False
    rhs = m.group(0).split("=", 1)[1].split("#", 1)[0].strip()
    if "NotWindows" in rhs or "~CraftCore.compiler.Platforms.Windows" in rhs:
        return True
    if ".Not" in rhs and ".Unix" not in rhs and ".Linux" not in rhs:  # older Craft: NotAndroid, NotMacOS, ...
        return False
    # a positive list ("Linux | FreeBSD", "NoPlatform") that leaves Windows out
    return "Windows" not in rhs and not rhs.startswith("~") and "All" not in rhs


def prune(bp: Path, rel: str):
    f = recipe_file(bp, rel)
    lines = f.read_text(encoding="utf-8").splitlines(keepends=True)
    dep_re = re.compile(r'^(\s*)self\.(runtime|build)Dependencies\["([^"]+)"\]')
    out, dropped = [], []
    for line in lines:
        m = dep_re.match(line)
        if m and windows_incapable(bp, m.group(3)) and m.group(3) not in UNLOCK:
            out.append(f"{m.group(1)}pass  {MARK}: dropped {m.group(3)} (not buildable on Windows)\n")
            dropped.append(m.group(3))
        else:
            out.append(line)
    if dropped:
        f.write_text("".join(out), encoding="utf-8")
        log(f"{rel}: dropped {', '.join(dropped)}")


def add_deps(bp: Path, rel: str, deps):
    f = recipe_file(bp, rel)
    text = f.read_text(encoding="utf-8")
    text = re.sub(rf"^.*{re.escape(MARK)}: extra dependency\n", "", text, flags=re.M)
    anchor = re.search(r"^(\s*)def setDependencies\(self\):\s*\n", text, flags=re.M)
    if not anchor:
        sys.exit(f"ERROR: no setDependencies() in {f}")
    indent = anchor.group(1) + "    "
    lines = "".join(f'{indent}self.runtimeDependencies["{d}"] = None  {MARK}: extra dependency\n' for d in deps)
    text = text[:anchor.end()] + lines + text[anchor.end():]
    f.write_text(text, encoding="utf-8")
    log(f"{rel}: added {len(deps)} missing dependencies")


def install_stubs(craft_root: Path, repo: Path):
    src = repo / "stubs" / "dbus-interfaces"
    for p in sorted(src.rglob("*")):
        if p.is_file():
            dst = craft_root / p.relative_to(src)
            dst.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(p, dst)
    log(f"installed KWin/ScreenSaver D-Bus interface stubs into {craft_root}")


def add_patches(bp: Path, repo: Path, component: str, version: str):
    rel = RECIPES[component]
    f = recipe_file(bp, rel)
    src = sorted((repo / "patches" / component).glob("*.patch"))
    for p in src:
        shutil.copyfile(p, bp / rel / p.name)
    entry = ", ".join(f'("{p.name}", 1)' for p in src)
    text = f.read_text(encoding="utf-8")
    text = re.sub(rf"^.*{re.escape(MARK)}: patches\n", "", text, flags=re.M)
    anchor = re.search(r"^(\s*)self\.versionInfo\.setDefaultValues\(.*\)\s*$", text, flags=re.M)
    if not anchor:
        sys.exit(f"ERROR: no setDefaultValues() in {f}")
    indent = anchor.group(1)
    line = f'{indent}self.patchToApply["{version}"] = self.patchToApply.get("{version}", []) + [{entry}]  {MARK}: patches\n'
    pos = anchor.end() + 1
    text = text[:pos] + line + text[pos:]
    f.write_text(text, encoding="utf-8")
    log(f"{rel}: {len(src)} patch(es) for {version}")


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--blueprints", required=True, type=Path, help="craft-blueprints-kde checkout")
    ap.add_argument("--blueprint-settings", type=Path, help="path to etc/BlueprintSettings.ini to update")
    ap.add_argument("--repo", type=Path, default=Path(__file__).resolve().parent.parent, help="plasma-windows checkout")
    args = ap.parse_args()

    bp, repo = args.blueprints, args.repo
    if not (bp / "kde/plasma/version.ini").exists():
        sys.exit(f"ERROR: {bp} is not a craft-blueprints-kde checkout")
    versions = json.loads((repo / "upstream-versions.json").read_text(encoding="utf-8"))["components"]

    pin_frameworks(bp)
    pin_plasma(bp)
    add_new_recipes(bp)
    for rel in UNLOCK:
        unlock(bp, rel)
    breeze_icons_without_symlinks(bp)
    unpack_without_symlinks(bp, "kde/plasma/breeze")
    kio_extras_without_activities(bp)
    for rel in PRUNE:
        prune(bp, rel)
    for rel, deps in EXTRA_DEPS.items():
        add_deps(bp, rel, deps)
    for component, info in versions.items():
        if component in SKIPPED:
            log(f"skipped {component} (not needed with the Windows 11 SDK)")
            continue
        if component not in RECIPES:
            sys.exit(f"ERROR: no recipe mapping for {component}")
        add_patches(bp, repo, component, info["version"])
    if args.blueprint_settings:
        write_blueprint_settings(args.blueprint_settings)
        # BlueprintSettings.ini lives in <CraftRoot>/etc
        install_stubs(args.blueprint_settings.resolve().parent.parent, repo)
    log("overlay applied")


if __name__ == "__main__":
    main()
