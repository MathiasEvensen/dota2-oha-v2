# Open Hyper AI v2 - installer for Windows (Windows PowerShell 5.1 or PowerShell 7+)
#
#   powershell -ExecutionPolicy Bypass -File oha-v2.ps1 install [-Copy]
#   powershell -ExecutionPolicy Bypass -File oha-v2.ps1 sync
#   powershell -ExecutionPolicy Bypass -File oha-v2.ps1 uninstall
#   powershell -ExecutionPolicy Bypass -File oha-v2.ps1 status      (also checks GitHub for updates)
#   powershell -ExecutionPolicy Bypass -File oha-v2.ps1 check       (only the GitHub update check)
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
    [Parameter(Position = 0)][ValidateSet('install', 'uninstall', 'status', 'sync', 'check')][string]$Command = 'status',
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
$GitHubRepo = 'MathiasEvensen/dota2-oha-v2'
$GitHubBranch = 'main'
$BuildRel = 'funclib/systems/build.lua'   # relative to bots\
# overridable for tests
$GitHubGitUrl = if ($env:OHA_GITHUB_GIT_URL) { $env:OHA_GITHUB_GIT_URL } else { "https://github.com/$GitHubRepo.git" }
$GitHubRawUrl = if ($env:OHA_GITHUB_RAW_URL) { $env:OHA_GITHUB_RAW_URL } else { "https://raw.githubusercontent.com/$GitHubRepo/$GitHubBranch/bots/$BuildRel" }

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

if ($Command -eq 'check') {
    # check works without Dota, it only reads the repo
    try { $DotaDir = Find-Dota } catch { $DotaDir = $null }
} else { $DotaDir = Find-Dota }
if (-not $DotaDir) { $DotaDir = '' }
# (placeholder path when 'check' runs without Dota; every use of it is guarded by $DotaDir)
$VScripts = Join-Path $(if ($DotaDir) { $DotaDir } else { $RepoDir }) 'game\dota\scripts\vscripts'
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

# build number / date out of a build.lua text
function Read-Build([string]$text) {
    if ($text -match '(?m)^\s*build\s*=\s*(\d+)') { return [int]$Matches[1] } else { return $null }
}
function Read-BuildDate([string]$text) {
    if ($text -match "(?m)^\s*date\s*=\s*'([^']*)'") { return $Matches[1] } else { return '?' }
}

function Invoke-UpdateCheck {
    $localText = ''
    $p = Join-Path $V2Bots $BuildRel
    if (Test-Path -LiteralPath $p) { $localText = [System.IO.File]::ReadAllText($p) }
    $lb = Read-Build $localText
    $ld = Read-BuildDate $localText
    Write-Host "v2 build:  $(if ($null -ne $lb) { $lb } else { '?' }) ($ld)"
    if ($DotaDir -and (Test-OurCopy)) {
        $cp = Join-Path $Target $BuildRel
        $cb = if (Test-Path -LiteralPath $cp) { Read-Build ([System.IO.File]::ReadAllText($cp)) } else { $null }
        if ($cb -ne $lb) { Write-Warning "the installed copy is build $cb but the repo is build $lb - run: oha-v2.ps1 sync" }
    }

    # preferred: fetch into the clone, so we can list the exact commits that are missing
    $remote = $null; $commits = @(); $gitOk = $false
    $git = Get-Command git -ErrorAction SilentlyContinue
    if ($git -and (Test-Path -LiteralPath (Join-Path $RepoDir '.git'))) {
        $prev = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
        try {
            & git -C $RepoDir fetch --quiet $GitHubGitUrl $GitHubBranch 2>$null
            if ($LASTEXITCODE -eq 0) {
                $gitOk = $true
                $remote = (& git -C $RepoDir show "FETCH_HEAD:bots/$BuildRel" 2>$null) -join "`n"
                $commits = @(& git -C $RepoDir log --no-merges --format='  %h %s' -n 20 HEAD..FETCH_HEAD -- bots install 2>$null)
            }
        } catch { } finally { $ErrorActionPreference = $prev }
    }
    # fallback (zip download / no git): just the build file
    if (-not $gitOk) {
        try {
            [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
            $remote = (Invoke-WebRequest -Uri $GitHubRawUrl -UseBasicParsing -TimeoutSec 15).Content
        } catch { $remote = $null }
    }
    $rb = Read-Build $remote
    $rd = Read-BuildDate $remote
    if ($null -eq $rb) {
        if ($gitOk) { Write-Warning "GitHub ($GitHubRepo, $GitHubBranch) has no build stamp yet - nothing to compare." }
        else { Write-Warning "could not reach GitHub ($GitHubRepo) - offline? Skipping the update check." }
        return
    }
    Write-Host "GitHub:    build $rb ($rd)   https://github.com/$GitHubRepo"

    $newer = ($null -eq $lb) -or ($rb -gt $lb)
    if ($newer) {
        Write-Host ''
        Write-Host "  UPDATE AVAILABLE: build $rb ($rd), you have build $lb ($ld)" -ForegroundColor Yellow
        if ($commits.Count -gt 0) { Write-Host '  New commits:'; $commits | ForEach-Object { Write-Host $_ } }
    } else {
        if ($rb -lt $lb) { Write-Host "  Your build is newer than GitHub's (unpushed changes?)." }
        else { Write-Host '  Bot scripts are up to date.' }
        if ($commits.Count -gt 0) { Write-Host "  Newer commits on GitHub that you don't have:"; $commits | ForEach-Object { Write-Host $_ } }
    }
    if ($gitOk -and $commits.Count -gt 0) {
        Write-Host "  To update:  git -C `"$RepoDir`" pull"
        if ($DotaDir -and (Test-OurCopy)) { Write-Host '              oha-v2.ps1 sync' }
    } elseif ($newer) {
        Write-Host "  To update:  download https://github.com/$GitHubRepo and replace this folder ($RepoDir)"
    }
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
        if (-not $env:OHA_NO_UPDATE_CHECK) { Write-Host ''; Invoke-UpdateCheck }
    }
    'check' { Invoke-UpdateCheck }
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
