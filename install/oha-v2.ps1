# Open Hyper AI v2 - installer for Windows (Windows PowerShell 5.1 or PowerShell 7+)
#
#   powershell -ExecutionPolicy Bypass -File oha-v2.ps1 install [-Copy] [-NoUpdate]
#   powershell -ExecutionPolicy Bypass -File oha-v2.ps1 update      (latest version from GitHub, re-syncs a -Copy install)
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
# * install and update first get the latest version from GitHub (-NoUpdate or OHA_NO_UPDATE=1 to skip):
#   - git clone: fast-forward to GitHub's main. Edits in bots\customize are kept (stashed around the update).
#     Other local changes, another branch or commits that are not on GitHub: nothing is touched.
#   - zip download: GitHub's latest zip replaces the folders. Customize files you edited are kept; the new
#     version of such a file is saved next to it as <name>.new. The .bat files are not replaced while running.
#   - offline: installs what is here.

param(
    [Parameter(Position = 0)][ValidateSet('install', 'uninstall', 'status', 'sync', 'check', 'update')][string]$Command = 'status',
    [string]$Dota = $env:DOTA_PATH,
    [switch]$Copy,
    [switch]$NoUpdate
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
$GitHubZipUrl = if ($env:OHA_GITHUB_ZIP_URL) { $env:OHA_GITHUB_ZIP_URL } else { "https://github.com/$GitHubRepo/archive/refs/heads/$GitHubBranch.zip" }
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

if ($Command -eq 'check' -or $Command -eq 'update') {
    # check / update work without Dota, they only touch the repo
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
    if (($gitOk -and $commits.Count -gt 0) -or $newer) {
        Write-Host '  To update:  oha-v2.ps1 update   (or run install-oha-v2.bat again)'
    }
}

function Sync-Copy {
    Remove-Item -LiteralPath $Target -Recurse -Force
    Copy-V2
    Write-Host "  Copied $V2Bots -> $Target"
}

# ---------------------------------------------------------------------------------------------------
# Getting the latest version from GitHub. Never fatal: if anything goes wrong the files that are here
# stay as they are and install carries on with them. Each function returns $true if it changed files.
# ---------------------------------------------------------------------------------------------------
function Read-LocalBuild {
    $p = Join-Path $V2Bots $BuildRel
    if (Test-Path -LiteralPath $p) { return Read-Build ([System.IO.File]::ReadAllText($p)) }
    return $null
}

$script:GitExit = 0
function Invoke-G {
    # git in the repo, with an identity for stash and without the repo's hooks
    $prev = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    try {
        $out = & git -C $RepoDir -c user.name=oha-v2 -c user.email=oha-v2@localhost -c core.hooksPath= @args 2>$null
        $script:GitExit = $LASTEXITCODE
        return $out
    } finally { $ErrorActionPreference = $prev }
}

function Update-Git {
    $branch = (@(Invoke-G symbolic-ref --quiet --short HEAD) -join '').Trim()
    if ($branch -ne $GitHubBranch) {
        Write-Warning "the repo is on branch '$branch', not '$GitHubBranch' - not updating"; return $false
    }
    Invoke-G fetch --quiet $GitHubGitUrl $GitHubBranch | Out-Null
    if ($script:GitExit -ne 0) { Write-Warning "could not reach GitHub ($GitHubRepo) - using the version that is here"; return $false }
    Invoke-G merge-base --is-ancestor FETCH_HEAD HEAD | Out-Null
    if ($script:GitExit -eq 0) { Write-Host '  Already up to date.'; return $false }
    Invoke-G merge-base --is-ancestor HEAD FETCH_HEAD | Out-Null
    if ($script:GitExit -ne 0) {
        Write-Warning "this clone has commits that are not on GitHub - not updating (merge by hand: git pull)"; return $false
    }
    $dirty = @(Invoke-G status --porcelain --untracked-files=no | Where-Object { $_ })
    $other = @($dirty | Where-Object { $_.Length -lt 4 -or -not $_.Substring(3).StartsWith('bots/customize/') })
    if ($other.Count -gt 0) {
        Write-Warning 'local changes outside bots/customize - not updating:'
        $other | ForEach-Object { Write-Host "      $_" }
        return $false
    }
    $stashed = $false
    if ($dirty.Count -gt 0) {
        Invoke-G stash push --quiet -m 'oha-v2 update: your bots/customize changes' -- bots/customize | Out-Null
        if ($script:GitExit -ne 0) { Write-Warning 'could not set your bots/customize changes aside - not updating'; return $false }
        $stashed = $true
    }
    $commits = @(Invoke-G log --no-merges --format='    %h %s' -n 20 HEAD..FETCH_HEAD)
    $updated = $false
    Invoke-G merge --ff-only --quiet FETCH_HEAD | Out-Null
    if ($script:GitExit -eq 0) {
        $updated = $true
        Write-Host '  Updated. New commits:'
        $commits | ForEach-Object { Write-Host $_ }
    } else { Write-Warning 'the update failed - using the version that is here' }
    if ($stashed) {
        Invoke-G stash pop --quiet | Out-Null
        if ($script:GitExit -eq 0) { Write-Host '  Kept your changes in bots/customize.' }
        else {
            # conflicting edits: never leave conflict markers in a Lua file the game loads
            Invoke-G checkout --quiet HEAD -- bots/customize | Out-Null
            Invoke-G reset --quiet | Out-Null
            Write-Warning 'your bots/customize changes clash with the update. The new files are in place; your version is kept in the git stash (git stash show -p). Re-apply your settings by hand.'
        }
    }
    return $updated
}

function Test-SameFile($a, $b) {
    if (-not (Test-Path -LiteralPath $a -PathType Leaf) -or -not (Test-Path -LiteralPath $b -PathType Leaf)) { return $false }
    return ((Get-FileHash -LiteralPath $a).Hash -eq (Get-FileHash -LiteralPath $b).Hash)
}

# keep customize files the user edited (compared with the pristine copy saved at the last download)
function Keep-Customize($new) {
    $mineRoot = Join-Path $V2Bots 'customize'
    $origRoot = Join-Path $RepoDir '.oha-v2-customize-orig'
    if (-not (Test-Path -LiteralPath $mineRoot)) { return }
    $kept = @()
    foreach ($f in Get-ChildItem -LiteralPath $mineRoot -Recurse -File -Force | Where-Object { $_.Name -notlike '*.new' }) {
        $rel = $f.FullName.Substring($mineRoot.Length).TrimStart('\', '/')
        $theirs = Join-Path (Join-Path $new 'bots/customize') $rel
        if (Test-SameFile $f.FullName $theirs) { continue }                          # same as the new version
        if (Test-SameFile $f.FullName (Join-Path $origRoot $rel)) { continue }      # not edited: take the new one
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $theirs) | Out-Null
        if (Test-Path -LiteralPath $theirs) { Copy-Item -LiteralPath $theirs -Destination "$theirs.new" -Force }
        Copy-Item -LiteralPath $f.FullName -Destination $theirs -Force
        $kept += $rel
    }
    if ($kept.Count -gt 0) {
        Write-Host "  Kept your edited customize files: $($kept -join ', ')"
        Write-Host '  (the new versions are next to them as *.new - compare them for new options)'
    }
}

function Update-Download {
    $tmp = Join-Path ([System.IO.Path]::GetTempPath()) ('oha-v2-update-' + [guid]::NewGuid())
    New-Item -ItemType Directory -Path $tmp | Out-Null
    try {
        $zip = Join-Path $tmp 'src.zip'
        try {
            [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
            $pp = $ProgressPreference; $ProgressPreference = 'SilentlyContinue'   # the progress bar makes 5.1 very slow
            try {
                if ($GitHubZipUrl -match '^file://(.+)$') { Copy-Item -LiteralPath $Matches[1] -Destination $zip }   # tests
                else { Invoke-WebRequest -Uri $GitHubZipUrl -OutFile $zip -UseBasicParsing -TimeoutSec 300 }
            } finally { $ProgressPreference = $pp }
        } catch { Write-Warning 'could not download the latest version - using the version that is here'; return $false }
        $x = Join-Path $tmp 'x'
        try { Expand-Archive -LiteralPath $zip -DestinationPath $x -Force }
        catch { Write-Warning 'the download is broken - not updating'; return $false }
        $top = Get-ChildItem -LiteralPath $x -Directory | Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'bots/bot_generic.lua') } | Select-Object -First 1
        if (-not $top) { Write-Warning 'the download has no bots folder - not updating'; return $false }
        $new = $top.FullName
        $lb = Read-LocalBuild
        $rp = Join-Path $new "bots/$BuildRel"
        $rb = if (Test-Path -LiteralPath $rp) { Read-Build ([System.IO.File]::ReadAllText($rp)) } else { $null }
        if (($null -ne $lb) -and ($null -ne $rb) -and ($rb -le $lb)) { Write-Host "  Already up to date (build $lb)."; return $false }

        # pristine customize files of the new version, to recognise your edits at the next update
        $orig = Join-Path $tmp 'orig'
        $newCustomize = Join-Path $new 'bots/customize'
        if (Test-Path -LiteralPath $newCustomize) { Copy-Item -LiteralPath $newCustomize -Destination $orig -Recurse }
        Keep-Customize $new

        foreach ($item in Get-ChildItem -LiteralPath $new -Force) {
            $name = $item.Name
            $dest = Join-Path $RepoDir $name
            if ($name -eq 'install') {
                # file by file: cmd.exe keeps reading a running .bat from its old position, so those stay as they are
                foreach ($f in Get-ChildItem -LiteralPath $item.FullName -Recurse -File -Force) {
                    $rel = $f.FullName.Substring($item.FullName.Length).TrimStart('\', '/')
                    $to = Join-Path $dest $rel
                    if ($f.Extension -ieq '.bat' -and (Test-Path -LiteralPath $to)) { continue }
                    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $to) | Out-Null
                    Copy-Item -LiteralPath $f.FullName -Destination $to -Force
                }
                continue
            }
            $old = Join-Path $RepoDir ".oha-old-$name"
            if (Test-Exists $old) { Remove-Item -LiteralPath $old -Recurse -Force }
            $swapped = $false
            if (Test-Exists $dest) {
                try { Rename-Item -LiteralPath $dest -NewName ".oha-old-$name"; $swapped = $true }
                catch {
                    # in use (Dota running?): copy over it instead; files deleted upstream stay behind
                    Write-Warning "could not replace $name, copying over it instead ($($_.Exception.Message))"
                    if ($item.PSIsContainer) { Copy-Item -Path (Join-Path $item.FullName '*') -Destination $dest -Recurse -Force }
                    else { Copy-Item -LiteralPath $item.FullName -Destination $dest -Force }
                    continue
                }
            }
            try { Copy-Item -LiteralPath $item.FullName -Destination $dest -Recurse -Force }
            catch {
                Write-Warning "could not copy the new $name - keeping the old one"
                if (Test-Exists $dest) { Remove-Item -LiteralPath $dest -Recurse -Force }
                if ($swapped) { Rename-Item -LiteralPath $old -NewName $name }
                continue
            }
            if ($swapped) { Remove-Item -LiteralPath $old -Recurse -Force -ErrorAction SilentlyContinue }
        }
        $origDest = Join-Path $RepoDir '.oha-v2-customize-orig'
        if (Test-Exists $origDest) { Remove-Item -LiteralPath $origDest -Recurse -Force }
        if (Test-Path -LiteralPath $orig) { Copy-Item -LiteralPath $orig -Destination $origDest -Recurse }
        $date = Read-BuildDate ([System.IO.File]::ReadAllText((Join-Path $V2Bots $BuildRel)))
        Write-Host "  Updated to build $rb ($date)."
        return $true
    } finally {
        Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Invoke-Update {
    $before = Read-LocalBuild
    Write-Host "Getting the latest OHA v2 from GitHub ($GitHubRepo, $GitHubBranch)"
    $git = Get-Command git -ErrorAction SilentlyContinue
    if ($git -and (Test-Path -LiteralPath (Join-Path $RepoDir '.git'))) { $u = Update-Git } else { $u = Update-Download }
    $u = [bool](@($u)[-1])
    $after = Read-LocalBuild
    if ($u -and ($before -ne $after)) { Write-Host "  Bot scripts: build $before -> $after" }
    if ($u -and $DotaDir -and (Test-OurCopy)) { Sync-Copy }
    return $u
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
    'update' { [void](Invoke-Update) }
    'install' {
        if (-not $NoUpdate -and -not $env:OHA_NO_UPDATE) {
            $updated = Invoke-Update
            Write-Host ''
            # the installer itself may have changed: let the new one do the actual install
            $newScript = Join-Path $RepoDir 'install/oha-v2.ps1'
            if ($updated -and (Test-Path -LiteralPath $newScript)) {
                # same PowerShell as this one (Windows PowerShell 5.1 or pwsh)
                $exeName = if ($PSVersionTable.PSEdition -eq 'Desktop') { 'powershell.exe' } elseif ($OnWindows) { 'pwsh.exe' } else { 'pwsh' }
                $exe = Join-Path $PSHOME $exeName
                if (-not (Test-Path -LiteralPath $exe)) {
                    $cmd = Get-Command $exeName -ErrorAction SilentlyContinue
                    $exe = if ($cmd) { $cmd.Source } else { (Get-Process -Id $PID).Path }
                }
                $a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $newScript, 'install', '-NoUpdate')
                if ($Copy) { $a += '-Copy' }
                if ($Dota) { $a += @('-Dota', $Dota) }
                & $exe @a
                exit $LASTEXITCODE
            }
        }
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
        # zip download: remember the customize files as they came, so a later update can tell your edits apart
        $origDir = Join-Path $RepoDir '.oha-v2-customize-orig'
        if (-not (Test-Path -LiteralPath (Join-Path $RepoDir '.git')) -and -not (Test-Exists $origDir) -and (Test-Path -LiteralPath (Join-Path $V2Bots 'customize'))) {
            Copy-Item -LiteralPath (Join-Path $V2Bots 'customize') -Destination $origDir -Recurse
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
        Sync-Copy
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
