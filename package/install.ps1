# Installs the prominence overlay and prominence-chan (the bot it needs) from this bundle (Windows).
#   install.cmd  /  powershell -ExecutionPolicy Bypass -File install.ps1 [-NoStart]
# $env:PROMINENCE_DIR puts the bot somewhere other than %USERPROFILE%\prominence-chan; an existing copy is left alone.
param([switch]$NoStart)
$ErrorActionPreference = "Stop"
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$bot = if ($env:PROMINENCE_DIR) { $env:PROMINENCE_DIR } else { Join-Path $env:USERPROFILE "prominence-chan" }

if (Test-Path (Join-Path $bot "bot.py")) {
    Write-Host "prominence-chan is already in $bot, leaving it as it is"
} else {
    New-Item -ItemType Directory -Force -Path $bot | Out-Null
    Copy-Item -Recurse -Force (Join-Path $here "prominence-chan\*") $bot
    Write-Host "prominence-chan -> $bot"
}

$setup = Get-ChildItem (Join-Path $here "overlay") -Filter "*-setup.exe" | Select-Object -First 1
if (-not $setup) { throw "no overlay installer in $here\overlay" }
Write-Host "installing the overlay ($($setup.Name))..."
$p = Start-Process $setup.FullName -ArgumentList "/S" -Wait -PassThru
if ($p.ExitCode -ne 0) { throw "the overlay installer failed ($($p.ExitCode))" }
$exe = Get-ChildItem -Path (Join-Path $env:LOCALAPPDATA "Prominence Overlay"),
    (Join-Path $env:LOCALAPPDATA "Programs\Prominence Overlay") -Filter "prominence-overlay.exe" `
    -ErrorAction SilentlyContinue | Select-Object -First 1 -ExpandProperty FullName
if (-not $exe) { throw "can't find the installed overlay under $env:LOCALAPPDATA" }
Write-Host "overlay -> $exe"
if (-not $NoStart) { Start-Process $exe }

Write-Host ""
Write-Host "next: the bot runs on macOS or Linux; on Windows that means WSL2. Copy $bot into WSL (or clone it there),"
Write-Host "follow its SETUP.md and start it; it writes its endpoint file to Windows too, so the overlay connects."
Write-Host "Or run the bot on another computer and pair the overlay with it (remote mode in the overlay's README)."
