# Installs, opens a settings file the way a double-click does, then uninstalls.
param([Parameter(Mandatory = $true)][string]$Setup)
$ErrorActionPreference = 'Stop'
$app = Join-Path $env:RUNNER_TEMP 'CeleauCloud'
$quiet = '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART'
$classes = 'HKCU:\Software\Classes'

function Run([string]$file, [string[]]$arguments, [string]$what) {
  $p = Start-Process -FilePath $file -ArgumentList $arguments -PassThru
  if (-not $p.WaitForExit(180000)) { $p.Kill(); throw "$what does not end" }
  if ($p.ExitCode -ne 0) { throw "$what failed with exit code $($p.ExitCode)" }
}

Run $Setup ($quiet + "/DIR=$app") 'installation'
$exe = Join-Path $app 'celeau_cloud.exe'
$type = (Get-Item "$classes\.celeaucloud").GetValue('')
$icon = (Get-Item "$classes\$type\DefaultIcon").GetValue('')
$command = (Get-Item "$classes\$type\shell\open\command").GetValue('')
if ($icon -ne "$exe,0") { throw "icon of the settings files: $icon" }
if ($command -ne "`"$exe`" `"%1`"") { throw "opens the settings files with: $command" }

# Not a real one: what counts is which program Windows opens, and that it stays.
$file = Join-Path $env:RUNNER_TEMP 'family profile.celeaucloud'
Set-Content $file 'not a settings file'
Invoke-Item $file
$opened = $null
for ($i = 0; -not $opened -and $i -lt 30; $i++) {
  Start-Sleep 1
  $opened = Get-Process celeau_cloud -ErrorAction SilentlyContinue | Where-Object MainWindowTitle
}
if (-not $opened) { throw 'a double-click does not open the app' }
Start-Sleep 10
$opened.Refresh()
if ($opened.HasExited) { throw 'the app closed on a file that is not a settings file' }
"opened: $($opened.MainWindowTitle)"

# A second one says that the app is open, instead of running beside it.
Invoke-Item $file
Start-Sleep 5
$both = @(Get-Process celeau_cloud)
if ($both.Count -ne 2) { throw "$($both.Count) processes, one app and one message expected" }
$both | Stop-Process -Force
$both | Wait-Process -Timeout 30 -ErrorAction SilentlyContinue

Run (Join-Path $app 'unins000.exe') $quiet 'removal'
Start-Sleep 5
foreach ($key in "$classes\.celeaucloud", "$classes\$type") { if (Test-Path $key) { throw "left in the registry: $key" } }
'installer: association, icon, opening and removal OK'
