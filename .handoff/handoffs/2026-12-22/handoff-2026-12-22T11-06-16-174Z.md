---
date: 2026-12-22T11:06:16.174Z
project: plasma-windows
session: 3cf4cb84
schema_version: 1
next_steps_count: 3
has_blockers: true
keywords: kickoff focus, launcher, tray popup, task manager active, meta key, libplasma 0013, plasma-workspace 0029, popupplasmawindow
headline: Goal: fix two launcher (Kickoff) focus bugs in Windows Plasma port: click on tray icon with launcher open only closed la
---

# Session Handoff Snapshot
> **Generated:** 2026. 12. 22. 12:06:16

## 🎯 High-Level Objective
* **Goal:** Goal: fix two launcher (Kickoff) focus bugs in Windows Plasma port: click on tray icon with launcher open only closed launcher; previous window stayed active in task manager so its icon minimized it. Core intent: Plasma usable daily on Windows, behaving like Linux.

## 📌 Current State & Next Steps
* **Status:** Done: both fixes confirmed by user 2026-12-22 12:05 local. Remaining: changes uncommitted when last checked; Meta cause unknown, no trace captured; launcher-to-tray switch less smooth than Linux, not measured.
* **Blocker:** None active. Meta 3-press problem unexplained; 0029 full refreshData on popup focus change is unproven suspect.
* **Next Action:** User: commit two new patches, patches/PATCHES.md and upstream-versions.json (plus handoff changes if wanted)

### Remaining Queue
- [ ] If Meta problem returns: capture trace before restarting Plasma, then check popupWindow setVisible after each press
- [ ] Only if user asks: reduce gap between launcher closing on press and tray popup opening on release

## 🛠️ Modified Files Delta
* patches/libplasma/0013-windows-popup-click-through-to-panel.patch: new, delayed focus give-back after popup hide
* patches/plasma-workspace/0029-windows-tasks-inactive-under-popups.patch: new, no active task under own popups, LastActivated timestamps
* patches/PATCHES.md: entries for 0013 and 0029
* upstream-versions.json: added libplasma 0013 and missing plasma-workspace 0021-0029

## 🚫 Failed Approaches (DO NOT RETRY)
* Approach: find Meta 3-press cause from code and existing logs → Result: no cause found, plasmashell.log empty → Lesson: start session with trace env vars and capture before restarting Plasma

## 🔑 Crucial Context & Implicit Rules
* Next free patch numbers: libplasma 0014, plasma-workspace 0030
* New patches also need entries in patches/PATCHES.md and upstream-versions.json
* User does build and test; give commands with absolute paths
* Focus trace without rebuild: PLASMA_LOG_RULES=qt.qpa.window.debug=true;qt.quick.focus.debug=true plus QT_MESSAGE_PATTERN with time, then start-plasma-session.cmd; output in %LOCALAPPDATA%/plasma-win-session/plasmashell.log

## Key Decisions
- Decision: popup gives foreground back only after mouse release + 200 ms, not if another unpinned applet popup opened — Reason: taking focus from panel mid-click makes Qt Quick cancel press; button state alone unreliable because hide can outlast short click
- Decision: own popups with transient parent (not menus/tooltips) set active task to none; panel/desktop focus still ignored — Reason: matches Linux, while panel takes focus on every click and click-active-to-minimize must keep working
- Decision: LastActivated is real per-window timestamp — Reason: with no active task, group click must pick last used window

## 🙋 User Contribution (human-authored)
Reported both bugs with screenshot and Linux comparison; built and tested patches; reported Meta problem and that restart cleared it; confirmed both fixes, noted battery popup opens less smoothly than on Linux.

## Summary
Wrote libplasma 0013 and plasma-workspace 0029, updated PATCHES.md and upstream-versions.json. User built and confirmed both fixes. Transient problem (Meta needed 3 presses) vanished after Plasma restart, cause unknown.

---
*A short hint surfaces on session start; full context loads only if your next prompt matches a keyword above, or via manual `/handoff-resume`. The same record is available as a sibling `.json` file for external tools.*