# Windows porting patches

Canonical patches for building KDE components on Windows. Each patch is
kept next to the component it modifies and is applied with `patch -p1`
from the unpacked source root (Craft `patchToApply` for craft-managed
packages; manual `patch -p1` for plain CMake builds).

Design, usage and implementation notes for everything we built on top of
the stock KDE sources: see `docs/windows-port-notes.md`.

## plasma-workspace (6.7.4) - Phase 3 M3.1 minimal shell

Applied via Craft recipe `patchToApply["6.7.4"]` (blueprint
`kde/plasma/plasma-workspace`, local edit: platform restriction removed):

* `0001-windows-build-conditions.patch` - top-level `CMakeLists.txt`:
  add `WITH_WAYLAND` option (default OFF on Windows), guard
  `find_package(X11)`/wayland-only subdirectories, skip Linux-only
  components (`appmenu`, `xembed-sni-proxy`, `ksmserver`,
  `logout-greeter`, `klipper`, `devicenotifications`, `kcminit`),
  demote KSysGuard/Canberra to OPTIONAL in `feature_summary`.
* `0002-subdir-wayland-guards.patch` - per-file `Q_OS_WIN`/`WITH_WAYLAND`
  guards across libkworkspace, libtaskmanager, libnotificationmanager,
  libclock, libklookandfeel, components (dbus, keyboardlayout,
  sessionsprivate), shell, krunner, ksplash, startkde, applets
  (notifications, systemtray, kicker, digital-clock), wallpapers:
  * KX11Extras/KStartupInfo/KWaylandExtras/LayerShellQt includes and
    usage sites,
  * Wayland protocol header includes (`qwayland-*-v1.h`) and
    `QWaylandClientExtension` classes,
  * `kdisplaymanager.cpp` replaced by a Windows stub (X11 session
    manager API), `outputorderwatcher.cpp` falls back to the base class,
  * `virtualdesktopinfo.cpp` gets a `WindowsPrivate` fallback and the
    `tasktools.cpp`/`utils.cpp`/`servicesFromPid` `environ` name clash
    with MSVC CRT is renamed,
  * DBus interface XML for KWin VirtualKeyboard and StatusNotifier*
    installed into `CraftRoot\bin\data\dbus-1\interfaces`,
  * MSVC `QByteArrayView` range-for fixes.
* `0003-minimal-shell-subsets.patch` - M3.1 scope reduction: applets
  (8 of 19 kept: calendar, digital-clock, kicker, lock_logout,
  panelspacer, margins-separator, notifications, systemtray), all
  runners deferred, containmentactions reduced to contextmenu/paste/
  applauncher, optional top-level components deferred (marked
  `# deferred: enabled in later M3 stages`).

M3.1 acceptance: `plasmashell.exe` builds and starts, creates the
full-screen desktop window (`Desktop @ QRect(0,0 2560x1440)`) and stays
alive. The shell package (`org.kde.plasma.desktop`) is taken from the
plasma-desktop 6.7.4 tarball (not yet built) and installed at
`%LOCALAPPDATA%\plasma\shells\org.kde.plasma.desktop`; the session bus
address must be `tcp:host=127.0.0.1,port=12443` (see
`tools/start-plasma-session.cmd`).

## plasma-desktop (6.7.4) - Phase 3 M3.2 desktop layout

Applied via Craft recipe `patchToApply["6.7.4"]` (blueprint
`kde/plasma/plasma-desktop`, local edit: platform restriction removed):

* `0001-windows-minimal-scope.patch` - top-level `CMakeLists.txt`:
  `BUILD_KCM_TABLET`/`BUILD_KCM_TOUCHPAD_X11` default OFF, Qt6WaylandClient
  and X11/XCB/Plasma5Support/KSysGuard/KSMServerDBusInterface demoted to
  QUIET/OPTIONAL, `xkbregistry`/`xkb_base` checks skipped on WIN32,
  `ConfigureChecks.cmake` includes `CheckFunctionExists` (CMake 4);
  scope reduction: only layout-templates, containments (desktop/panel/
  folder) and applets (kickoff, trash, pager, showdesktop, minimizeall,
  activitypager, showActivityManager, icontasks) are built; runners,
  kcms, toolboxes, knetattach, emojier, kaccess and friends deferred;
  taskmanager/window-list/kimpanel/keyboardlayout applets deferred
  (KSysGuard/wayland dependencies); folder plugin/tests get `Qt::DBus`,
  `foldermodel.cpp` unistd guard, `pagermodel.cpp` wayland guard +
  `abstracttasksmodel.h` include.
* `0002-windows-desktop-folder.patch` - folder plugin `foldermodel.cpp`:
  on Windows `FolderModel::resolve()` maps `desktop:/<sub>` to the real
  Desktop folder (`QStandardPaths::DesktopLocation`, follows OneDrive
  redirection). There is no desktop:/ KIO worker in this port and listing
  it never finished, which kept the wallpaper blank and the panels from
  appearing. The config value stays `desktop:/`, so the "Desktop" choice
  in the location settings and `.desktop` parsing keep working. Also fixes
  the `.directory` watch path and rename mapping for file:// URLs.
* `0003-windows-shell-icons.patch` - folder plugin `foldermodel.cpp`:
  on Windows, shortcuts and programs (.lnk, .url, .exe, .ico, .bat, ...)
  get their icon from the Windows shell (`QFileIconProvider`), and the
  item label hides `.lnk`/`.url` like Explorer. The `display` role keeps
  the real file name so renaming can't drop the extension.

M3.2 acceptance: plasmashell loads the full default layout
(`plasma-org.kde.plasma.desktop-appletsrc` contains desktopcontainment +
org.kde.panel + kickoff/pager/icontasks/showdesktop), desktop window
shows and the process stays alive. Package data must be mirrored to
`%LOCALAPPDATA%\plasma\` (QStandardPaths on Windows uses LOCALAPPDATA;
craft installs under `CraftRoot\bin\data`). Panel window rendering is
follow-up (M3.3).

## M3.3 - panel window + applets

* `plasma-workspace 0002` (shell/main.cpp): on Windows a debug
  `QtMessageHandler` writes all Qt logging to `%TEMP%\plasmashell-debug.log`
  (Qt's default handler only writes to OutputDebugString on Windows GUI
  programs, so QML errors were invisible otherwise).
* `plasma-desktop 0001` (desktoppackage/contents/views/Panel.qml): guard
  `KX11Extras.compositingActive` with `KWindowSystem.isPlatformX11`
  (KX11Extras QML singleton is not registered on Windows).
* Wallpaper configuration: `[Containments][n][Wallpaper][org.kde.image][General]`
  `Image=` must point at an existing file; craft installs no wallpaper
  images, so a generated gradient PNG is used
  (`CraftRoot\share\wallpapers\plasma-windows-default.png`).

## plasma5support (6.7.4)

`0001-windows-build-fixes.patch` - `CMakeLists.txt`: add Qt6 DBus
component (dataengines use `qt_add_dbus_interface`), `WITH_X11` default
OFF; `src/CMakeLists.txt`: skip dataengines (X11-era weather/geolocation
engines with MSVC narrowing errors). Provides the
`org.kde.plasma.plasma5support` QML module required by kickoff.

M3.3 acceptance: plasmashell shows desktop + wallpaper + panel window
with kickoff/pager/icontasks/showdesktop applets loaded (no applet load
errors in the debug log).

## kcoreaddons (6.28.0) - startup hang fix

`0001-skip-sam-user-picture.patch` - `src/lib/util/kuser_win.cpp`:
`KUser::faceIconPath()` returns an empty string on Windows. The upstream
implementation calls `SHGetUserPicturePath`, which walks the SAM account
database over RPC (`SamConnect`) and hangs plasmashell's main thread at
startup (CPU 100%, window not responding; recovered with WinDbg thread
stack: `KAboutData::setProgramLogo -> SHGetUserPicturePath -> SamConnect`).
Applied via Craft recipe `patchToApply["6.28.0"]` (blueprint
`kde/frameworks/tier1/kcoreaddons`).

## plasma-workspace M3.3 follow-up

* `shell/panelshadows.cpp`: `hasShadows()` returns false on Windows
  (KWindowShadow is not implemented by the Windows backend; every failed
  `create()` logged a warning and panels re-triggered it constantly).
  Shadows are deferred to a visual-polish milestone.

M3.3b acceptance: plasmashell starts, stays responsive (CPU idle when
not interacting), desktop + panel windows show, no KWindowShadow spam.

## libplasma (6.7.4)

Applied via Craft recipe `patchToApply["6.7.4"]` (blueprint
`kde/plasma/libplasma`, local edit: platform restriction removed):

* `0001-wayland-optional.patch` - `WITH_WAYLAND` option default OFF on
  Windows; guard the Wayland-only find_package blocks.
* `0002-subdir-wayland-guards.patch` - Q_OS_WIN guards for KX11Extras
  includes in the blur/theme code, a Windows stub for
  `plasmashellwaylandintegration` and the CMake wayland source lists.

## plasma-activities-stats (6.7.4)

* `0001-export-const-iterator-members.patch` - `resultset.h`: annotate
  the nested `ResultSet::Result` and `ResultSet::const_iterator` member
  functions with `PLASMAACTIVITIESSTATS_EXPORT`. MSVC only exports
  explicitly marked members, so the upstream DLL is missing e.g.
  `const_iterator::operator++`; kicker fails to link without this.
  Applied via Craft recipe `patchToApply["6.7.4"]`.

## kauth (6.28.0)

* `0001-windows-build-fixes.patch` - compile fixes for the Windows
  backend (`QMetaTypeModuleHelper` guarded, missing includes) plus
  `find_package(Qt6DBus)` for the DBus backend (as
  `qt_add_dbus_interface` requires).
* `0002-qmetatype-gui-helper-qt610.patch` - `QMetaTypeModuleHelper`
  was removed in Qt 6.10; use plain `QMetaType` on Qt >= 6.10.
  Applied via Craft recipe `patchToApply["6.28.0"]`.

## krunner (6.28.0)

* `0001-find-qt6dbus.patch` - link the DBus runner against Qt6DBus.
* `0002-dbusrunner-wayland-guard.patch` - guard the Wayland-only
  startup-notification include with `Q_OS_WIN`.
  Applied via Craft recipe `patchToApply["6.28.0"]`.

## kwindowsystem (6.28.0) - Windows backend`0001-windows-backend.patch` adds a complete Windows platform backend
(Phase 3 M2):

* framework core: `Platform::Windows` + `isPlatformWindows()`;
  `KWindowInfo` Windows data support (caption/pid/geometry/state via
  Win32/DWM, snapshots in the existing private class, `CHECK_PLATFORM`
  guard); new public `KWindowSystemWindows` (window list, stacking order,
  active window, work area, change signals) + private interface and plugin
  interface extension `createWindowList()`.
* plugin `KF6WindowSystemWindowsPlugin` (`src/platforms/windows/`):
  `KWindowSystemPrivateV5` impl (activateWindow via the classic
  foreground-stealing dance, showingDesktop via minimize/restore, XDG
  token APIs as documented no-ops), `KWindowEffects` (DWM accent policy:
  acrylic blur behind, blur as background-contrast approximation),
  `WindowList` (EnumWindows + SetWinEventHook out-of-context hooks,
  queued signal delivery; hook handler methods must be `Q_INVOKABLE` for
  string-based `QMetaObject::invokeMethod`).
* build wiring: `KWINDOWSYSTEM_WINDOWS` option (auto-ON on WIN32),
  sources/headers/install rules, plugin into
  `kf6/org.kde.kwindowsystem.platforms`.

Applied via Craft recipe `patchToApply["6.28.0"]`.

## qtbase (6.11.1) - SDK 19041 fallback

`0001-modernwindows-style-sdk19041-fallback.patch` (in
`libs/qt6/qtbase/.craft/`, applied for all versions):
`qwindows11style.cpp` uses `DWMWA_WINDOW_CORNER_PREFERENCE` and friends
which only exist in Windows SDK >= 22000; the MSVC branch now falls back
to the literal values (mirroring the existing MinGW fallback) when the
constants are not defined.

## kded (6.28.0)

* `0001-skip-posix-signal-handling-on-windows.patch`
  `src/kded.cpp`: guard the `signal(SIGTERM/SIGHUP)` calls with
  `#ifdef Q_OS_UNIX` (MSVC has no `SIGHUP`).
  Applied via Craft recipe `patchToApply["6.28.0"]` (blueprint
  `kde/frameworks/tier3/kded`, local edit: platform restriction removed).

## kactivitymanagerd (6.7.4)

Built as a plain CMake project (no Craft blueprint) from the release
tarball into `D:\Projects\CraftRoot\build\custom\kactivitymanagerd`:

* `0001-sqlite-plugin-portable-sleep.patch`
  `ResourceScoreMaintainer.cpp`: replace `unistd.h`/`sleep(1)` with
  `QThread::sleep(1)`.
* `0002-version-header-case-collision.patch`
  `src/service/Application.cpp`: include the generated version header by
  its unique name. On Windows the source tree `src/service/Version.h`
  shadows the generated `build/version.h` (case-insensitive lookup).
* `0003-version-header-case-collision-cmake.patch`
  `CMakeLists.txt`: rename the generated header to
  `kactivitymanagerd_version.h` to avoid the collision above.
* `0004-sqlite-plugin-optional.patch`
  `src/service/plugins/CMakeLists.txt`: make the sqlite resource
  scoring/linking plugin optional (`BUILD_KAMD_SQLITE_PLUGIN`, default
  OFF). It requires KIO's `kdirnotify.h` which KIO does not install on
  Windows.
* `0005-sqlite-plugin-without-kdirnotify.patch`
  `ResourceLinking.cpp`: when `kdirnotify.h` is missing, replace
  `org::kde::KDirNotify` with a no-op stub (it only refreshes the
  `activities:/` KIO worker, which is not built on Windows). The overlay
  now builds the plugin (`-DBUILD_KAMD_SQLITE_PLUGIN=ON`), so the
  resources database exists and plasma-activities-stats stops logging
  "There is no database".

## Applying to a fresh tarball

```bat
for %%f in (patches\kactivitymanagerd\*.patch) do patch -p1 -d <src-dir> -i %%f
```

## Craft notes

* Blueprint local edits (platform restrictions) live in
  `CraftRoot\etc\blueprints\locations\craft-blueprints-kde\...`; daily
  blueprint updates are disabled (`EnableDailyUpdates = False` in
  `CraftSettings.ini`) so local edits persist.
* `CraftRoot\etc\BlueprintSettings.ini` carries per-package build args:
  `KF_IGNORE_PLATFORM_CHECK=ON` (KDEPlatformCheck escape hatch),
  `WITH_X11=OFF`, `buildTests = False`.

## plasma-workspace (6.7.4) - M3.6+ shell work

`0004-windows-m36-shell.patch` (applied after 0001-0003) - all shell /
taskbar work of M3.6-M3.7:

* `shell/shellcorona.cpp`: `setDashboardShown` is a no-op on Windows
  ("show desktop" is a KWin effect; the KWindowSystem Windows backend
  minimized every top-level window including the desktop itself).
* `shell/desktopview.cpp`: keep the desktop at the bottom of the window
  stack (`WS_EX_NOACTIVATE` + `HWND_BOTTOM`, re-asserted on
  Expose/ActivationChange/WindowActivate).
* `shell/panelview.cpp/.h`: `updateWorkArea()` ->
  `SystemParametersInfo(SPI_SETWORKAREA)` so maximized windows stop at
  the panel edge (show/hide/move/resize update; hide restores).
* `shell/main.cpp`: re-assert `QIcon::setThemeSearchPaths` with
  `<appdir>/data/icons` after the Kirigami controls plugin overwrote
  them during QML engine setup (Windows).
* `libtaskmanager/windowswindowtasksmodel.{h,cpp}` (new): the Windows
  window tasks model (Win32 icons, activate/close/minimize/maximize).
  2026-08-14 porting-review pass (A1/A2/C3/C4/C5): the model now consumes
  `KWindowSystemWindows` events (windowAdded/windowRemoved/
  activeWindowChanged) instead of its own EnumWindows + taskbar-candidate
  copy on a 500ms polling timer - the duplicated candidate filter is
  gone, the initial snapshot goes through the same
  `KWindowSystemWindows::windows()` path, and a 2s refresh timer keeps
  title/icon/state roles current (WinEventHook does not report those).
  `iconForWindow` no longer destroys WM_GETICON/GCLP_HICON handles
  (shared, owned by window/class - only the SHGetFileInfo fallback
  handle is owned). 2026-08-14 follow-up: `setActiveWindow` filters out
  plasmashell's own windows - clicking the panel activates it (needed
  since 0005 for popup-menu dismissal) and without the filter the panel
  became the tracked active window, so clicking an active task's icon
  never matched activeWindow and TaskTools fell through to
  requestActivate instead of requestToggleMinimized (click-to-minimize
  broke). The real Windows taskbar never takes activation either.
* `libtaskmanager/windowtasksmodel.cpp`: create `WindowsWindowTasksModel`
  on Windows (Wayland/X11 branches excluded).
* `libtaskmanager/concatenatetasksproxymodel.{h,cpp}`: on Windows a
  hand-rolled aggregation (Qt 6.11 `QConcatenateTablesProxyModel`
  fails to map Windows models - data() reads empty).
* `shell/CMakeLists.txt`, `libtaskmanager/CMakeLists.txt`: link
  KF6::IconThemes / dwmapi; add the Windows model sources.

2026-08-13 hygiene pass (review-driven): dropped the encoding-damaged
first hunk of `shell/main.cpp` (a UTF-8 BOM had sneaked into the source
line `/*`, producing a mojibake-only change; the BOM was removed from
the work tree too), and re-synced the `windowswindowtasksmodel.cpp`
hunk line count (457 -> 456 after the PLASMA-DEBUG removal). Reverse
dry-run against the work tree now passes for the whole patch.

`0005-windows-panel-activatable.patch` (applied after 0004) - keep the
panel activatable on Windows so third-party tray popup menus dismiss
correctly:

* `shell/panelview.cpp`: do not set `Qt::WindowDoesNotAcceptFocus` on
  Windows (constructor and both `refreshStatus` branches). The
  constructor flag maps to `WS_EX_NOACTIVATE`; with it set, clicking the
  panel never produces a focus change, so `TrackPopupMenu` menus (and
  Chromium self-drawn menus) opened from tray icons stay open until an
  item is clicked. Keeping the panel activatable mirrors how the real
  Explorer taskbar behaves.

Note: the desktop window keeps its `WS_EX_NOACTIVATE` (0004) on purpose.
Making it activatable (or activating the panel from a desktop click)
causes every window to flash: activation raises the full-screen desktop
and the HWND_BOTTOM re-assertion pulls it back (and any deferred
SetForegroundWindow triggers a DWM animation). Trade-off accepted for
now: tray popup menus are dismissed by clicking other windows or the
panel, not the desktop.

`0006-windows-workarea-debounce.patch` (applied after 0005) - debounce
the work-area update so the panel (auto-hide / snap) animation no longer
stalls window dragging:

* `shell/panelview.cpp`: `moveEvent` used to call `updateWorkArea()`
  synchronously; the hide/show animation fires `moveEvent` every frame
  and each `SPI_SETWORKAREA` with `SPIF_SENDCHANGE` synchronously
  broadcasts `WM_SETTINGCHANGE` to every top-level window - dragging a
  window while the panel animated was severely laggy until the animation
  finished. `moveEvent` now restarts a single-shot `QTimer` (0 ms) which
  collapses the whole animation into one `updateWorkArea()` call after
  the last frame; show/hide keep their direct calls.
* `shell/panelview.h`: add `QTimer m_workAreaTimer` member.

`0007-windows-session-backend.patch` (applied after 0006) - Windows power
backend for the KDE session actions (powers the kickoff LeaveButtons /
windowsmenu power menu):

* `libkworkspace/sessionmanagementbackend.cpp`: new `WindowsSessionBackend`
  - shutdown/reboot via `InitiateSystemShutdownExW` (enables the
  SE_SHUTDOWN_NAME privilege), suspend/hibernate via `SetSuspendState`,
  all canXyz true; `SessionBackend::self()` selects it on Windows
  (logind does not exist there).
* `libkworkspace/sessionmanagement.cpp`: `requestShutdown`/`requestReboot`/
  `requestLogout` bypass the ksmserver/LogoutPrompt DBus calls on Windows
  and hand the action straight to the backend (logout =
  `ExitWindowsEx(EWX_LOGOFF)`, lock = `LockWorkStation`).

## kwindowsystem (6.28.0) - 0001 updated

`0001-windows-backend.patch` regenerated from the clean 6.28.0 source;
adds `windowslist.cpp::setShowingDesktop` skipping windows of the
current process (so "show desktop" never hides the plasma desktop/panel).

2026-08-14 (A2 from the porting review): `EVENT_OBJECT_HIDE` now routes to
`handleWindowRemoved` instead of `handleWindowAdded` - routing HIDE to
the add-path dropped the window in `isTaskbarCandidate`
(`IsWindowVisible == false`) and never emitted `windowRemoved`, leaving
stale entries in the taskbar. SHOW re-adds; behaviour matches Explorer.
Also widened the object hook range from `EVENT_OBJECT_CREATE..DESTROY`
to `EVENT_OBJECT_CREATE..HIDE`: SHOW(0x8002)/HIDE(0x8003) are outside
the old range, so windows created while invisible were never re-added on
SHOW (taskbar did not grow when opening windows).
Note: `setShowingDesktop` remains unused by the shell (KWin effect
semantics differ); documented so nobody misuses it.

Also carries (2026-08-13, re-verified by craft rebuild from clean tar):

* `slideWindow` popup animation: KWin slide emulation for popups/dialogs
  only (180 ms OutCubic position slide from the panel edge + opacity
  fade-in; panels are excluded - a fade would break the floating panel's
  height animation).
* **AccentState enum fix**: `AccentEnableBlurbehind` is 3 and
  `AccentEnableAcrylicBlurBehind` is 4 (the implementation used 4/5,
  which map to ACRYLIC/HOSTBACKDROP; blur-behind popups fell back to a
  plain translucent surface). Verified with `probe/blurprobe.cpp` and a
  `GetWindowCompositionAttribute` readback.

## kiconthemes (6.28.0)

`0001-windows-icon-theme-paths.patch` (new):

* `src/kicontheme.cpp`: add `QCoreApplication::applicationDirPath()/data/icons`
  to the icon theme dir list (ctor + `KIconTheme::list()`) - Craft
  bundles data next to the executable, QStandardPaths does not know it.
* `KIconTheme::current()`: skip the KIconEngine virtual theme names
  (`KIconEngine` / `breeze-internal`) on Windows and fall through to
  the configured (kdeglobals) theme.

## plasma-workspace (6.7.4) - 0009 KDE styles

* `shell/main.cpp`: on Windows, plasmashell sets the Qt Quick Controls
  style (`org.kde.desktop`), the widget style (`breeze`) and the
  kdeglobals color palette itself. On Linux plasma-integration does this;
  Windows has no KDE platform theme, so Qt used its native "Windows"
  styles. Environment variables are not used: `QT_STYLE_OVERRIDE` wins
  over `QT_QUICK_CONTROLS_STYLE` (Qt then wanted a QML style "Breeze" and
  the shell went blank) and both leak into apps launched from Kickoff.
* `shell/CMakeLists.txt`: links Qt::QuickControls2 and KF6::ColorScheme
  on WIN32.

## libplasma (6.7.4) - 0003 regenerated

`0003-windows-popup-positioning.patch` regenerated; adds
`PopupPlasmaWindow::updatePosition()` `Q_OS_WIN` branch (apply the
TransientPlacementHelper rect like X11), visualParent recovery from the
QML parent chain, popup-only off-screen parking at componentComplete
(anti-flicker; must not affect the desktop window), delayed
re-positioning in `PlasmaWindow::showEvent`, and removal of the
`socketWindowPositionChanged` call in `updateVisibility` (it squashed
the widget explorer).

2026-08-13 update (craft-rebuild verified):

* all `PLASMA-DEBUG` ad-hoc logging removed (the "visualParent NULL"
  and "windowStateChanged" qWarning calls were never meant to stay).
* **`Dialog::showEvent` re-applies `updateTheme()` on Windows**: the
  popup's HWND only exists once the window is shown, so the
  blur/background-contrast request made earlier (when QML set
  backgroundHints) was dropped by the KWindowEffects backend and never
  retried - popups stayed semi-transparent instead of blurred.

2026-08-15 update (craft-rebuild verified):

* `updatePosition()` `Q_OS_WIN` branch now gives **hover popups
  (tooltips)** an 8 px gap from the panel window. On X11/Wayland the
  visual gap comes from the KWin compositor shadow; Windows has none,
  so tooltips sat flush against - or, anchored to buttons inside the
  panel, on top of - the panel. Hover popups are detected by class
  (`ToolTipDialog`; the Qt::ToolTip window flag is not set reliably).
  The push direction is decided by where the tooltip sits relative to
  the panel (left/right/top/bottom neighbor, center-distance fallback
  for overlap), clamped to the screen. Click popups (kickoff, tray,
  volume) intentionally stay flush with the panel edge - the flat
  border there is upstream Plasma behavior, and the `syncBorders`
  logic keeps it that way.

## libplasma (6.7.4) - 0004 window thumbnail

`0004-windows-window-thumbnail.patch` - `WindowThumbnail` gets a
Windows branch: live-ish window preview via `PrintWindow`
(PW_RENDERFULLCONTENT -> RGB32 -> texture, refreshed every 500 ms while
visible); icon fallback for minimized/invalid windows.

2026-08-13 fix: the Windows icon-fallback path used
`QStringLiteral(plasma)` (missing quotes - upstream writes
`QStringLiteral("plasma")`); it only compiled because the object file
was never rebuilt from the patched source. Fixed and verified by a
craft rebuild from the clean tarball.

`0005-windows-thumbnail-cache.patch` (2026-08-14, porting review C2) -
move `PrintWindow` out of the QSG render thread: `updatePaintNode` runs
on the render thread and `PrintWindow` synchronously waits for the
target window to process WM_PRINT - a hung target stalled the whole
scene graph. The 500ms `refreshThumbnail` timer now captures into a
cached QImage on the GUI thread; `windowsThumbnailToTexture` only
consumes the cache (icon fallback when empty).

## libplasma (6.7.4) - 0006 dwm live thumbnail

`0006-windows-dwm-live-thumbnail.patch` (2026-08-27) - **live** previews
via `DwmRegisterThumbnail`/`DwmUpdateThumbnailProperties` (public dwmapi,
Vista+): DWM itself composites the source window into a rect of our own
top-level window - always current-frame pixels, no capture, no CPU copy.
`updatePaintNode` renders a fully transparent hole while live, so the
preview shows through translucent dialogs under either DWM z-order
semantics; destination rect = item scene rect x devicePixelRatio,
aspect-fitted around center from `DwmQueryThumbnailSourceSize`;
re-synced on window Move/Resize/ScreenChange plus a low-frequency timer
audit catching source minimize/unminimize. Fallback chain untouched
(PrintWindow cache -> icon); `PLASMA_NO_DWM_THUMBNAILS=1` kill switch;
MSVC-only `#pragma comment(lib,"dwmapi.lib")`.

Repro note: the committed `0004-windows-window-thumbnail.patch` carried
a corrupted *context* line (`QLatin1String(xcb)` instead of upstream's
quoted form), so plain `git apply` rejected hunk 2 outside the original
authoring tree (fuzzy `patch` tolerated it locally). Replaced by an
LF-normalized quote-repaired copy; verified against the official
libplasma-6.7.4 tarball (sha256 match) - stack 0002->0006 now applies
cleanly end-to-end with raw `git apply`.

## kio (6.28.0) - Dolphin prerequisite

`0001-windows-export-all-symbols.patch` - `CMakeLists.txt` sets
`CMAKE_WINDOWS_EXPORT_ALL_SYMBOLS ON` on Windows. MSVC does not export
move special members of dllexport classes (`KFileItem(KFileItem&&)`,
`operator=(KFileItem&&)`), which makes Dolphin fail to link
("undefined symbol: QList<KFileItem>::QList(QList&&)"). Member-level
export is impossible (C2487), hence the whole-library export. See
`docs/dolphin-windows.md` for the Dolphin build.

2026-08-14 (porting review B5): the suggested alternative - inlining
`= default` move members in the header - was verified and rejected:
`KFileItem` is PIMPL (`QExplicitlySharedDataPointer<KFileItemPrivate>`),
the private class is only complete in the .cpp, so consumers fail to
compile the inline move ctor (`KFileItemPrivate` incomplete in
qshareddata.h). `EXPORT_ALL_SYMBOLS` stays; the patch was regenerated
(clean diff vs the tarball) and documents the PIMPL reason.

## kconfig (6.28.0)

`0001-windows-trust-desktop-files.patch` (new, 2026-08-13): let
`KDesktopFile` accept the generated `.desktop` bridge files used to
expose native Windows apps (notepad/calc/...) in kickoff. Applied via
Craft recipe `patchToApply["6.28.0"]` (blueprint
`kde/frameworks/tier1/kconfig`).

## Known limitations / accepted trade-offs (2026-08-14, porting review)

* **Tray popup menus do not dismiss on desktop clicks** (plasma-workspace):
  the desktop keeps `WS_EX_NOACTIVATE` on purpose - making it activatable
  (or programmatically activating the panel from a desktop click) flashes
  every window (activation raises the full-screen desktop, HWND_BOTTOM
  re-assertion pulls it back; any deferred SetForegroundWindow also
  triggers a DWM animation). Menus dismiss via other windows or the panel.
* **libplasma `Dialog` re-declares `Q_PROPERTY(bool visible)`** (0003):
  intentional and correct (QML `visible` bindings go through
  `Dialog::setVisible` which positions the popup) - upstream-candidate,
  not a bug; intentionally not guarded so Windows gets the fix.
* **plasma-workspace `dbustype.h` adds `operator==` unconditionally**
  (0002): friend functions, no ABI impact; needed for MSVC containers.
* **kconfig `isAuthorizedDesktopFile` returns true on Windows** (0001):
  no executable-bit concept; all shipped `.desktop` files are trusted.
  Risk is low (no .desktop interpreter ecosystem on Windows) but user-
  writable paths are trusted too.
* **kiconthemes skips virtual theme names** (`KIconEngine`,
  `breeze-internal`): symptom-level fix, brittle if the KIconEngine
  plugin renames; accepted.
* **kwindowsystem `slideWindow` animation vs libplasma popup positioning**
  (0003/0004): solved by kwindowsystem 0004, which takes a re-position
  during the animation as the new resting place. (The old animation of
  `pos` never moved anything: QWindow has no such property.)
* **kwindowsystem `AlignedTimer` (Windows)** only aligns once at
  construction (Linux realigns every cycle): clock drift is negligible
  with VeryCoarseTimer; accepted.
* **plasmashell log handler** (`plasmaWindowsLogHandler`) opens/appends/
  closes `%TEMP%\plasmashell-debug.log` per message, no locking: debug
  only; acceptable.
* **`SetWinEventHook` never unhooked** (kwindowsystem plugin): process-
  resident plugin, hook dies with the process; accepted.
* **kio `CMAKE_WINDOWS_EXPORT_ALL_SYMBOLS`** kept: the inlined `= default`
  alternative fails (PIMPL, see the kio section above).

## Runtime data (not source patches)

* **`CraftRoot\bin\data\wallpapers\Next` wallpaper package** (2026-08-13):
  `defaultWallpaperPackage()` falls back to `wallpapers/Next`, which
  Craft never installs; without it the image wallpaper's `providerType`
  stays `Unknown`, `loadWallpaper()` never completes and **the panel is
  never created** (UiReady never fires). The package contains
  `metadata.json` (KPackageStructure `Wallpaper/Images`) and
  `contents/images/1920x1080.png` (size-encoded filename so
  `findPreferredImageInPackage` picks it). The older
  `share\wallpapers\plasma-windows-default.png` + `Image=` config entry
  is superseded by this (the config entry is lost on config restore,
  the package is found automatically).

## Build notes (craft rebuild, 2026-08-13)

* Patches are applied by Craft with GNU `patch.exe` (MSYS build) from
  the **blueprint copies** under
  `CraftRoot\etc\blueprints\locations\craft-blueprints-kde\...` - keep
  them in sync with `patches/` (there is no shared link).
* **Never rebuild `work\build` trees with a long cwd**: paths like
  `...\CMakeFiles\plasmashell-6.0-...-panels.dir\..._autogen\mocs_compilation.cpp.obj`
  exceed MAX_PATH (260) and cl.exe fails with a misleading
  `C1083: 无法打开源文件 ... Invalid argument`. Always drive ninja from
  the Craft short path instead:
  `ninja -C D:\_\9ad84e1c\build install` (short paths are per-package
  junctions listed in `D:\_`).
* A craft build from a clean tarball is the only reliable patch
  validation (`craft --ignoreInstalled --no-cache <pkg>` after deleting
  `build\kde\plasma\<pkg>\work` and the `image-*` dirs); the binary
  cache and installdb otherwise report "up to date" and never reapply
  the patches.

## kglobalacceld (6.7.4) - Windows global shortcuts

New Craft recipe `kde/plasma/kglobalacceld` (tools/craft-overlay.py,
`-DWITH_X11=OFF`). Upstream only has xcb and KWin backends.

* `0001-windows-platform-plugin.patch` - adds `src/plugins/windows`
  (`KGlobalAccelDWindows`, platform "windows"): a `WH_KEYBOARD_LL` hook on
  its own thread feeds every key press/release to the registry (like KWin
  on Wayland), so modifier-only shortcuts work (Meta opens Kickoff).
  Grabbed keys are eaten; Win/Alt releases are masked with VK 0xE8 so the
  Start menu / menu bar don't open on top of a shortcut. AltGr (fake LCtrl
  + RAlt) is not treated as Ctrl+Alt. Also installs
  `org.kde.kglobalaccel.service` so the bus can start the daemon.
  Limits: Win+L / Ctrl+Alt+Del can't be taken; no shortcuts while an
  elevated window has focus (UIPI).

## plasma-workspace (6.7.4) - 0010 launcher without KWin

* `0010-windows-launcher-without-kwin.patch` - `ShellCorona::activateLauncherMenu()`
  asked KWin for the active output and did nothing without a reply; on
  Windows it uses the screen under the cursor.

* `0011-windows-krunner-exec-suffix.patch` - KRunner's kglobalaccel
  `.desktop` had `Exec=<prefix>/bin/krunner`; KIO can't find an absolute
  path without `.exe` on Windows, so Alt+Space failed with "program not
  found". Appends `@CMAKE_EXECUTABLE_SUFFIX@`.
* `0012-windows-krunner-runners.patch` - 0003 had disabled every KRunner
  runner, so KRunner never showed results. Re-enables services (apps),
  locations (paths/URLs) and shell (commands).
* `0013-windows-panel-appbar-workarea.patch` - the panel reserves its
  strip by registering as an appbar (`SHAppBarMessage` ABM_NEW/QUERYPOS/
  SETPOS, ABM_REMOVE on hide/destroy, re-asserted on ABN_POSCHANGED)
  instead of `SPI_SETWORKAREA`, which Explorer overwrote whenever it
  recomputed the work area, so maximized windows went under the panel.
  Uses the native window/monitor rects (physical pixels, any monitor) and
  reserves only for "Always visible" panels, like KWin struts. Reserves
  thickness() only (not the floating gap), like the Wayland exclusive zone.
* `0014-windows-tasks-logical-geometry.patch` - `WindowsWindowTasksModel`
  returned window geometry in physical pixels (GetWindowRect, including
  the invisible resize borders) while the panel compares it with its
  logical rect; on a scaled display nearly every window "touched" the
  panel and a floating panel never floated. Geometry is now the DWM
  visible frame mapped to Qt logical coordinates of its screen (matched by
  device name), ScreenGeometry uses the same matching, and cloaked windows
  (other virtual desktop, suspended UWP) count as hidden.
* `0015-windows-panel-no-per-frame-slide.patch` - `positionPanel()` /
  `positionAndResizePanel()` no longer call `KWindowEffects::slideWindow`
  on Windows: our backend animates immediately (slide + fade from 0) for a
  visible window, and the floating animation calls these every frame, so
  floating <-> docked flickered and then snapped.
* `0016-windows-tasks-geometry-events.patch` - `WindowsWindowTasksModel`
  listens to EVENT_OBJECT_LOCATIONCHANGE and MINIMIZESTART/END and emits
  geometry/state-only `dataChanged` (coalesced to 16ms), so the panel sees
  a window touching it right away instead of after the 2s refresh.
* `0017-windows-klipper-clipboard.patch` - builds `klipper` and the
  `org.kde.plasma.clipboard` applet. Clipboard history comes from
  KSystemClipboard's QClipboard backend (WM_CLIPBOARDUPDATE). libklipper is
  STATIC on Windows (only the QML plugin links it; avoids MSVC exports),
  Wayland/X11 code is behind `Q_OS_WIN`, kconf_update and autotests are
  skipped. Content marked by password managers
  (ExcludeClipboardContentFromMonitorProcessing, Clipboard Viewer Ignore,
  CanIncludeInClipboardHistory=0) is not recorded. The Meta+V popup opens
  at the cursor and takes focus via KWindowSystem::activateWindow.
* `0018-windows-tasks-packaged-app-icons.patch` - `WindowsWindowTasksModel`
  resolves packaged (UWP/MSIX) apps by AppUserModelID: the window property
  System.AppUserModel.ID, else the child `Windows.UI.Core.CoreWindow`'s
  process (UWP frames belong to ApplicationFrameHost.exe), else
  GetApplicationUserModelId of the window's own process. Icon and name come
  from `shell:AppsFolder\<AUMID>` (IShellItemImageFactory, cached), so
  Windows Settings & co. get their icon and name in the task manager
  instead of none / "ApplicationFrameHost". New instance launches
  `explorer.exe shell:AppsFolder\<AUMID>`.

* `0021-windows-tasks-merge-launchers.patch` - a pinned launcher and the
  running window of the same app become one task-manager entry.
  `WindowsWindowTasksModel` maps each window to its Start menu .desktop
  entry (tools/build-startmenu-desktops.ps1) by AppUserModelID
  (`shell:AppsFolder\<AUMID>` in Exec), else full exe path (.lnk target),
  else unique exe file name (Squirrel/versioned folders, bare KDE Exec), and
  then reports AppId = menuId, LauncherUrl = `applications:<menuId>` and
  the entry's name, exactly what LauncherTasksModel reports for the pin, so
  `TaskTools::appsMatch` pairs them. Cached per window, rebuilt on
  KSycoca::databaseChanged. `appsMatch` also pairs old exe-path pins
  (file:///.../app.exe, from "Pin" on a window before this patch) with
  windows running that exe.

* `0022-windows-tasks-concat-signals.patch` - the Windows
  `ConcatenateTasksProxyModel` (0004 replaced QConcatenateTablesProxyModel)
  now forwards rowsAboutToBeInserted/Removed, moves, layout changes and
  resets with proper begin/end pairing. It used to announce a removal only
  after the source had dropped the row, so TasksModel's "window closed,
  re-check launchers" handler read the wrong row: launchers hidden by a
  window (0021) stayed hidden and pinned items vanished on window close.

* `0023-windows-panel-drop-target.patch` - the panel window is created with
  `Qt::Window | Qt::FramelessWindowHint`. With FramelessWindowHint alone
  its type was Qt::Widget, and Qt's Windows plugin registers only
  Window/Dialog/Tool/... top-levels as OLE drop targets, so every drop on
  the panel was refused ("no" cursor): task manager icons could not be
  rearranged. (qt.qpa.mime log: setDropSiteEnabled never ran for PanelView.)

* `0024-windows-config-dialog-toplevel.patch` - the desktop's "Desktop and
  Wallpaper" dialog (and desktop applet settings) is no longer given the
  desktop window as transient parent on Windows; it is centred on the
  desktop's screen instead. Qt makes a transient parent the Win32 owner, and
  activating an owned window raises its owner, so the full-screen desktop
  covered every other window while the dialog had focus; owned windows are
  also not taskbar windows. `WindowsWindowTasksModel` now lists plasmashell's
  own titled (WS_CAPTION) windows, so these settings dialogs get a task
  manager entry; frameless shell windows (desktop, panels, popups) stay out.
  The desktop view also gets `Qt::WindowStaysOnBottomHint` on Windows: Qt
  then rewrites every z-order change of it (WM_WINDOWPOSCHANGING) to
  HWND_BOTTOM, so nothing can lift the desktop over other windows (0004's
  HWND_BOTTOM re-assert only ran after the next expose/activation event).

* `0025-windows-wallpaper-transition-no-layer.patch` - the wallpaper
  crossfade no longer uses an item layer when Qt Quick runs on the software
  renderer (`QT_QUICK_BACKEND=software`, set by plasma-common.cmd). Qt's
  software layers are drawn misplaced when the display scale is not 100%,
  so the new wallpaper faded in shifted up (by 25% of the height at 125%)
  and jumped into place at the end. The background color is left out during
  the fade so that it does not darken it (except with the "fit" and
  "centered" positioning, where the color is visible anyway and the fade
  is slightly darker halfway). Same for the day/night wallpaper switch.
  With a GPU backend nothing changes.

* `0026-windows-tasks-force-foreground.patch` - activating a task
  (`WindowsWindowTasksModel::requestActivate`) no longer relies on a plain
  `SetForegroundWindow()`. After a global shortcut (Meta+1..9) plasmashell
  is not the process with the last input event, so Windows could refuse the
  switch, depending on how quickly the key was released. It now attaches to
  the foreground window's input queue for the call (as kwindowsystem does for
  popups; skipped if that window hangs), retries once after injecting the
  unassigned key 0xE8, and logs "Windows refused to activate window" if both
  fail.

* `0027-windows-tray-item-foreground.patch` - before the system tray passes a
  click on to a StatusNotifierItem, plasmashell calls
  `AllowSetForegroundWindow(ASFW_ANY)`. The items of Windows apps come from
  trayhost.exe (`src/trayhost`), which relays the click to the app; without
  this neither may take the foreground, so the app's window opened in the
  background and its tray menu did not close on a click elsewhere.

* `0028-windows-krunner-foreground.patch` - KRunner opened with Alt+Space
  didn't get keyboard focus. It is a process of its own, and activated
  itself with a plain `SetForegroundWindow()` (Qt's `requestActivate()`),
  before the native window was shown. kglobalacceld's permission is void at
  the next key event, before the krunner.exe it starts has handed over to
  the running instance. `View::showEvent` now forces the foreground once the
  window is visible, the same way as 0026 (own copy, KRunner doesn't link
  libtaskmanager), and logs "Windows refused to activate KRunner" if that
  fails. Alt+Space on a visible but unfocused KRunner focuses it instead of
  hiding it, as on X11.

* `0029-windows-tasks-inactive-under-popups.patch` - while the launcher or
  another applet popup has the keyboard, no task is reported as active, as
  on X11/Wayland. The model ignored all of plasmashell's own frameless
  windows, so the previous window kept its highlight and a click on its icon
  minimized it instead of focusing it. The panel itself is still ignored
  (it takes focus on every click, 0005), so "click the active task to
  minimize" keeps working. `LastActivated` is now a real timestamp per
  window: a click on a group brings up its last used window.

## libplasma (6.7.4) - 0007 popup activation

* `0007-windows-popup-activation.patch` - `AppletPopup::showEvent` forces
  the popup to the foreground (KWindowSystem::activateWindow, the
  AttachThreadInput dance in the kwindowsystem backend). Without it a popup
  opened by a global shortcut (Meta -> Kickoff) appeared without keyboard
  focus because of the Windows foreground lock.

## libplasma (6.7.4) - 0008 popup owner click

* `0008-windows-popup-owner-click.patch` - `PopupPlasmaWindow` no longer
  hides when focus moves to the panel because the mouse was pressed on the
  item that owns the popup (the system tray, or an applet's own icon). The
  panel takes focus on Windows (plasma-workspace 0005), so the popup used to
  hide on press, before the click reached QML; clicking another tray icon
  then only closed the tray popup. Now the click decides, as on X11/Wayland:
  the tray switches to the clicked item, an applet's own icon closes it.
  After the left-button release the popup gets the keyboard back.
  When a popup hides and Windows activates its owner (the panel), the
  foreground goes back to the topmost app window (skipped while a mouse
  button is down), so the panel no longer keeps the keyboard and its focus
  indicator.

## libplasma (6.7.4) - 0009 tooltip flush with panel

* `0009-windows-tooltip-flush-with-panel.patch` - removes the tooltip
  special case from 0003 (2026-08-15 update). It pushed tooltips 8 px away
  from the panel's window geometry, which also covers the transparent
  floating margin, so they hovered 16 px above a floating panel and 24 px
  above a docked one (default margins). Tooltips now use the position
  upstream computes from the panel's window mask, like the click popups:
  right against the visible panel, as on X11/Wayland.

## libplasma (6.7.4) - 0010 tooltip keeps popup open

* `0010-windows-tooltip-keeps-popup-open.patch` - corrects 0008. Tooltips
  are `PopupPlasmaWindow`s too, so when a tooltip inside the system tray
  popup went away, 0008 took the foreground from its owner (the tray popup)
  and gave it to another app, which closed the tray popup. Only popups that
  had the keyboard themselves, and are not owned by another popup, give it
  back now.

## libplasma (6.7.4) - 0011 popup stays under an app's menu

* `0011-windows-popup-stays-under-app-menu.patch` - Windows apps draw their
  tray icon's menu themselves and take the foreground for it, which closed
  the system tray popup under the menu. After a click in the popup, losing
  the focus to another program now waits up to 400 ms for a menu and keeps
  the popup open while the menu is. Win32 menus are recognised with
  `GetGUIThreadInfo`; for menus drawn by a toolkit (Electron, WPF) the popup
  stays after a right click until an ordinary window comes to the front.

## libplasma (6.7.4) - 0012 tooltip above popups

* `0012-windows-tooltip-above-popups.patch` - panel tooltips showed up behind
  an open launcher or tray popup. KWin has a separate layer for tooltips;
  Windows only has one "topmost" band for the panel, its popups and tooltips,
  ordered by which window was raised last. `ToolTipArea::showToolTip` now
  puts the tooltip on top of that band each time it is shown or moves to
  another item, without activating it or moving its owner (the panel).

## libplasma (6.7.4) - 0013 popup click through to panel

* `0013-windows-popup-click-through-to-panel.patch` - corrects 0008. With
  the launcher open, a click on a tray icon hides the launcher first and
  then has to reach the icon. 0008 gave the foreground back to the last app
  right after the hide unless a mouse button was still down, but hiding can
  take longer than a short click or a touchpad tap. Then the panel lost the
  focus before it had handled the click, and Qt Quick dropped it. The focus
  is now given back only after the release plus 200 ms, and not if the click
  opened another applet's popup.

## libplasma (6.7.4) - 0014 popup stays during a click on the panel

* `0014-windows-popup-stays-during-panel-click.patch` - the panel takes the
  focus on a press here, which hid the launcher before the click had opened
  the other popup. On X11/Wayland the launcher stays until the new popup
  takes the focus. Now it does here too: it hides when another popup of the
  same panel gets the focus, 150 ms after the release if none does, at once
  if a context menu opens, and after 500 ms if the button is held.

## libplasma (6.7.4) - 0015 popup survives its activation

* `0015-windows-popup-survives-activation.patch` - with Meta, the launcher
  sometimes only played its closing animation. When Windows doesn't accept
  the foreground permission from kglobalacceld, 0007 forces the popup to the
  foreground, and the popup loses the focus for an instant while its input
  queue is attached to the other app's. That hid it. A loss of focus to no
  window of ours within 500 ms of opening is now checked again after 150 ms.

## ksvg (6.28.0) - 0001 theme cache in slices

* `0001-save-pixmap-cache-in-slices.patch` - `ImageSetPrivate` saves the
  rendered theme pixmaps to its cache (PNG-compressed) 600 ms after the last
  one was drawn, on the GUI thread, all at once. After a color change the
  whole theme is waiting, which blocked plasmashell for 80-115 ms. With
  "accent color from wallpaper" on, every wallpaper change recolors the
  theme, so the save landed about 1.35 s after each wallpaper fade and
  froze the next fade when the wallpaper was changed again quickly. The
  save now runs in slices of about 3 ms, 20 ms apart. Not Windows-specific.

## kwindowsystem (6.28.0) - 0003 UWP uncloak events

* `0003-windows-uwp-uncloak-events.patch` - the window list also listens to
  EVENT_OBJECT_CLOAKED/UNCLOAKED. ApplicationFrameHost shows UWP frames
  (Windows Settings, Calculator) while still cloaked and uncloaks them
  later; the SHOW event was rejected as cloaked, so those windows never
  appeared in the task manager and the panel ignored them (it floated
  over a maximized Settings window).

## kwindowsystem (6.28.0) - 0004 sliding popups

* `0004-windows-sliding-popups.patch` - `slideWindow` now does what KWin's
  sliding popups effect does: 200 ms OutCubic over at most eight text lines
  with a fade, once per show, clipped at the popup's own resting edge so it
  never covers the panel. Closing is animated too: a picture of the popup is
  taken from the screen just before the native window is hidden and slides
  away behind the panel in a click-through window with a thread of its own.
  Replaces the 180 ms animation of 0001, of which only the fade worked.

## kwindowsystem (6.28.0) - 0005 blur behind the panel and popups

* `0005-windows-blur-backdrop.patch` - `enableBlurBehind` puts a window with
  Windows 11's acrylic backdrop (DWMWA_SYSTEMBACKDROP_TYPE, 22H2 or later)
  right below the blurred one and keeps it there. The accent policy of 0001
  no longer blurs on Windows 11 (tested on build 26300: accents 3 and 4 are
  solid black), and DWM can't blur behind Qt's layered windows directly.
  Corners are DWM's own (4 or 8 px, picked from the mask), so they may
  differ slightly from the style's. Needs Settings > Personalization >
  Colors > Transparency effects; without it, or in battery saver mode,
  popups are plainly see-through as before. Background contrast has no
  Windows counterpart and does nothing. The backdrop has a DWM
  shadow; for popups of the panel it is stacked below the panel, so the
  shadow does not fall on it. It ends on the last pixel that the software
  renderer surely draws (at 125% it sometimes leaves one out), and ignores
  the minimum size Windows has for framed windows, so it also fits thin
  panels and tooltips.

## plasma-desktop (6.7.4) - 0004 no panel focus flash

* `0004-windows-no-panel-focus-flash.patch` - `Panel.qml` hides the
  "Panel Focus Indicator" on Windows. The panel takes focus on every click
  (plasma-workspace 0005), so the indicator flashed over the whole panel,
  e.g. while switching tray popups (libplasma 0008). On X11/Wayland a click
  never focuses the panel, so it never shows for mouse use there either.

## System Settings (6.7.4) - Windows-relevant pages only

Only the pages that make sense next to the Windows shell are built.
Hardware, network, power, users, region, date/time, fonts and cursors
stay in Windows Settings (fonts and cursors need fontconfig/Xcursor;
Windows cursors are system-wide anyway).

* plasma-workspace `0019-windows-appearance-kcms.patch` - enables `kcms/`
  with a Windows subset: Global Theme (`kcm_lookandfeel`, plus
  `plasma-apply-lookandfeel` and the light/dark auto-switcher kded),
  Colors (`kcm_colors`, `plasma-apply-colorscheme`, accent color kded),
  Application Style (`kcm_style`), Plasma Style (`kcm_desktoptheme`,
  `plasma-apply-desktoptheme`) and Icons (`kcm_icons`). `krdb` becomes an
  INTERFACE target (krdb.h is already a no-op stub, 0002). X11::X11 links
  are dropped when the target does not exist, the colors KCM's Wayland
  window export is compiled out, `icons/main.cpp` no longer includes
  unistd.h, and the kcminit/lookandfeeltool symlinks are skipped (they
  need Developer Mode).
* plasma-workspace `0020-windows-live-look-refresh.patch` - plasmashell's
  in-process style setup (0009) moves to `shell/windowslook.{h,cpp}`,
  which also follows the KCMs' D-Bus change signals
  (`org.kde.KGlobalSettings.notifyChange`, `org.kde.KIconLoader.iconChanged`)
  and re-applies the widget style, palette and icon theme from kdeglobals.
  On Linux the KDE platform theme does this; there is none on Windows.
  The palette is also re-applied from a zero timer, after KIconThemes'
  KColorSchemeManager set its own.
* plasma-desktop `0005-windows-shortcuts-kcms.patch` - enables `kcms/`
  with Shortcuts (`kcm_keys`, talks to our kglobalacceld) and Quick
  Settings (`kcm_landingpage`, System Settings' home page) only.
* plasma-desktop `0006-windows-theme-previews-without-layers.patch` - the
  theme previews on Quick Settings no longer use QML layers with the
  software renderer (`QT_QUICK_BACKEND=software`), which draws layers
  shifted or blank when the display scale is not 100% (same Qt bug as
  plasma-workspace 0025). The light Breeze preview was blank, Breeze Dark
  was cut off, and "Automatic" was partly upside down. "Automatic" shows
  two plain image halves there instead of `SplitView`, which needs layers.
* systemsettings `0001-windows-systemsettings.patch` - new Craft recipe
  entry (`kde/plasma/systemsettings`). `main.cpp` on Windows: same
  `windowslook` as plasmashell, Craft's `bin/data/icons` added to Qt's icon
  search path (also after Kirigami resets it) and the kdeglobals icon theme
  set when Qt has none, and the Plasma session bus address used when
  started outside the session. `kcm_proxy` is hidden (Windows owns the
  proxy); more pages can be hidden per user with kdeglobals
  `[KDE Control Module Restrictions]` `<kcm id>=false`. The
  kglobalaccel symlink install step is skipped.

* systemsettings `0003-windows-sidebar-columns-without-clip.patch` - turns
  off clipping on the two sidebar pages. With both columns shown (large or
  maximized window) one of them stayed blank: Qt 6.12's `updateDirtyNode`
  changes a clip node's rect without marking it dirty, so the software
  renderer keeps the empty clip of a page that was off screen. Fixed in
  qtdeclarative's dev branch (`setClipRect` -> `setRect`); drop this patch
  once Craft's Qt has that.

* kinfocenter `0001-windows-about-this-system.patch` - builds only
  "About this System" (`kcm_about-distro`) on Windows. OS name, version
  and build come from the registry (ProductName says "Windows 10" on
  Windows 11, so it is corrected from the build number), kernel version is
  the NT version plus UBR, memory from GetPhysicallyInstalledSystemMemory/
  GlobalMemoryStatusEx, GPUs from DXGI (software adapter skipped),
  manufacturer/model from HKLM\HARDWARE\DESCRIPTION\System\BIOS instead
  of the KAuth dmidecode helper. No libdrm, OpenGL/Vulkan helpers, docs or
  kinfocenter app.

## Downloaded themes ("Get New...") - karchive, kpackage, kconfig, icons

KNewStuff, its dialog and the `.knsrc` files already came with the build.
These changes make what it downloads usable on Windows.

* karchive (6.28.0) `0001-windows-links-in-archives.patch` - KArchive wrote
  symlinks as `.lnk` files, which broke most icon packs. File links become
  hard links and directory links become junctions (neither needs Developer
  Mode), only to content of the same archive. Names Windows can't store, or
  that would leave the target folder (`\`, `:`), are skipped. Names that
  differ only in case can't coexist; the first one stays.
* kpackage (6.28.0) `0001-windows-dependencies-and-uninstall.patch` - a
  global theme that depends on something without a `.knsrc` file here
  (KWin decorations, effects, cursors) installs without that part instead
  of failing. The dependency handler gets Craft's `bin` in PATH and
  10 minutes instead of 30 seconds. Uninstalling by absolute path works
  (it built `/C:/...`). Updates no longer block the GUI thread.
* plasma-workspace `0031-windows-downloaded-icon-themes.patch` and
  systemsettings `0002-windows-downloaded-icon-themes.patch` -
  `windowslook` adds `%LOCALAPPDATA%\icons` to Qt's icon search path, sets
  the icon theme before QML loads, falls back to Breeze and reloads
  Kirigami icons when only the icon theme changes. The Icons page removes
  a theme without following junctions.
* plasma-workspace `0033-windows-plasma-style-list.patch` - the Plasma
  Style page took the theme name from a path with `QDir::separator()` in it
  but looked for `/`. Every theme was called "plasma", so the list showed
  one entry and choosing it selected a theme that doesn't exist.
* ksvg (6.28.0) `0002-remove-image-set-by-object.patch` - ImageSet objects
  for a missing theme (such as that "plasma") are loaded as "default" but
  filed under the missing name, and were removed by the wrong one. The
  dangling pointer crashed System Settings when the Plasma Style page was
  opened again. Not Windows-specific.
* kpackage (6.28.0) `0002-windows-archive-types.patch` - `.tar.gz` packages
  failed as dependencies of a global theme ("unsupported archive format
  application/gzip"): `knshandler.exe` doesn't find `bin\data\mime`, and
  Qt's built-in types only name the compression.
* kconfig is built with `-DUSE_DBUS=ON` (BLUEPRINT_SETTINGS in
  `tools/craft-overlay.py`). It is off by default on Windows, which made
  KConfigWatcher silent: a new Plasma style needed a plasmashell restart.
* kconfig (6.28.0) `0002-windows-watcher-exit-hang.patch` - goes with
  USE_DBUS. A KConfigWatcher in a DLL static (KStandardShortcut) is
  destroyed after Windows ended Qt's D-Bus thread and waited for it
  forever: closed programs never exited, kept their D-Bus name, and System
  Settings did not open again.
* plasma-workspace `0034-windows-global-theme-settings.patch` - applying a
  global theme wrote the color scheme, icon, widget and Plasma style names
  to `kdedefaults\`, which nothing reads on Windows, and removed the user's
  own. They now go to `kdeglobals` / `plasmarc`. Themes applied before
  this have to be applied once more.
* `tools/plasma-common.cmd` copies the `.knsrc` files to
  `%LOCALAPPDATA%\knsrcfiles`, where `knshandler.exe` finds them.

Not possible here: KWin decorations, effects and scripts, window switchers,
cursors, splash/lock/login screens, GTK themes, and widget styles that need
a native plugin (Kvantum). Global themes can contain QML/JavaScript and
pull in widgets, so they can run code; Plasma styles, icons and color
schemes are data only.

## plasma-workspace (6.7.4) - 0032 no gap under maximized windows

* plasma-workspace `0032-windows-panel-reserve-drawn-strip.patch` -
  maximized windows left a line of wallpaper above the docked panel at
  125% scale: 0013 reserved thickness() * scale rounded up (43 px) while
  the panel is drawn in 42. Reserves from the native window to the drawn
  edge of the docked panel, rounded towards the panel. The other 2 px, in
  Windows Terminal and Chromium/Electron apps, came from the auto-hide
  taskbar (they end a maximized window early to leave room for revealing
  it): trayhost now answers ABM_GETSTATE / ABM_GETAUTOHIDEBAR(EX) as "no
  auto-hide taskbar" while Explorer's taskbar is hidden;
  `tools/taskbar-hider.ps1` marks its own question to get the real state.

## plasma-workspace (6.7.4) - 0035 panel stays on its edge

* plasma-workspace `0035-windows-panel-stays-on-edge.patch` - after a change
  of the panel height, the panel climbed up the screen in a loop. When the
  work area shrinks, Windows moves windows along, the panel included; 0032
  measured the moved window and reserved even more. The reserved strip is
  now computed from where Plasma wants the panel, and the panel is put back
  if Windows moved it.
