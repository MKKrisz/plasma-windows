# Building on Windows 11

How to build this fork from scratch on a Windows 11 PC (tested target:
Windows 11 Pro 26H2). The original port was built on Windows 10 LTSC with
Craft edits made by hand; `tools/setup-craft.ps1` now makes those edits
repeatable.

## What gets built

| Component | Version | Source |
| --- | --- | --- |
| Qt, Python, libraries, tools | whatever current Craft ships | Craft's prebuilt package cache |
| KDE Frameworks | 6.28.0 | built from source, patched |
| Plasma (libplasma, plasma-workspace, plasma-desktop, ...) | 6.7.4 | built from source, patched |

Craft and its blueprints track current `master`; only the KDE versions
the patches were written for are pinned (by `tools/craft-overlay.py`).
Pinning Craft itself to August 2026 was tried and dropped, because KDE
no longer serves the package cache for that version.

Plan for about 50 GB of disk and a first build that runs for several
hours (KDE Frameworks and Plasma compile from source).

## 1. Install the tools

1. **Visual Studio 2022 Build Tools** with the *Desktop development with
   C++* workload (MSVC v143 and the newest Windows 11 SDK).
2. **Git** and **Python 3** on `PATH`.
3. **KDE Craft**, from an *administrator-free* PowerShell:

   ```powershell
   iex ((New-Object System.Net.WebClient).DownloadString('https://raw.githubusercontent.com/KDE/craft/master/setup/install_craft.ps1'))
   ```

   Choose `C:\CraftRoot` as the install folder, Windows, MSVC 2022,
   x86_64. A short path matters: long build paths break `cl.exe`.
   (Any other folder works if you set `CRAFT_ROOT` to it.)

## 2. Prepare Craft for this port

From this repository:

```powershell
powershell -ExecutionPolicy Bypass -File tools\setup-craft.ps1
```

It updates Craft and its blueprints to `master`, disables Craft's daily blueprint
updates, writes the per-package options to `etc\BlueprintSettings.ini`,
and runs `tools\craft-overlay.py`, which:

* pins KDE Frameworks to 6.28.0 and Plasma to 6.7.4,
* copies `patches/<component>/*.patch` into each recipe and registers them,
* lifts Linux-only platform restrictions (kauth, kded, krunner,
  kglobalaccel, libplasma, plasma-activities-stats),
* drops dependencies that cannot build on Windows (kwin, kdesu) from
  plasma-workspace,
* adds recipes Craft does not ship: plasma-desktop, plasma5support,
  kactivitymanagerd.

Re-run it after changing anything under `patches/`.

## 3. Build

```powershell
C:\CraftRoot\craft\craftenv.ps1
craft dbus kactivitymanagerd plasma-desktop
```

If Qt GUI apps crash at load, the binary-cache Qt is the cause (seen in
the original port); rebuild it from source:
`craft --no-cache libs/qt6/qtbase`.

## 4. Run beside Explorer

```bat
tools\start-plasma-session.cmd
```

This starts the session bus, kded6, kactivitymanagerd and plasmashell. It
changes no Windows settings. Do **not** use `plasma-shell.cmd` option 2 or
`switch-shell.cmd install` on a machine you depend on: those replace
Explorer as your shell.

To use Plasma without the build environment, see [installing.md](installing.md).

## Known gaps on Windows 11

* Qt comes from the current cache (6.12 in December 2026), not the 6.11.1
  the original port used; patches may need small fixes for it.
* The Windows 11 taskbar is hidden by `tools\taskbar-hider.ps1` while
  plasmashell runs; it also switches the taskbar to auto-hide (so it
  reserves no screen space) and restores the original setting on exit
  (`taskbar-hider.ps1 -Restore` after a crash).
* `session-shell.cmd` and `deploy-vm.cmd` still contain the original
  author's `D:\Projects\CraftRoot` relocation trick for VM packages; it is
  harmless on a dev machine and will be reworked with packaging.
