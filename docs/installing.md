# Installing without the build environment

`tools/package/make-package.py` collects the finished files from a Craft build
into a package that installs for one user, without admin rights. The PC it is
installed on needs no Craft, Visual Studio or Python.

## Make the package

```powershell
C:\CraftRoot\bin\python.exe tools\package\make-package.py
```

The result is in `C:\CraftRoot\package\PlasmaWin-<version>\`, plus a zip of the
same folder. `--no-zip` skips the zip, `--languages hu,en` picks the
translations (default: Windows display language and English), `--dry-run` only
reports. The build is not changed.

Only programs Plasma uses, its plugins and QML modules, and the DLLs these
import are packed. If something is missing at run time, add it to `OPTIONAL`
or `EXTRA_DLLS` in the script. `--dry-run` lists the DLLs that were left out.

## Install, update, uninstall

* **Install:** run `Install.cmd` from the package folder. It copies Plasma to
  `C:\PlasmaWin`, adds *Start Plasma* and *Stop Plasma* to the Start menu,
  starts Plasma at sign-in and adds an entry to Settings > Apps. Explorer stays
  the Windows shell.
* **Update:** make a new package and run its `Install.cmd`. The files are
  replaced as a whole. Settings stay, and if a step before the switch fails,
  so does the old version.
* **Start at sign-in:** a task named *KDE Plasma* in the Windows Task Scheduler,
  because Windows runs the Startup folder only after about 40 seconds. Turn it
  off or on with `C:\PlasmaWin\tools\autostart.ps1 -Set Off` (or `On`).
* **Uninstall:** Settings > Apps > Installed apps. This also brings the Windows
  taskbar and its auto-hide setting back, and asks before deleting personal
  settings.

`C:\PlasmaWin\tools\check-install.ps1` checks a running installed copy, above
all that it loads nothing from `C:\CraftRoot`.

## Good to know

* **The folder is fixed.** Some KDE libraries contain the build folder as an
  absolute path. The packaging script replaces `C:\CraftRoot` in them with
  `C:\PlasmaWin`, which has the same length. Your build folder must therefore
  have a path of that length too. The folder is not below the user profile
  because D-Bus and the menu file have trouble with accented user names.
* **The build and the installed copy share settings** (in `%LOCALAPPDATA%`)
  and the D-Bus port, so only one runs at a time. Starting one while the
  other's desktop runs is refused; left-over background programs of the other
  one are stopped.
* **The programs are not signed**, and global shortcuts use a keyboard hook.
  If security software blocks something, `session.log` shows how far it got.
* **Do not pass the package on as it is.** Craft's FFmpeg is built with
  `--enable-nonfree`, which does not allow redistribution.
* **Logs:** `%LOCALAPPDATA%\plasma-win-session\session.log` and
  `%TEMP%\plasmashell-debug.log`.
