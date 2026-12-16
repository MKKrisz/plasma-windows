# Building on Windows 11

How to build this fork from scratch on a Windows 11 PC (tested target:
Windows 11 Pro 26H2). The original port was built on Windows 10 LTSC with
Craft edits made by hand; `tools/setup-craft.ps1` now makes those edits
repeatable.

## What gets built

| Component | Version | Source |
| --- | --- | --- |
| Qt | 6.11.1 | Craft (binary cache, or from source) |
| KDE Frameworks | 6.28.0 | Craft, patched |
| Plasma (libplasma, plasma-workspace, plasma-desktop, ...) | 6.7.4 | Craft, patched |
| Craft itself | commit `b575e0de` (2026-08-13) | pinned by `setup-craft.ps1` |
| craft-blueprints-kde | commit `ceadba0b` (2026-08-15) | pinned by `setup-craft.ps1` |

Plan for about 50 GB of disk and a first build that runs for several
hours (overnight if Qt is compiled from source).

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

It pins Craft and its blueprints, disables Craft's daily blueprint
updates, writes the per-package options to `etc\BlueprintSettings.ini`,
and runs `tools\craft-overlay.py`, which:

* pins Plasma to 6.7.4,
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

## Known gaps on Windows 11

* The pinned Craft commits are from August 2026. If Craft's binary cache
  for that version is gone, Craft builds from source (slower, same result).
* The Windows 11 taskbar and the Plasma panel both claim screen space;
  set the Windows taskbar to auto-hide for now.
* `session-shell.cmd` and `deploy-vm.cmd` still contain the original
  author's `D:\Projects\CraftRoot` relocation trick for VM packages; it is
  harmless on a dev machine and will be reworked with packaging.
