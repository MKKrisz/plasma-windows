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
     kactivitymanagerd).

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
    "kconfig": "kde/frameworks/tier1/kconfig",
    "kcoreaddons": "kde/frameworks/tier1/kcoreaddons",
    "kwindowsystem": "kde/frameworks/tier1/kwindowsystem",
    "kauth": "kde/frameworks/tier2/kauth",
    "kded": "kde/frameworks/tier3/kded",
    "kiconthemes": "kde/frameworks/tier3/kiconthemes",
    "kio": "kde/frameworks/tier3/kio",
    "krunner": "kde/frameworks/tier3/krunner",
    "libplasma": "kde/plasma/libplasma",
    "plasma-activities-stats": "kde/plasma/plasma-activities-stats",
    "plasma-workspace": "kde/plasma/plasma-workspace",
    "plasma-desktop": "kde/plasma/plasma-desktop",
    "plasma5support": "kde/plasma/plasma5support",
    "kactivitymanagerd": "kde/plasma/kactivitymanagerd",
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

# Recipes whose dependency lists are pruned of Windows-incapable packages.
PRUNE = ["kde/plasma/plasma-workspace", "kde/plasma/plasma-desktop"]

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
}


# Per-package Craft options (etc/BlueprintSettings.ini). Merged into any
# section the file already has, so no section is ever duplicated.
BLUEPRINT_SETTINGS = {
    "kde/frameworks/tier2/kauth": {"args": "-DKF_IGNORE_PLATFORM_CHECK=ON", "buildTests": "False"},
    "kde/frameworks/tier3/kded": {"args": "-DKF_IGNORE_PLATFORM_CHECK=ON", "buildTests": "False"},
    "kde/frameworks/tier3/krunner": {"args": "-DKF_IGNORE_PLATFORM_CHECK=ON", "buildTests": "False"},
    "kde/frameworks/tier3/kglobalaccel": {"args": "-DKF_IGNORE_PLATFORM_CHECK=ON -DWITH_X11=OFF", "buildTests": "False"},
    "kde/plasma/libplasma": {"buildTests": "False"},
    "kde/plasma/plasma-activities-stats": {"buildTests": "False"},
    "kde/plasma/plasma-workspace": {"buildTests": "False"},
    "kde/plasma/plasma-desktop": {"buildTests": "False"},
    "kde/plasma/plasma5support": {"buildTests": "False"},
    "kde/plasma/kactivitymanagerd": {"args": "-DBUILD_KAMD_SQLITE_PLUGIN=OFF", "buildTests": "False"},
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
    new, n = PLATFORM_RE.subn(lambda m: f"{m.group(1)}self.parent.package.categoryInfo.platforms = CraftCore.compiler.Platforms.All  {MARK}", text)
    if n and new != text:
        if "from CraftCore import CraftCore" not in new and "import CraftCore" not in new:
            new = "from CraftCore import CraftCore\n" + new
        f.write_text(new, encoding="utf-8")
        log(f"unlocked platform restriction on {rel}")


def windows_incapable(bp: Path, dep: str) -> bool:
    f = recipe_file(bp, dep)
    if not f.exists():
        return False
    m = PLATFORM_RE.search(f.read_text(encoding="utf-8"))
    if not m or MARK in m.group(0):
        return False
    line = m.group(0)
    return "NotWindows" in line or ("Linux" in line and "Windows" not in line) or ("Unix" in line and "Windows" not in line)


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
    for rel in PRUNE:
        prune(bp, rel)
    for component, info in versions.items():
        if component in SKIPPED:
            log(f"skipped {component} (not needed with the Windows 11 SDK)")
            continue
        if component not in RECIPES:
            sys.exit(f"ERROR: no recipe mapping for {component}")
        add_patches(bp, repo, component, info["version"])
    if args.blueprint_settings:
        write_blueprint_settings(args.blueprint_settings)
    log("overlay applied")


if __name__ == "__main__":
    main()
