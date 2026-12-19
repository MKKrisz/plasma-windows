---
date: 2026-12-19T21:45:42.671Z
project: plasma-windows
session: 32ffe140
schema_version: 1
next_steps_count: 5
has_blockers: false
keywords: plasma-windows, craft build, kickoff, applications.menu, breeze unpack, qt theming, plasmashell
headline: Goal: KDE Plasma 6 on Windows 11 Pro 26H2 for personal daily use, esp. work PC where OS replacement prohibited. Intent: 
---

# Session Handoff Snapshot
> **Generated:** 2026. 12. 19. 22:45:42

## 🎯 High-Level Objective
* **Goal:** Goal: KDE Plasma 6 on Windows 11 Pro 26H2 for personal daily use, esp. work PC where OS replacement prohibited. Intent: plasmashell beside Explorer, no KWin/DWM replacement, must survive Windows updates. Base: fork MKKrisz/plasma-windows (of ChPu437/plasma-windows), Plasma 6.7.4 / KF 6.28 via KDE Craft.

## 📌 Current State & Next Steps
* **Status:** Done: full Craft build through plasma-desktop, kirigami-addons, kquickcharts, qqc2-desktop-style, breeze; session script works; panel+wallpaper (desktop layout switched from Folder View to Desktop because desktop:/ blocks panels); Kickoff app list. Remaining (plan step 3): Kickoff icons missing, Qt windows theming (Windows-ish look), Folder View on real Desktop folder, kglobalaccel D-Bus service not found, thumbnails white, KWindowShadow failures, Task.qml undefined warnings. Step 4: work PC rollout after IT check. User has not yet committed latest changes.
* **Next Action:** User: commit+push latest changes; delete stubs\dbus-interfaces\share

### Remaining Queue
- [ ] Fix missing Kickoff icons (icon theme lookup / bridge .desktop Icon entries)
- [ ] Fix Qt window theming without forcing env styles
- [ ] Folder View pointed at real Desktop folder instead of desktop:/
- [ ] Add CraftRoot bin\data\dbus-1\services to tools\dbus\session-plasma.conf for kglobalaccel

## 🛠️ Modified Files Delta
* tools/craft-overlay.py: added TAR_UNPACK + unpack_without_symlinks(), applied to kde/plasma/breeze in main
* tools/plasma-common.cmd: style env vars commented out; pc_write_menu uses relative ../applications AppDir with explanatory comment
* tools/diag-launcher.cmd: new, collects plasmashell log, menu, verbose kbuildsycoca output, qtpaths into %LOCALAPPDATA%\plasma-win-session\launcher-diag

## 🚫 Failed Approaches (DO NOT RETRY)
* Approach: set QT_QUICK_CONTROLS_STYLE=org.kde.desktop + QT_STYLE_OVERRIDE=Breeze session-wide → Result: no panel, black desktop, empty config dialogs; log 'module Breeze is not installed' → Lesson: theming needs a different route (kdeglobals / platform theme), check log before forcing styles
* Approach: <DefaultAppDirs/> in applications.menu → Result: kbuildsycoca scanned Start Menu Programs only, Kickoff empty → Lesson: on Windows ApplicationsLocation = Start Menu
* Approach: absolute AppDir path via cmd echo → Result: sycoca parse error 'incorrectly encoded content' → Lesson: never write non-ASCII paths from cmd into XML

## 🔑 Crucial Context & Implicit Rules
* Windows cmd scripts in tools/ use CRLF line endings; keep them
* Craft: rebuild installed package after new patch with craft --ignoreInstalled <pkg>; compile-only rerun craft --make <pkg>
* Runtime: D-Bus session bus tcp:127.0.0.1:12443; plasmashell unique per bus (second copy exits 0); real logs in %TEMP%\plasmashell-debug.log
* Do not run py_compile inside the clone (creates tools/__pycache__)
* Container cannot reach invent.kde.org/download.kde.org; use github.com/KDE mirrors

## Key Decisions
- Decision: Craft + blueprints on master (cache 26.12, Qt 6.12.1), overlay pins only KF 6.28.0 + Plasma 6.7.4 — Reason: August pin's binary cache gone, Python built from source failed
- Decision: Claude edits clone via folder access, user commits/pushes — Reason: SSH remote, GitHub not linked to Claude
- Decision: kde/plasma/breeze recipe gets custom unpack() (unpack_without_symlinks in tools/craft-overlay.py) extracting regular members and copying link targets — Reason: Developer Mode off, Craft falls back to Python tarfile which dies on cursor symlinks
- Decision: applications.menu uses relative AppDir ../applications plus CraftRoot bin/data/applications — Reason: cmd echo writes OEM code page; accented user path broke XML; DefaultAppDirs on Windows = Start Menu (.lnk only)
- Decision: QT_QUICK_CONTROLS_STYLE / QT_STYLE_OVERRIDE lines commented out (rem) in tools/plasma-common.cmd — Reason: forcing them blanked panel and dialogs (QML module Breeze not installed)

## 🙋 User Contribution (human-authored)
Ran all Craft builds and session restarts, provided logs and screenshots, ran diagnostics, tested Kickoff and wallpaper behavior.

## Summary
Step 2 (build + first run) complete on cmgdev20262 (CraftRoot C:\CraftRoot). Session fixed: breeze unpack crash (Developer Mode off → Python tarfile fails on symlinks), blank panel/dialogs from forced Qt style env vars, empty Kickoff (applications.menu rejected: OEM code page + accented username). Plasmashell now runs beside Explorer: panel, wallpaper, Kickoff lists apps (no icons yet).

---
*A short hint surfaces on session start; full context loads only if your next prompt matches a keyword above, or via manual `/handoff-resume`. The same record is available as a sibling `.json` file for external tools.*