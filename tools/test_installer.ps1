# Exercises install/oha-v2.ps1 against a fake Dota folder (uses symlinks when not on Windows).
#   pwsh tools/test_installer.ps1
$ErrorActionPreference = 'Stop'
$Repo = Split-Path -Parent $PSScriptRoot
$Script = Join-Path $Repo 'install/oha-v2.ps1'
$T = Join-Path ([System.IO.Path]::GetTempPath()) ("oha-ps-" + [guid]::NewGuid())
$DotaDir = Join-Path $T 'lib/steamapps/common/dota 2 beta'
$V = Join-Path $DotaDir 'game/dota/scripts/vscripts'
$fails = 0
$env:OHA_NO_UPDATE_CHECK = '1'   # status must not hit the network (update check is covered by test_installer.sh)
$env:OHA_NO_UPDATE = '1'         # install must not pull from GitHub (updating is tested in sections 8 + 9)

function Check($cond, $msg) {
    if ($cond) { Write-Host "ok:   $msg" } else {
        Write-Host "FAIL: $msg"; $script:fails++
        if ($script:out) { (($script:out.Trim() -split "`n") | Select-Object -Last 8) | ForEach-Object { Write-Host "      | $_" } }
    }
}
function Inst { param([Parameter(ValueFromRemainingArguments)]$a)
    $out = & pwsh -NoProfile -File $Script @a -Dota $DotaDir 2>&1 | Out-String
    $script:rc = $LASTEXITCODE; $script:out = $out }
function Reset { if (Test-Path $V) { Remove-Item $V -Recurse -Force }; New-Item -ItemType Directory -Force $V | Out-Null }
function IsLink($p) { try { ([IO.File]::GetAttributes($p) -band [IO.FileAttributes]::ReparsePoint) -ne 0 } catch { $false } }
function Exists($p) { try { [void][IO.File]::GetAttributes($p); $true } catch { $false } }

try {
    Write-Host '== 1 existing folder'
    Reset; New-Item -ItemType Directory "$V/bots" | Out-Null; 'old' | Set-Content "$V/bots/a.lua"
    Inst install; Check ((IsLink "$V/bots") -and (Test-Path "$V/bots/bot_generic.lua")) 'install creates link'
    Check ((Test-Path "$V/bots.oha-v2-backup/a.lua") -and (Test-Path "$V/.oha-v2-install")) 'backup + state'
    Inst install; Check ($out -match 'Already installed') 'second install is a no-op'
    Inst status; Check ($out -match 'OHA v2 installed, link') 'status'
    Inst uninstall; Check ((-not (IsLink "$V/bots")) -and ((Get-Content "$V/bots/a.lua") -eq 'old')) 'uninstall restores folder'
    Check (-not (Exists "$V/bots.oha-v2-backup") -and -not (Exists "$V/.oha-v2-install")) 'cleaned up'

    Write-Host '== 2 existing link (workshop style)'
    Reset; New-Item -ItemType Directory "$T/ws" -Force | Out-Null; 'ws' | Set-Content "$T/ws/x.lua"
    New-Item -ItemType SymbolicLink -Path "$V/bots" -Target "$T/ws" | Out-Null
    Inst install; Check ((IsLink "$V/bots.oha-v2-backup") -and (Test-Path "$T/ws/x.lua")) 'old link moved, workshop untouched'
    Inst uninstall; Check ((IsLink "$V/bots") -and (Test-Path "$V/bots/x.lua")) 'old link restored'

    Write-Host '== 3 nothing before'
    Reset; Inst install; Inst uninstall; Check (-not (Exists "$V/bots")) 'nothing left behind'

    Write-Host '== 4 broken link'
    Reset; New-Item -ItemType SymbolicLink -Path "$V/bots" -Target "$T/missing" | Out-Null
    Inst install; Check ((IsLink "$V/bots.oha-v2-backup") -and (Test-Path "$V/bots/bot_generic.lua")) 'broken link backed up'
    Inst uninstall; Check ((IsLink "$V/bots") -and ((Get-Item -LiteralPath "$V/bots" -Force).Target -match 'missing')) 'broken link restored'

    Write-Host '== 5 copy + sync'
    Reset; New-Item -ItemType Directory "$V/bots" | Out-Null; 'old' | Set-Content "$V/bots/a.lua"
    Inst install -Copy; Check ((-not (IsLink "$V/bots")) -and (Test-Path "$V/bots/.oha-v2-copy") -and (Test-Path "$V/bots/bot_generic.lua")) 'copy install'
    'junk' | Set-Content "$V/bots/stale.lua"
    Inst sync; Check ((-not (Test-Path "$V/bots/stale.lua")) -and (Test-Path "$V/bots/bot_generic.lua")) 'sync'
    Inst uninstall; Check ((Get-Content "$V/bots/a.lua") -eq 'old') 'copy uninstall restores'

    Write-Host '== 6 replaced after install'
    Reset; New-Item -ItemType Directory "$V/bots" | Out-Null; 'old' | Set-Content "$V/bots/a.lua"
    Inst install; [IO.File]::Delete("$V/bots"); New-Item -ItemType Directory "$V/bots" | Out-Null; 'f' | Set-Content "$V/bots/f.lua"
    Inst uninstall; Check (($rc -ne 0) -and (Test-Path "$V/bots/f.lua") -and (Test-Path "$V/bots.oha-v2-backup/a.lua")) 'uninstall refuses'
    Inst install; Check (($rc -ne 0) -and (Test-Path "$V/bots.oha-v2-backup/a.lua")) 'install refuses'

    Write-Host '== 7 bad -Dota'
    $o = & pwsh -NoProfile -File $Script status -Dota "$T/nowhere" 2>&1 | Out-String
    Check (($LASTEXITCODE -ne 0) -and ($o -match 'does not look like')) 'clear error'

    Write-Host '== 8 install / update from a git clone'
    function G { & git -c user.name=t -c user.email=t@t -c init.defaultBranch=main -c core.hooksPath= @args 2>&1 | Out-Null }
    function SetBuild($file, $n) { (Get-Content -Raw $file) -replace 'build = \d+', "build = $n" | Set-Content -NoNewline $file }
    function Build($root) { if ((Get-Content -Raw "$root/bots/funclib/systems/build.lua") -match 'build = (\d+)') { [int]$Matches[1] } }
    $GH = Join-Path $T 'gh'; $GC = Join-Path $T 'git clone'
    New-Item -ItemType Directory -Force "$GH/bots/funclib/systems", "$GH/bots/customize", "$GH/install" | Out-Null
    Copy-Item $Script "$GH/install/"; Copy-Item "$Repo/bots/bot_generic.lua" "$GH/bots/"
    "return {`n`tbuild = 1,`n`tdate = '2026-01-01',`n}" | Set-Content "$GH/bots/funclib/systems/build.lua"
    "local C = {}`nC.A = 1`nC.B = 2`nreturn C" | Set-Content "$GH/bots/customize/general.lua"
    'pause' | Set-Content "$GH/install/install-oha-v2.bat"
    G init -q $GH; G -C $GH add -A; G -C $GH commit -qm v1; G clone -q $GH $GC
    function Bump($n, $msg) { SetBuild "$GH/bots/funclib/systems/build.lua" $n; Add-Content "$GH/bots/bot_generic.lua" "-- $msg"; G -C $GH commit -qam $msg }
    function Upd { param([Parameter(ValueFromRemainingArguments)]$a)
        $env:OHA_NO_UPDATE = ''; $env:OHA_GITHUB_GIT_URL = $GH
        $script:out = & pwsh -NoProfile -File "$GC/install/oha-v2.ps1" @a -Dota $DotaDir 2>&1 | Out-String
        $script:rc = $LASTEXITCODE; $env:OHA_NO_UPDATE = '1' }
    Bump 2 'Smarter pushing'
    (Get-Content -Raw "$GC/bots/customize/general.lua") -replace 'C.A = 1', 'C.A = 5' | Set-Content -NoNewline "$GC/bots/customize/general.lua"
    Upd update
    Check (($rc -eq 0) -and ((Build $GC) -eq 2) -and ($out -match 'Smarter pushing')) 'update fast-forwards and lists commits'
    Check (((Get-Content -Raw "$GC/bots/customize/general.lua") -match 'C.A = 5') -and ($out -match 'Kept your changes')) 'customize edit survives'
    Upd update; Check ($out -match 'Already up to date') 'second update: up to date'
    Bump 3 'Mine'; Add-Content "$GC/bots/bot_generic.lua" '-- local'; Upd update
    Check (((Build $GC) -eq 2) -and ($out -match 'local changes outside')) 'other local changes: not updated'
    G -C $GC checkout -q -- bots/bot_generic.lua
    Reset; Upd install
    Check (($rc -eq 0) -and ((Build $GC) -eq 3) -and (IsLink "$V/bots") -and ($out -match 'OHA v2 installed')) 'install updates first, then installs'
    Upd uninstall

    Write-Host '== 9 install / update from a zip download'
    $Z = Join-Path $T 'zip install'
    G -C $GH archive --format=zip --prefix=dota2-oha-v2-main/ -o "$T/old.zip" HEAD~1
    Expand-Archive "$T/old.zip" "$T/zx"; Move-Item "$T/zx/dota2-oha-v2-main" $Z
    function MkZip { if (Test-Path "$T/pkg.zip") { Remove-Item "$T/pkg.zip" }; G -C $GH archive --format=zip --prefix=dota2-oha-v2-main/ -o "$T/pkg.zip" HEAD }
    function ZUpd { param([Parameter(ValueFromRemainingArguments)]$a)
        $env:OHA_NO_UPDATE = ''; $env:OHA_GITHUB_ZIP_URL = "file://$T/pkg.zip"
        $script:out = & pwsh -NoProfile -File "$Z/install/oha-v2.ps1" @a -Dota $DotaDir 2>&1 | Out-String
        $script:rc = $LASTEXITCODE; $env:OHA_NO_UPDATE = '1' }
    Reset; ZUpd install -NoUpdate; Check (Test-Path "$Z/.oha-v2-customize-orig/general.lua") 'zip install remembers pristine customize'
    ZUpd uninstall
    'x' | Set-Content "$Z/bots/stale_file.lua"
    (Get-Content -Raw "$Z/bots/customize/general.lua") -replace 'C.B = 2', 'C.B = 7' | Set-Content -NoNewline "$Z/bots/customize/general.lua"
    'changed bat' | Set-Content "$GH/install/install-oha-v2.bat"; G -C $GH commit -qam bat
    MkZip; ZUpd update
    Check (($rc -eq 0) -and ((Build $Z) -eq 3) -and -not (Test-Path "$Z/bots/stale_file.lua")) 'zip update replaces the files'
    Check (((Get-Content -Raw "$Z/bots/customize/general.lua") -match 'C.B = 7') -and (Test-Path "$Z/bots/customize/general.lua.new")) 'edited customize kept + .new'
    Check (((Get-Content -Raw "$Z/install/install-oha-v2.bat") -match 'pause') -and -not (@(Get-ChildItem -Force $Z | Where-Object Name -like '.oha-old-*').Count)) 'running .bat untouched, no leftovers'
    ZUpd update; Check ($out -match 'Already up to date \(build 3\)') 'second zip update: up to date'
    $env:OHA_NO_UPDATE = ''; $env:OHA_GITHUB_ZIP_URL = "file://$T/missing.zip"
    $o = & pwsh -NoProfile -File "$Z/install/oha-v2.ps1" update 2>&1 | Out-String; $env:OHA_NO_UPDATE = '1'
    Check (($LASTEXITCODE -eq 0) -and ($o -match 'could not download') -and ((Build $Z) -eq 3)) 'download failure: warning only'
    Bump 4 'Zip install'; MkZip; Reset; ZUpd install
    Check (($rc -eq 0) -and ((Build $Z) -eq 4) -and (IsLink "$V/bots") -and ($out -match 'OHA v2 installed')) 'zip: install downloads latest, then installs'
    ZUpd uninstall
} finally {
    Remove-Item $T -Recurse -Force -ErrorAction SilentlyContinue
}
Write-Host ''
if ($fails -eq 0) { Write-Host 'ALL PASSED' } else { Write-Host "$fails FAILED" }
exit $fails
