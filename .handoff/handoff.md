---
date: 2026-12-20T23:10:46.420Z
project: plasma-windows
session: c901aa1e
schema_version: 1
next_steps_count: 4
has_blockers: false
keywords: config dialog stacking, desktop wallpaper dialog, stays on bottom, pw 0024, task manager entry
headline: Goal: fix Desktop and Wallpaper dialog on Windows Plasma port. Opening it hid all other windows (desktop raised over the
---

# Session Handoff Snapshot
> **Generated:** 2026. 12. 21. 0:10:46

## 🎯 High-Level Objective
* **Goal:** Goal: fix Desktop and Wallpaper dialog on Windows Plasma port. Opening it hid all other windows (desktop raised over them, back on click); dialog had no panel task manager entry. Intent: daily-usable Plasma shell beside Explorer.

## 📌 Current State & Next Steps
* **Status:** Done: task entry for config dialogs (confirmed). Remaining: user rebuild + test of v2 stays-on-bottom; check desktop right-click menu still shows on top; user commits patches + PATCHES.md.
* **Next Action:** User: quit session, run overlay with absolute path, craft --ignoreInstalled plasma-workspace, start-plasma-session.cmd

### Remaining Queue
- [ ] Test: other windows stay visible with Desktop and Wallpaper open; desktop right-click menu still on top
- [ ] If menu breaks: replace StaysOnBottom with DesktopView nativeEvent WM_WINDOWPOSCHANGING filter that skips forcing bottom while desktop-owned popups visible
- [ ] User commits 0024 + PATCHES.md

## 🛠️ Modified Files Delta
* patches/plasma-workspace/0024-windows-config-dialog-toplevel.patch: new; desktopview.cpp (stays-on-bottom flag, no transient parent + centering on WIN32), libtaskmanager/windowswindowtasksmodel.cpp (isOwnShellWindow in addWindow/setActiveWindow/initialLoad)
* patches/PATCHES.md: 0024 entry after 0023 (CRLF)

## 🚫 Failed Approaches (DO NOT RETRY)
* Approach: remove transient parent only → Result: task entry works, desktop still raised → Lesson: some other path raises desktop; raiser unidentified (no raise/SetForegroundWindow/showingDesktop/editMode trigger found in shell code), block z-order changes at window level instead

## 🔑 Crucial Context & Implicit Rules
* Overlay picks up patches/<component>/*.patch by glob, no registration needed; re-run overlay after patch changes
* Verify pw patches in container: clone github KDE/plasma-workspace v6.7.4, apply 0001..N with CR stripped

## Key Decisions
- Decision: no setTransientParent for desktop config view on WIN32, center on desktop screen — Reason: Qt maps transient parent to Win32 owner; activating owned window raises owner (full-screen desktop); owned windows not taskbar windows
- Decision: WindowsWindowTasksModel includes plasmashell own-pid windows with full WS_CAPTION (isOwnShellWindow), also for active-window tracking — Reason: desktop/panels/popups frameless so stay excluded; settings dialogs get entries like on KDE
- Decision: DesktopView flags add Qt::WindowStaysOnBottomHint on WIN32 — Reason: Qt WM_WINDOWPOSCHANGING handler forces HWND_BOTTOM on every z-order change; 0004 re-assert ran only after next expose/activation

## 🙋 User Contribution (human-authored)
Reported bug; built and tested v1, confirmed task entry + icon, reported desktop still raised.

## Summary
Wrote pw 0024-windows-config-dialog-toplevel. v1 (no transient parent + task model lists own titled windows) gave task entry + icon (user confirmed) but desktop still raised. v2 adds Qt::WindowStaysOnBottomHint on DesktopView (WIN32). Patch applies cleanly after 0001-0023 against v6.7.4. Not compiled by Claude.

---
*A short hint surfaces on session start; full context loads only if your next prompt matches a keyword above, or via manual `/handoff-resume`. The same record is available as a sibling `.json` file for external tools.*