# CLAUDE.md

<!-- handoff:learnings:begin -->
## Session Learnings (auto-updated by handoff)

### Implicit Rules
- Overlay picks up patches/<component>/*.patch by glob, no registration needed; re-run overlay after patch changes
- Verify pw patches in container: clone github KDE/plasma-workspace v6.7.4, apply 0001..N with CR stripped

### Key Decisions
- Decision: no setTransientParent for desktop config view on WIN32, center on desktop screen — Reason: Qt maps transient parent to Win32 owner; activating owned window raises owner (full-screen desktop); owned windows not taskbar windows
- Decision: WindowsWindowTasksModel includes plasmashell own-pid windows with full WS_CAPTION (isOwnShellWindow), also for active-window tracking — Reason: desktop/panels/popups frameless so stay excluded; settings dialogs get entries like on KDE
- Decision: DesktopView flags add Qt::WindowStaysOnBottomHint on WIN32 — Reason: Qt WM_WINDOWPOSCHANGING handler forces HWND_BOTTOM on every z-order change; 0004 re-assert ran only after next expose/activation

<!-- handoff:learnings:end -->
