# CLAUDE.md

<!-- handoff:learnings:begin -->
## Session Learnings (auto-updated by handoff)

### Implicit Rules
- Next free patch numbers: libplasma 0014, plasma-workspace 0030
- New patches also need entries in patches/PATCHES.md and upstream-versions.json
- User does build and test; give commands with absolute paths
- Focus trace without rebuild: PLASMA_LOG_RULES=qt.qpa.window.debug=true;qt.quick.focus.debug=true plus QT_MESSAGE_PATTERN with time, then start-plasma-session.cmd; output in %LOCALAPPDATA%/plasma-win-session/plasmashell.log

### Key Decisions
- Decision: popup gives foreground back only after mouse release + 200 ms, not if another unpinned applet popup opened — Reason: taking focus from panel mid-click makes Qt Quick cancel press; button state alone unreliable because hide can outlast short click
- Decision: own popups with transient parent (not menus/tooltips) set active task to none; panel/desktop focus still ignored — Reason: matches Linux, while panel takes focus on every click and click-active-to-minimize must keep working
- Decision: LastActivated is real per-window timestamp — Reason: with no active task, group click must pick last used window

<!-- handoff:learnings:end -->
