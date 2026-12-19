# Open Hyper AI v2 - installer for Windows (PowerShell 5+)
#
#   powershell -ExecutionPolicy Bypass -File oha-v2.ps1 install
#   powershell -ExecutionPolicy Bypass -File oha-v2.ps1 uninstall
#   powershell -ExecutionPolicy Bypass -File oha-v2.ps1 status
#   optional: -Dota "D:\SteamLibrary\steamapps\common\dota 2 beta"
#
# Or just double-click install-oha-v2.bat / uninstall-oha-v2.bat.
#
# * The current vscripts\bots (e.g. the workshop OHA link made by quick-install-oha.bat) is MOVED to
#   vscripts\bots.oha-v2-backup. Nothing is deleted and the workshop item itself is not touched.
# * vscripts\bots becomes a directory junction to this repo's bots folder (junctions need no admin).
# * In the lobby pick "Local Dev Script". FretBots: sv_cheats 1; script_reload_code bots/fretbots
# * uninstall removes the junction and restores the backup.

param(
    [Parameter(Position = 0)][ValidateSet('install', 'uninstall', 'status')][string]$Command = 'status',
    [string]$Dota = $env:DOTA_PATH
)

$ErrorActionPreference = 'Stop'
$RepoDir = Split-Path -Parent $PSScriptRoot
$V2Bots = Join-Path $RepoDir 'bots'
$BackupName = 'bots.oha-v2-backup'
$StateName = '.oha-v2-install'

function Find-Dota {
    if ($Dota) {
        if (-not (Test-Path (Join-Path $Dota 'game\dota'))) { throw "'$Dota' does not look like a 'dota 2 beta' folder" }
        return $Dota
    }
    $roots = @()
    foreach ($key in 'HKCU:\Software\Valve\Steam', 'HKLM:\SOFTWARE\WOW6432Node\Valve\Steam', 'HKLM:\SOFTWARE\Valve\Steam') {
        try {
            $p = Get-ItemProperty -Path $key -ErrorAction Stop
            if ($p.SteamPath) { $roots += ($p.SteamPath -replace '/', '\') }
            if ($p.InstallPath) { $roots += $p.InstallPath }
        } catch { }
    }
    $roots += "${env:ProgramFiles(x86)}\Steam", "$env:ProgramFiles\Steam", 'C:\Steam'
    $libs = @()
    foreach ($r in ($roots | Select-Object -Unique)) {
        if (-not (Test-Path (Join-Path $r 'steamapps'))) { continue }
        $libs += $r
        $vdf = Join-Path $r 'steamapps\libraryfolders.vdf'
        if (Test-Path $vdf) {
            foreach ($line in Get-Content $vdf) {
                if ($line -match '^\s*"path"\s*"(.+)"\s*$') { $libs += ($Matches[1] -replace '\\\\', '\') }
            }
        }
    }
    foreach ($l in ($libs | Select-Object -Unique)) {
        $d = Join-Path $l 'steamapps\common\dota 2 beta'
        if (Test-Path (Join-Path $d 'game\dota')) { return $d }
    }
    throw 'Dota 2 not found. Pass -Dota "<...>\steamapps\common\dota 2 beta"'
}

function Get-LinkTarget($path) {
    $item = Get-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
    if ($null -eq $item) { return $null }
    if ($item.LinkType) { return [string]($item.Target | Select-Object -First 1) }
    return $null
}

$DotaDir = Find-Dota
$VScripts = Join-Path $DotaDir 'game\dota\scripts\vscripts'
$Target = Join-Path $VScripts 'bots'
$Backup = Join-Path $VScripts $BackupName
$State = Join-Path $VScripts $StateName

function Test-OurLink {
    $t = Get-LinkTarget $Target
    if (-not $t) { return $false }
    try { return ((Resolve-Path -LiteralPath $t).Path.TrimEnd('\') -ieq (Resolve-Path -LiteralPath $V2Bots).Path.TrimEnd('\')) }
    catch { return $false }
}

function Remove-Link($path) {
    # Removes a junction/symlink without touching the folder it points to
    $item = Get-Item -LiteralPath $path -Force
    if (-not $item.LinkType) { throw "$path is not a link" }
    [System.IO.Directory]::Delete($path, $false)
}

switch ($Command) {
    'status' {
        Write-Host "Dota 2:    $DotaDir"
        Write-Host "vscripts:  $VScripts"
        if (Test-OurLink) { Write-Host "bots:      -> $(Get-LinkTarget $Target)   (OHA v2 INSTALLED)" }
        elseif (Get-LinkTarget $Target) { Write-Host "bots:      -> $(Get-LinkTarget $Target)   (some other link)" }
        elseif (Test-Path $Target) { Write-Host 'bots:      folder (not v2)' }
        else { Write-Host 'bots:      (none)' }
        if (Test-Path $Backup) { Write-Host "backup:    $Backup" }
        if (Test-Path $State) { Get-Content $State | ForEach-Object { Write-Host "           $_" } }
    }
    'install' {
        if (-not (Test-Path (Join-Path $V2Bots 'bot_generic.lua'))) { throw "v2 bots folder not found at $V2Bots" }
        New-Item -ItemType Directory -Force -Path $VScripts | Out-Null
        Write-Host 'Installing Open Hyper AI v2'
        Write-Host "  Dota 2:  $DotaDir"
        Write-Host "  v2 bots: $V2Bots"
        if (Test-OurLink) { Write-Host '  Already installed (bots -> v2). Nothing to do.'; break }

        $previous = 'none'
        if (Test-Path -LiteralPath $Target) {
            if (Test-Path -LiteralPath $Backup) { throw "$Backup already exists. Run uninstall first or move it away manually." }
            $lt = Get-LinkTarget $Target
            if ($lt) { $previous = "link:$lt" } else { $previous = 'folder' }
            # Renaming a junction/symlink renames the link itself, the workshop folder stays untouched
            Rename-Item -LiteralPath $Target -NewName $BackupName
            Write-Host "  Backed up existing bots ($previous) -> $BackupName"
        }

        New-Item -ItemType Junction -Path $Target -Target $V2Bots | Out-Null
        @("installed=$((Get-Date).ToUniversalTime().ToString('s'))Z", "v2_bots=$V2Bots", "previous=$previous") | Set-Content -Path $State
        Write-Host ''
        Write-Host '============================================'
        Write-Host '  OHA v2 installed'
        Write-Host '============================================'
        Write-Host "  Lobby: Custom Lobby, Server Location = Local Host,"
        Write-Host "         bot script for both teams = 'Local Dev Script'."
        Write-Host '  Bots are named *.OHA.  FretBots: sv_cheats 1; script_reload_code bots/fretbots'
        Write-Host '  Uninstall / restore the old script: uninstall-oha-v2.bat'
    }
    'uninstall' {
        Write-Host 'Uninstalling Open Hyper AI v2'
        if (Get-LinkTarget $Target) {
            if (Test-OurLink) { Remove-Link $Target; Write-Host '  Removed bots -> v2 junction' }
            else { throw "vscripts\bots links to something else ($(Get-LinkTarget $Target)); leaving it alone." }
        } elseif (Test-Path -LiteralPath $Target) {
            throw 'vscripts\bots is a real folder, not the v2 link; leaving it alone.'
        } else { Write-Host '  No bots link present.' }

        if (Test-Path -LiteralPath $Backup) {
            Rename-Item -LiteralPath $Backup -NewName 'bots'
            Write-Host "  Restored previous bots from $BackupName"
        } else { Write-Host '  No backup to restore (there was no bots folder before v2).' }
        if (Test-Path $State) { Remove-Item $State -Force }
        Write-Host 'Done. The original script is active again.'
    }
}
