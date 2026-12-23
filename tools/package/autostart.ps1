# autostart.ps1 - start the installed Plasma at sign-in, or not.
#
#   powershell -ExecutionPolicy Bypass -File C:\PlasmaWin\tools\autostart.ps1 -Set Off
#   powershell -ExecutionPolicy Bypass -File C:\PlasmaWin\tools\autostart.ps1 -Set On
#
# Uses a task "KDE Plasma" for the current user in the Windows Task Scheduler,
# as PowerToys does. Windows runs it right after the sign-in, while programs in
# the Startup folder had to wait about 40 seconds. If the task is refused, a
# shortcut in the Startup folder is used instead. Neither needs admin rights.
#
# Dot-sourced by install.ps1 and uninstall.ps1 for the functions.
param([ValidateSet('', 'On', 'Off')][string]$Set = '')

$plasmaTask = 'KDE Plasma'
$plasmaStart = 'C:\PlasmaWin\bin\plasma-start.exe'
$plasmaStartupLink = Join-Path ([Environment]::GetFolderPath('Startup')) 'KDE Plasma.lnk'

function New-PlasmaShortcut([string]$File, [string]$Action, [string]$Description) {
    $s = (New-Object -ComObject WScript.Shell).CreateShortcut($File)
    $s.TargetPath = $plasmaStart
    $s.Arguments = $Action
    $s.WorkingDirectory = $env:USERPROFILE
    $s.IconLocation = 'C:\PlasmaWin\bin\plasmashell.exe,0'
    $s.Description = $Description
    $s.Save()
}

function Get-PlasmaTask { Get-ScheduledTask -TaskName $plasmaTask -TaskPath '\' -ErrorAction SilentlyContinue }

# A task that was disabled by hand counts as off.
function Test-PlasmaAutostart {
    $task = Get-PlasmaTask
    if ($task) { return $task.State -ne 'Disabled' }
    Test-Path -LiteralPath $plasmaStartupLink
}

function Disable-PlasmaAutostart {
    if (Get-PlasmaTask) { Unregister-ScheduledTask -TaskName $plasmaTask -TaskPath '\' -Confirm:$false }
    if (Test-Path -LiteralPath $plasmaStartupLink) { Remove-Item -LiteralPath $plasmaStartupLink }
}

# Returns 'task' or 'shortcut', whichever is used.
function Enable-PlasmaAutostart {
    $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    # Without these settings a task does not start on battery, is ended after
    # three days and runs at a lower priority (7 instead of 4).
    $xml = @"
<?xml version="1.0" encoding="UTF-16"?>
<Task version="1.2" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">
  <RegistrationInfo>
    <Description>Starts the KDE Plasma desktop from C:\PlasmaWin at sign-in.</Description>
  </RegistrationInfo>
  <Triggers>
    <LogonTrigger>
      <Enabled>true</Enabled>
      <UserId>$sid</UserId>
    </LogonTrigger>
  </Triggers>
  <Principals>
    <Principal id="Author">
      <UserId>$sid</UserId>
      <LogonType>InteractiveToken</LogonType>
      <RunLevel>LeastPrivilege</RunLevel>
    </Principal>
  </Principals>
  <Settings>
    <MultipleInstancesPolicy>IgnoreNew</MultipleInstancesPolicy>
    <DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries>
    <StopIfGoingOnBatteries>false</StopIfGoingOnBatteries>
    <ExecutionTimeLimit>PT0S</ExecutionTimeLimit>
    <Priority>4</Priority>
  </Settings>
  <Actions Context="Author">
    <Exec>
      <Command>$plasmaStart</Command>
      <Arguments>Start</Arguments>
    </Exec>
  </Actions>
</Task>
"@
    try {
        [void](Register-ScheduledTask -TaskName $plasmaTask -TaskPath '\' -Xml $xml -Force -ErrorAction Stop)
    } catch {
        Write-Host "Windows refused the sign-in task ($($_.Exception.Message.Trim())). Using the Startup folder, which starts later."
        New-PlasmaShortcut $plasmaStartupLink 'Start' 'Start the KDE Plasma desktop at sign-in'
        return 'shortcut'
    }
    if (Test-Path -LiteralPath $plasmaStartupLink) { Remove-Item -LiteralPath $plasmaStartupLink }
    'task'
}

if ($Set -eq 'On') { "Plasma starts at sign-in ($(Enable-PlasmaAutostart))." }
if ($Set -eq 'Off') { Disable-PlasmaAutostart; 'Plasma no longer starts at sign-in.' }
