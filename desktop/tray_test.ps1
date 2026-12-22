# Starts the real tray app on throwaway folders and checks it backs up and stays running.
param([string]$exe)
$ErrorActionPreference = 'Stop'
$T = Join-Path $env:TEMP "tabsaver-tray-test"
Remove-Item $T -Recurse -Force -ErrorAction SilentlyContinue
$env:TABSAVER_SOURCE = "$T\profile\Default\Sessions"; $env:TABSAVER_BACKUPS = "$T\Backups"
$env:TABSAVER_CONFIG = "$T\config"; $env:TABSAVER_LOGIN_NAME = "TabSaver3000Test"
New-Item -ItemType Directory $env:TABSAVER_SOURCE | Out-Null
'one' | Set-Content "$env:TABSAVER_SOURCE\Session_1"
$run = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
$app = Start-Process $exe -PassThru
try {
  Start-Sleep 4
  if ($app.HasExited) { throw "the app stopped with code $($app.ExitCode)" }
  if ((Get-ChildItem $env:TABSAVER_BACKUPS).Count -ne 1) { throw "no automatic first backup" }
  if ((Get-ItemProperty $run).TabSaver3000Test -ne "`"$exe`"") { throw "not set to open at login" }
  $second = Start-Process $exe -PassThru
  if (-not $second.WaitForExit(5000)) { $second.Kill(); throw "a second copy kept running" }
  "tray app ok"
} finally {
  if (-not $app.HasExited) { $app.Kill() }
  Remove-ItemProperty $run TabSaver3000Test -ErrorAction SilentlyContinue
}
