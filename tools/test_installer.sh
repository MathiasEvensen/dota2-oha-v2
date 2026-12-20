#!/usr/bin/env bash
# Exercises install/oha-v2.sh against fake Steam/Dota folders. Never touches the real game.
#   tools/test_installer.sh            (uses the bash on PATH)
#   BASH_BIN=/path/to/bash3.2 tools/test_installer.sh
set -u
REPO="$(cd "$(dirname "$0")/.." && pwd)"
BASH_BIN="${BASH_BIN:-bash}"
export OHA_NO_UPDATE_CHECK=1   # status must not hit the network; the update check is tested in section 10
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
fails=0
ok() { echo "ok:   $*"; }
bad() { echo "FAIL: $*"; fails=$((fails+1)); }
check() { if eval "$1"; then ok "$2"; else bad "$2"; fi; }
inst() { HOME="$T/home" "$BASH_BIN" "$REPO/install/oha-v2.sh" "$@" >"$T/out" 2>&1; }
sum() { (cd "$1" && find . -type f -exec md5sum {} + | sort | md5sum); }

# fake Steam with Dota in a secondary library listed in libraryfolders.vdf
mkdir -p "$T/home/.local/share/Steam/steamapps" "$T/lib2/steamapps/common/dota 2 beta/game/dota/scripts/vscripts"
cat > "$T/home/.local/share/Steam/steamapps/libraryfolders.vdf" <<EOF
"libraryfolders"
{
	"0"
	{
		"path"		"$T/home/.local/share/Steam"
	}
	"1"
	{
		"path"		"$T/lib2"
	}
}
EOF
V="$T/lib2/steamapps/common/dota 2 beta/game/dota/scripts/vscripts"

reset() { rm -rf "$V"; mkdir -p "$V"; }

echo "== 1: existing bots folder, link install/uninstall"
reset; mkdir -p "$V/bots/sub"; echo old > "$V/bots/a.lua"; echo x > "$V/bots/sub/b.lua"
before=$(sum "$V/bots")
inst install; check '[ $? -eq 0 ] && [ -L "$V/bots" ]' "install creates symlink (auto-detected library)"
check '[ -f "$V/bots/bot_generic.lua" ]' "symlink points to v2"
check '[ -d "$V/bots.oha-v2-backup" ] && [ -f "$V/.oha-v2-install" ]' "backup + state written"
inst install; check 'grep -q "Already installed" "$T/out"' "second install is a no-op"
inst status; check 'grep -q "OHA v2 installed, symlink" "$T/out"' "status reports symlink install"
inst uninstall; check '[ ! -L "$V/bots" ] && [ "$(sum "$V/bots")" = "$before" ]' "uninstall restores the exact folder"
check '[ ! -e "$V/bots.oha-v2-backup" ] && [ ! -e "$V/.oha-v2-install" ]' "backup + state cleaned up"

echo "== 2: existing bots symlink (workshop quick-install style)"
reset; mkdir -p "$T/workshop"; echo ws > "$T/workshop/x.lua"; ln -s "$T/workshop" "$V/bots"
inst install; check '[ "$(readlink "$V/bots.oha-v2-backup")" = "$T/workshop" ]' "old symlink kept as backup (link itself moved)"
check '[ -f "$T/workshop/x.lua" ]' "workshop folder untouched"
inst uninstall; check '[ "$(readlink "$V/bots")" = "$T/workshop" ]' "old symlink restored"

echo "== 3: no bots folder at all"
reset
inst install; check '[ -L "$V/bots" ]' "install without previous bots"
inst uninstall; check '[ ! -e "$V/bots" ] && [ ! -L "$V/bots" ]' "uninstall leaves nothing behind"

echo "== 4: broken symlink as bots"
reset; ln -s "$T/does-not-exist" "$V/bots"
inst install; check '[ -L "$V/bots.oha-v2-backup" ] && [ -L "$V/bots" ] && [ -f "$V/bots/bot_generic.lua" ]' "broken link backed up"
inst uninstall; check '[ "$(readlink "$V/bots")" = "$T/does-not-exist" ]' "broken link restored"

echo "== 5: copy mode + sync"
reset; mkdir -p "$V/bots"; echo old > "$V/bots/a.lua"
inst install --copy; check '[ -d "$V/bots" ] && [ ! -L "$V/bots" ] && [ -f "$V/bots/.oha-v2-copy" ] && [ -f "$V/bots/bot_generic.lua" ]' "copy install"
echo junk > "$V/bots/stale.lua"
inst sync; check '[ ! -e "$V/bots/stale.lua" ] && [ -f "$V/bots/bot_generic.lua" ]' "sync replaces the copy"
inst status; check 'grep -q "copy of" "$T/out"' "status reports copy install"
inst uninstall; check '[ "$(cat "$V/bots/a.lua")" = old ] && [ ! -e "$V/bots/.oha-v2-copy" ]' "copy uninstall restores old"

echo "== 6: something replaced v2 after install"
reset; mkdir -p "$V/bots"; echo old > "$V/bots/a.lua"
inst install; rm "$V/bots"; mkdir "$V/bots"; echo foreign > "$V/bots/f.lua"
inst uninstall; rc=$?
check '[ $rc -ne 0 ] && [ -f "$V/bots/f.lua" ] && [ -f "$V/bots.oha-v2-backup/a.lua" ]' "uninstall refuses, keeps foreign folder and backup"
inst install; rc=$?
check '[ $rc -ne 0 ] && [ -f "$V/bots.oha-v2-backup/a.lua" ]' "install refuses to overwrite the backup"

echo "== 7: link removed by hand, backup still there"
reset; mkdir -p "$V/bots"; echo old > "$V/bots/a.lua"
inst install; rm "$V/bots"
inst install; check '[ -L "$V/bots" ] && [ -f "$V/bots.oha-v2-backup/a.lua" ]' "re-install keeps old backup"
inst uninstall; check '[ "$(cat "$V/bots/a.lua")" = old ]' "and uninstall still restores it"

echo "== 8: called through a symlink, explicit --dota, bad --dota"
reset; ln -s "$REPO/install/oha-v2.sh" "$T/oha"
HOME="$T/nohome" "$BASH_BIN" "$T/oha" install --dota "$T/lib2/steamapps/common/dota 2 beta" >"$T/out" 2>&1
check '[ -L "$V/bots" ] && [ -f "$V/bots/bot_generic.lua" ]' "works via symlink + --dota"
HOME="$T/nohome" "$BASH_BIN" "$T/oha" uninstall --dota "$T/lib2/steamapps/common/dota 2 beta" >"$T/out" 2>&1
HOME="$T/nohome" "$BASH_BIN" "$REPO/install/oha-v2.sh" status >"$T/out" 2>&1; rc=$?
check '[ $rc -ne 0 ] && grep -q "Dota 2 not found" "$T/out"' "clear error when Dota is not found"
inst install --dota "$T/nowhere"; rc=$?
check '[ $rc -ne 0 ] && grep -q "does not look like" "$T/out"' "clear error for a bad --dota"
inst bogus; check '[ $? -eq 2 ]' "unknown command prints usage"

echo "== 9: path with spaces + wrapper scripts"
reset
HOME="$T/home" "$BASH_BIN" "$REPO/install/install-oha-v2.sh" >"$T/out" 2>&1; check '[ -L "$V/bots" ]' "install wrapper"
HOME="$T/home" "$BASH_BIN" "$REPO/install/uninstall-oha-v2.sh" >"$T/out" 2>&1; check '[ ! -e "$V/bots" ]' "uninstall wrapper"

echo "== 10: update check (fake GitHub = local repo) + build bump hook"
G() { git -c user.name=t -c user.email=t@t -c init.defaultBranch=main -c core.hooksPath= "$@"; }
UP="$T/up"; CL="$T/clone dir"
mkdir -p "$UP/bots/funclib/systems" "$UP/install" "$UP/tools/git-hooks"
cp "$REPO/install/oha-v2.sh" "$UP/install/"; cp "$REPO/tools/git-hooks/pre-commit" "$UP/tools/git-hooks/"
cp "$REPO/bots/bot_generic.lua" "$UP/bots/"
printf "return {\n\tbuild = 1,\n\tdate = '2026-01-01',\n}\n" > "$UP/bots/funclib/systems/build.lua"
G init -q "$UP" && G -C "$UP" add -A && G -C "$UP" commit -qm "initial"
G clone -q "$UP" "$CL"
sed -i.bak 's/build = 1/build = 3/' "$UP/bots/funclib/systems/build.lua" && rm "$UP/bots/funclib/systems/build.lua.bak"
echo "-- x" >> "$UP/bots/bot_generic.lua"; G -C "$UP" commit -qam "Better warding"
chk() { OHA_NO_UPDATE_CHECK= OHA_GITHUB_GIT_URL="$UP" OHA_GITHUB_RAW_URL="file://$T/missing" HOME="$T/nohome" \
  "$BASH_BIN" "$CL/install/oha-v2.sh" "$@" >"$T/out" 2>&1; }
chk check; rc=$?
check '[ $rc -eq 0 ] && grep -q "UPDATE AVAILABLE: build 3 (2026-01-01), you have build 1" "$T/out"' "check reports newer build (no Dota needed)"
check 'grep -q "Better warding" "$T/out" && grep -q "git -C" "$T/out"' "check lists new commits + pull hint"
G -C "$CL" pull -q; chk check
check 'grep -q "Bot scripts are up to date" "$T/out" && ! grep -q "To update" "$T/out"' "up to date after pull"
echo "# doc" >> "$UP/install/oha-v2.sh"; G -C "$UP" commit -qam "Installer tweak"; chk check
check 'grep -q "up to date" "$T/out" && grep -q "Installer tweak" "$T/out" && grep -q "To update" "$T/out"' "same build but newer non-bot commits are listed"
OHA_NO_UPDATE_CHECK= OHA_GITHUB_GIT_URL="$T/missing" OHA_GITHUB_RAW_URL="file://$T/missing" HOME="$T/nohome" \
  "$BASH_BIN" "$CL/install/oha-v2.sh" check >"$T/out" 2>&1; rc=$?
check '[ $rc -eq 0 ] && grep -q "could not reach GitHub" "$T/out"' "offline is a warning, not an error"
OHA_NO_UPDATE_CHECK= OHA_GITHUB_GIT_URL="$T/missing" OHA_GITHUB_RAW_URL="file://$UP/bots/funclib/systems/build.lua" HOME="$T/nohome" \
  "$BASH_BIN" "$CL/install/oha-v2.sh" check >"$T/out" 2>&1
check 'grep -q "GitHub:    build 3" "$T/out"' "falls back to the raw build file"
# hook: bot change bumps the build from HEAD, non-bot change does not, re-running does not double bump
H() { G -C "$CL" -c core.hooksPath=tools/git-hooks "$@"; }
B() { sed -n 's/.*build = \([0-9]*\).*/\1/p' "$CL/bots/funclib/systems/build.lua"; }
echo "-- y" >> "$CL/bots/bot_generic.lua"; H commit -qam "bot change" >/dev/null
check '[ "$(B)" = 4 ] && [ -z "$(G -C "$CL" status --porcelain)" ]' "hook bumps build and commits it"
check 'grep -q "date = '"'"'$(date -u +%Y-%m-%d)'"'"'" "$CL/bots/funclib/systems/build.lua"' "hook updates the date"
echo "# z" >> "$CL/install/oha-v2.sh"; H commit -qam "installer only" >/dev/null
check '[ "$(B)" = 4 ]' "non-bot commit leaves the build alone"
echo "-- w" >> "$CL/bots/bot_generic.lua"; G -C "$CL" add -A
OHA_NO_BUILD_BUMP=1 H commit -qm "skip" >/dev/null; check '[ "$(B)" = 4 ]' "OHA_NO_BUILD_BUMP skips the bump"

echo
[ $fails -eq 0 ] && echo "ALL PASSED" || echo "$fails FAILED"
exit $fails
