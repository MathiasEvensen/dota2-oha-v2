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

function Check($cond, $msg) { if ($cond) { Write-Host "ok:   $msg" } else { Write-Host "FAIL: $msg"; $script:fails++ } }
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
} finally {
    Remove-Item $T -Recurse -Force -ErrorAction SilentlyContinue
}
Write-Host ''
if ($fails -eq 0) { Write-Host 'ALL PASSED' } else { Write-Host "$fails FAILED" }
exit $fails
