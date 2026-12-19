# Open Hyper AI v2 - installer for Windows (Windows PowerShell 5.1 or PowerShell 7+)
#
#   powershell -ExecutionPolicy Bypass -File oha-v2.ps1 install [-Copy]
#   powershell -ExecutionPolicy Bypass -File oha-v2.ps1 sync
#   powershell -ExecutionPolicy Bypass -File oha-v2.ps1 uninstall
#   powershell -ExecutionPolicy Bypass -File oha-v2.ps1 status
#   optional: -Dota "D:\SteamLibrary\steamapps\common\dota 2 beta"
#
# Or just double-click install-oha-v2.bat / uninstall-oha-v2.bat.
#
# * The current vscripts\bots (e.g. the workshop OHA link made by quick-install-oha.bat) is MOVED to
#   vscripts\bots.oha-v2-backup. Nothing is deleted and the workshop item itself is not touched.
# * vscripts\bots becomes a directory junction to this repo's bots folder (junctions need no admin).
#   -Copy copies the files instead (needed if the repo is on a network drive). Run 'sync' after edits.
# * In the lobby pick "Local Dev Script". FretBots: sv_cheats 1; script_reload_code bots/fretbots
# * uninstall removes v2 and restores the backup.

param(
    [Parameter(Position = 0)][ValidateSet('install', 'uninstall', 'status', 'sync')][string]$Command = 'status',
    [string]$Dota = $env:DOTA_PATH,
    [switch]$Copy
)

$ErrorActionPreference = 'Stop'
$OnWindows = ($PSVersionTable.PSEdition -eq 'Desktop') -or $IsWindows
$RepoDir = Split-Path -Parent $PSScriptRoot
$V2Bots = Join-Path $RepoDir 'bots'
$BackupName = 'bots.oha-v2-backup'
$StateName = '.oha-v2-install'
$CopyMarker = '.oha-v2-copy'

function Find-Dota {
    if ($Dota) {
        if (-not (Test-Path -LiteralPath (Join-Path $Dota 'game\dota'))) { throw "'$Dota' does not look like a 'dota 2 beta' folder (no game\dota inside)" }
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
    if (${env:ProgramFiles(x86)}) { $roots += (Join-Path ${env:ProgramFiles(x86)} 'Steam') }
    if ($env:ProgramFiles) { $roots += (Join-Path $env:ProgramFiles 'Steam') }
    $roots += 'C:\Steam'
    $libs = @()
    foreach ($r in ($roots | Select-Object -Unique)) {
        if (-not (Test-Path -LiteralPath (Join-Path $r 'steamapps'))) { continue }
        $libs += $r
        $vdf = Join-Path $r 'steamapps\libraryfolders.vdf'
        if (Test-Path -LiteralPath $vdf) {
            foreach ($line in Get-Content -LiteralPath $vdf) {
                if ($line -match '^\s*"path"\s*"(.+)"\s*$') { $libs += ($Matches[1] -replace '\\\\', '\') }
            }
        }
    }
    foreach ($l in ($libs | Select-Object -Unique)) {
        $d = Join-Path $l 'steamapps\common\dota 2 beta'
        if (Test-Path -LiteralPath (Join-Path $d 'game\dota')) { return $d }
    }
    throw 'Dota 2 not found. Pass -Dota "<...>\steamapps\common\dota 2 beta"'
}

# True if anything (folder, file, junction, symlink - even a broken one) exists at $path.
# Test-Path returns $false for broken links, which is why it is not used here.
function Test-Exists($path) {
    try { [void][System.IO.File]::GetAttributes($path); return $true } catch { return $false }
}

function Test-IsLink($path) {
    if (-not (Test-Exists $path)) { return $false }
    return (([System.IO.File]::GetAttributes($path) -band [System.IO.FileAttributes]::ReparsePoint) -ne 0)
}

function Get-LinkTarget($path) {
    if (-not (Test-IsLink $path)) { return $null }
    $item = Get-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
    if ($null -eq $item) { return '?' }
    $t = [string]($item.Target | Select-Object -First 1)
    # Windows PowerShell may report junction targets with a \??\ or \\?\ prefix
    return ($t -replace '^\\\\\?\\', '' -replace '^\\\?\?\\', '')
}

function Get-FullDir($path) {
    try { return [System.IO.Path]::GetFullPath((Resolve-Path -LiteralPath $path -ErrorAction Stop).ProviderPath).TrimEnd('\', '/') }
    catch { return $null }
}

$DotaDir = Find-Dota
$VScripts = Join-Path $DotaDir 'game\dota\scripts\vscripts'
if (-not $OnWindows) { $VScripts = $VScripts -replace '\\', '/' }
$Target = Join-Path $VScripts 'bots'
$Backup = Join-Path $VScripts $BackupName
$State = Join-Path $VScripts $StateName

function Test-OurLink {
    if (-not (Test-IsLink $Target)) { return $false }
    $t = Get-LinkTarget $Target
    if (-not $t -or $t -eq '?') { return $false }
    if (-not [System.IO.Path]::IsPathRooted($t)) { $t = Join-Path $VScripts $t }
    $a = Get-FullDir $t
    $b = Get-FullDir $V2Bots
    return ($a -and $b -and ($a -ieq $b))
}

function Test-OurCopy {
    return ((Test-Exists $Target) -and -not (Test-IsLink $Target) -and (Test-Path -LiteralPath (Join-Path $Target $CopyMarker)))
}

function Describe-Target {
    if (Test-OurLink) { return "-> $(Get-LinkTarget $Target)   (OHA v2 installed, link)" }
    if (Test-OurCopy) { return "folder   (OHA v2 installed, copy of $(Get-Content -LiteralPath (Join-Path $Target $CopyMarker)))" }
    if (Test-IsLink $Target) {
        if ([System.IO.Directory]::Exists($Target)) { return "-> $(Get-LinkTarget $Target)   (some other link)" }
        return "-> $(Get-LinkTarget $Target)   (BROKEN link)"
    }
    if (Test-Exists $Target) { return 'folder   (not v2)' }
    return '(none)'
}

function Remove-Link($path) {
    # Removes a junction/symlink itself, never the folder it points to
    if (-not (Test-IsLink $path)) { throw "$path is not a link" }
    if ($OnWindows) { [System.IO.Directory]::Delete($path, $false) }
    else { [System.IO.File]::Delete($path) }
}

function New-V2Link {
    if ($OnWindows) {
        try {
            New-Item -ItemType Junction -Path $Target -Target $V2Bots | Out-Null
        } catch {
            throw "Could not create a junction to $V2Bots ($($_.Exception.Message)). Junctions need a local NTFS drive - use 'install -Copy' instead."
        }
    } else {
        New-Item -ItemType SymbolicLink -Path $Target -Target $V2Bots | Out-Null
    }
}

function Copy-V2 {
    New-Item -ItemType Directory -Force -Path $Target | Out-Null
    Copy-Item -Path (Join-Path $V2Bots '*') -Destination $Target -Recurse -Force
    Set-Content -LiteralPath (Join-Path $Target $CopyMarker) -Value $V2Bots
}

function Move-Entry($from, $toName) {
    # Rename-Item on a junction/symlink renames the link itself; the folder it points to stays untouched
    Rename-Item -LiteralPath $from -NewName $toName
}

switch ($Command) {
    'status' {
        Write-Host "Dota 2:    $DotaDir"
        Write-Host "vscripts:  $VScripts"
        Write-Host "v2 repo:   $V2Bots"
        Write-Host "bots:      $(Describe-Target)"
        if (Test-Exists $Backup) { Write-Host "backup:    $Backup" }
        if (Test-Path -LiteralPath $State) { Get-Content -LiteralPath $State | ForEach-Object { Write-Host "           $_" } }
    }
    'install' {
        if (-not (Test-Path -LiteralPath (Join-Path $V2Bots 'bot_generic.lua'))) { throw "v2 bots folder not found at $V2Bots" }
        New-Item -ItemType Directory -Force -Path $VScripts | Out-Null
        $mode = if ($Copy) { 'copy' } else { 'link' }
        Write-Host "Installing Open Hyper AI v2 ($mode)"
        Write-Host "  Dota 2:  $DotaDir"
        Write-Host "  v2 bots: $V2Bots"
        if ((Test-OurLink) -or (Test-OurCopy)) {
            Write-Host "  Already installed: bots is $(Describe-Target)"
            Write-Host '  Run uninstall first to switch between link and copy mode (or sync to refresh a copy).'
            break
        }

        $previous = 'none'
        if (Test-Exists $Target) {
            if (Test-Exists $Backup) {
                throw "Both vscripts\bots and $BackupName exist, and bots is not v2. Something replaced v2 after it was installed (e.g. the workshop quick-install script). Check both folders, then delete or rename one of them manually."
            }
            if (Test-IsLink $Target) { $previous = "link:$(Get-LinkTarget $Target)" } else { $previous = 'folder' }
            try { Move-Entry $Target $BackupName }
            catch { throw "Could not move the existing bots folder (is Dota 2 running? close it and retry): $($_.Exception.Message)" }
            Write-Host "  Backed up existing bots ($previous) -> $BackupName"
        } elseif (Test-Exists $Backup) {
            Write-Host "  No bots folder present, keeping the existing $BackupName for uninstall."
            $previous = '(kept earlier backup)'
        }

        try {
            if ($Copy) { Copy-V2 } else { New-V2Link }
        } catch {
            # roll back: anything at $Target now was created by us (the old one was moved to the backup)
            $err = $_
            if (Test-IsLink $Target) { Remove-Link $Target }
            elseif (Test-Exists $Target) { Remove-Item -LiteralPath $Target -Recurse -Force }
            if ((Test-Exists $Backup) -and $previous -ne '(kept earlier backup)' -and $previous -ne 'none') { Move-Entry $Backup 'bots' }
            throw $err
        }
        @("installed=$((Get-Date).ToUniversalTime().ToString('s'))Z", "mode=$mode", "v2_bots=$V2Bots", "previous=$previous") | Set-Content -LiteralPath $State
        Write-Host ''
        Write-Host '============================================'
        Write-Host '  OHA v2 installed'
        Write-Host '============================================'
        Write-Host '  Lobby: Custom Lobby, Server Location = Local Host,'
        Write-Host "         bot script for both teams = 'Local Dev Script'."
        Write-Host '  Bots are named *.OHA2.  FretBots: sv_cheats 1; script_reload_code bots/fretbots'
        if ($Copy) { Write-Host '  After editing the repo run: oha-v2.ps1 sync' }
        Write-Host '  Uninstall / restore the old script: uninstall-oha-v2.bat'
    }
    'sync' {
        if (Test-OurLink) { Write-Host '  Link install - nothing to sync, the game reads the repo directly.'; break }
        if (-not (Test-OurCopy)) { throw "vscripts\bots is not a v2 copy install ($(Describe-Target))" }
        Remove-Item -LiteralPath $Target -Recurse -Force
        Copy-V2
        Write-Host "  Copied $V2Bots -> $Target"
    }
    'uninstall' {
        Write-Host 'Uninstalling Open Hyper AI v2'
        if (Test-OurLink) {
            Remove-Link $Target
            Write-Host '  Removed bots -> v2 link'
        } elseif (Test-OurCopy) {
            Remove-Item -LiteralPath $Target -Recurse -Force
            Write-Host '  Removed v2 copy'
        } elseif (Test-Exists $Target) {
            $msg = "vscripts\bots is not v2: $(Describe-Target)."
            if (Test-Exists $Backup) { $msg += " Something replaced v2 after it was installed (e.g. the workshop quick-install script). Nothing was changed; your pre-v2 backup is still at $Backup" }
            throw $msg
        } else { Write-Host '  No bots folder present.' }

        if (Test-Exists $Backup) {
            Move-Entry $Backup 'bots'
            Write-Host "  Restored previous bots from $BackupName"
        } else { Write-Host '  No backup to restore (there was no bots folder before v2).' }
        if (Test-Path -LiteralPath $State) { Remove-Item -LiteralPath $State -Force }
        Write-Host 'Done. The original script is active again.'
    }
}
