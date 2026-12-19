# CLAUDE.md

<!-- handoff:learnings:begin -->
## Session Learnings (auto-updated by handoff)

### Implicit Rules
- Windows cmd scripts in tools/ use CRLF line endings; keep them
- Craft: rebuild installed package after new patch with craft --ignoreInstalled <pkg>; compile-only rerun craft --make <pkg>
- Runtime: D-Bus session bus tcp:127.0.0.1:12443; plasmashell unique per bus (second copy exits 0); real logs in %TEMP%\plasmashell-debug.log
- Do not run py_compile inside the clone (creates tools/__pycache__)
- Container cannot reach invent.kde.org/download.kde.org; use github.com/KDE mirrors

### Key Decisions
- Decision: Craft + blueprints on master (cache 26.12, Qt 6.12.1), overlay pins only KF 6.28.0 + Plasma 6.7.4 — Reason: August pin's binary cache gone, Python built from source failed
- Decision: Claude edits clone via folder access, user commits/pushes — Reason: SSH remote, GitHub not linked to Claude
- Decision: kde/plasma/breeze recipe gets custom unpack() (unpack_without_symlinks in tools/craft-overlay.py) extracting regular members and copying link targets — Reason: Developer Mode off, Craft falls back to Python tarfile which dies on cursor symlinks
- Decision: applications.menu uses relative AppDir ../applications plus CraftRoot bin/data/applications — Reason: cmd echo writes OEM code page; accented user path broke XML; DefaultAppDirs on Windows = Start Menu (.lnk only)
- Decision: QT_QUICK_CONTROLS_STYLE / QT_STYLE_OVERRIDE lines commented out (rem) in tools/plasma-common.cmd — Reason: forcing them blanked panel and dialogs (QML module Breeze not installed)

<!-- handoff:learnings:end -->
