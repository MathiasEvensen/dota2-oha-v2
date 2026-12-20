#!/usr/bin/env bash
# Exercises install/oha-v2.sh against fake Steam/Dota folders. Never touches the real game.
#   tools/test_installer.sh            (uses the bash on PATH)
#   BASH_BIN=/path/to/bash3.2 tools/test_installer.sh
set -u
REPO="$(cd "$(dirname "$0")/.." && pwd)"
BASH_BIN="${BASH_BIN:-bash}"
export OHA_NO_UPDATE_CHECK=1   # status must not hit the network; the update check is tested in section 10
export OHA_NO_UPDATE=1         # install must not pull from GitHub; updating is tested in sections 11 + 12
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
fails=0
ok() { echo "ok:   $*"; }
bad() { echo "FAIL: $*"; fails=$((fails+1)); }
check() { if eval "$1"; then ok "$2"; else bad "$2"; fi; }
inst() { HOME="$T/home" "$BASH_BIN" "$REPO/install/oha-v2.sh" "$@" >"$T/out" 2>&1; }
sum() { (cd "$1" && find . -type f -exec md5sum {} + | sort | md5sum); }
resolve() { (cd -P -- "$1" && pwd -P); }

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
check 'grep -q "Better warding" "$T/out" && grep -q "oha-v2.sh update" "$T/out"' "check lists new commits + update hint"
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

echo "== 11: install / update pull the latest version (git clone)"
GH="$T/gh"; GC="$T/git clone"
mkdir -p "$GH/bots/funclib/systems" "$GH/bots/customize" "$GH/install"
cp "$REPO/install/oha-v2.sh" "$GH/install/"
cp "$REPO/bots/bot_generic.lua" "$GH/bots/"
printf "return {\n\tbuild = 1,\n\tdate = '2026-01-01',\n}\n" > "$GH/bots/funclib/systems/build.lua"
printf "local C = {}\nC.A = 1\nC.B = 2\nreturn C\n" > "$GH/bots/customize/general.lua"
G init -q "$GH" && G -C "$GH" add -A && G -C "$GH" commit -qm "v1"
G clone -q "$GH" "$GC"
bump() { # new build on "GitHub": $1 = build number, $2 = commit message
  sed -i.bak "s/build = [0-9]*/build = $1/" "$GH/bots/funclib/systems/build.lua" && rm "$GH/bots/funclib/systems/build.lua.bak"
  echo "-- $2" >> "$GH/bots/bot_generic.lua"; G -C "$GH" commit -qam "$2"
}
upd() { OHA_NO_UPDATE= OHA_GITHUB_GIT_URL="$GH" HOME="$T/home" "$BASH_BIN" "$GC/install/oha-v2.sh" "$@" >"$T/out" 2>&1; }
GB() { sed -n 's/.*build = \([0-9]*\).*/\1/p' "$GC/bots/funclib/systems/build.lua"; }
bump 2 "Smarter pushing"
sed -i.bak 's/C.A = 1/C.A = 5/' "$GC/bots/customize/general.lua" && rm "$GC/bots/customize/general.lua.bak"
upd update; rc=$?
check '[ $rc -eq 0 ] && [ "$(GB)" = 2 ] && grep -q "Smarter pushing" "$T/out"' "update fast-forwards to GitHub and lists the commits"
check 'grep -q "C.A = 5" "$GC/bots/customize/general.lua" && grep -q "Kept your changes" "$T/out"' "your bots/customize edit survives the update"
check '[ -z "$(G -C "$GC" stash list)" ]' "no stash left behind"
upd update; check 'grep -q "Already up to date" "$T/out"' "second update: already up to date"
# conflicting customize edit: new file wins, no conflict markers, your version stays in the stash
sed -i.bak 's/C.A = 1/C.A = 9/' "$GH/bots/customize/general.lua" && rm "$GH/bots/customize/general.lua.bak"; bump 3 "New defaults"
upd update
check '[ "$(GB)" = 3 ] && grep -q "C.A = 9" "$GC/bots/customize/general.lua" && ! grep -q "<<<<" "$GC/bots/customize/general.lua"' "conflicting customize edit: update wins, no conflict markers"
check 'grep -q "clash" "$T/out" && [ -n "$(G -C "$GC" stash list)" ] && [ -z "$(G -C "$GC" status --porcelain --untracked-files=no)" ]' "your version is kept in the stash, clean tree"
# other local changes / other branch / own commits: hands off
bump 4 "Even better"
echo "-- mine" >> "$GC/bots/bot_generic.lua"; upd update
check '[ "$(GB)" = 3 ] && grep -q "local changes outside" "$T/out" && grep -q -- "-- mine" "$GC/bots/bot_generic.lua"' "local changes outside customize: not updated, nothing touched"
G -C "$GC" checkout -q -- bots/bot_generic.lua
G -C "$GC" checkout -q -b dev; upd update
check '[ "$(GB)" = 3 ] && grep -q "branch .dev." "$T/out"' "other branch: not updated"
G -C "$GC" checkout -q main
OHA_NO_UPDATE= OHA_GITHUB_GIT_URL="$T/missing" HOME="$T/home" "$BASH_BIN" "$GC/install/oha-v2.sh" update >"$T/out" 2>&1; rc=$?
check '[ $rc -eq 0 ] && grep -q "could not reach GitHub" "$T/out" && [ "$(GB)" = 3 ]' "offline: warning, files untouched"
# install updates first, then the (new) installer installs
reset
echo "# installer v4" >> "$GH/install/oha-v2.sh"; G -C "$GH" commit -qam "installer tweak"
upd install; rc=$?
check '[ $rc -eq 0 ] && [ "$(GB)" = 4 ] && [ -L "$V/bots" ] && [ "$(resolve "$V/bots")" = "$(resolve "$GC/bots")" ]' "install pulls the latest version, then installs it"
check 'grep -q "installer v4" "$GC/install/oha-v2.sh" && grep -q "OHA v2 installed" "$T/out"' "the updated installer finished the install"
upd install --no-update; check '! grep -q "Getting the latest" "$T/out"' "--no-update skips GitHub"
HOME="$T/home" "$BASH_BIN" "$GC/install/oha-v2.sh" uninstall >/dev/null 2>&1
# copy install: update re-syncs the copy
upd install --copy --no-update; bump 5 "Copy sync test"; upd update
check '[ "$(sed -n "s/.*build = \([0-9]*\).*/\1/p" "$V/bots/funclib/systems/build.lua")" = 5 ]' "update re-syncs a copy install"
HOME="$T/home" "$BASH_BIN" "$GC/install/oha-v2.sh" uninstall >/dev/null 2>&1

echo "== 12: update from a zip / tarball download (no git)"
mkpkg() { # GitHub archive of the current $GH state: $T/pkg.tar.gz with a dota2-oha-v2-main/ top folder
  rm -rf "$T/pkg" "$T/pkg.tar.gz"; mkdir -p "$T/pkg"
  G -C "$GH" archive --prefix=dota2-oha-v2-main/ HEAD | (cd "$T/pkg" && tar xf -)
  (cd "$T/pkg" && tar czf "$T/pkg.tar.gz" dota2-oha-v2-main)
}
Z="$T/zip install"
rm -rf "$Z"; mkdir -p "$Z"; G -C "$GH" archive HEAD~1 | (cd "$Z" && tar xf -)   # an older version, as unzipped
zupd() { OHA_NO_UPDATE= OHA_GITHUB_TARBALL_URL="file://$T/pkg.tar.gz" HOME="$T/home" "$BASH_BIN" "$Z/install/oha-v2.sh" "$@" >"$T/out" 2>&1; }
ZB() { sed -n 's/.*build = \([0-9]*\).*/\1/p' "$Z/bots/funclib/systems/build.lua"; }
reset; zupd install --no-update
check '[ -d "$Z/.oha-v2-customize-orig" ]' "zip install remembers the pristine customize files"
HOME="$T/home" "$BASH_BIN" "$Z/install/oha-v2.sh" uninstall >/dev/null 2>&1
echo "-- stale" > "$Z/bots/stale_file.lua"
sed -i.bak 's/C.B = 2/C.B = 7/' "$Z/bots/customize/general.lua" && rm "$Z/bots/customize/general.lua.bak"
mkpkg; zupd update; rc=$?
check '[ $rc -eq 0 ] && [ "$(ZB)" = 5 ] && grep -q "Copy sync test" "$Z/bots/bot_generic.lua"' "zip update replaces the files with GitHub's latest"
check '[ ! -e "$Z/bots/stale_file.lua" ] && [ -z "$(ls -A "$Z" | grep oha-old)" ]' "old files are gone, no leftovers"
check 'grep -q "C.B = 7" "$Z/bots/customize/general.lua" && [ -f "$Z/bots/customize/general.lua.new" ] && grep -q "C.A = 9" "$Z/bots/customize/general.lua.new"' "edited customize file kept, new version saved as .new"
zupd update; check 'grep -q "Already up to date (build 5)" "$T/out"' "second zip update: already up to date"
rm -rf "$Z/bots/customize/general.lua.new"; cp "$Z/.oha-v2-customize-orig/general.lua" "$Z/bots/customize/general.lua"
bump 6 "Zip again"; sed -i.bak 's/C.B = 2/C.B = 3/' "$GH/bots/customize/general.lua" && rm "$GH/bots/customize/general.lua.bak"; G -C "$GH" commit -qam "cust"; mkpkg
zupd update
check '[ "$(ZB)" = 6 ] && grep -q "C.B = 3" "$Z/bots/customize/general.lua" && [ ! -f "$Z/bots/customize/general.lua.new" ]' "unedited customize file simply takes the new version"
OHA_NO_UPDATE= OHA_GITHUB_TARBALL_URL="file://$T/missing.tar.gz" HOME="$T/home" "$BASH_BIN" "$Z/install/oha-v2.sh" update >"$T/out" 2>&1; rc=$?
check '[ $rc -eq 0 ] && grep -q "could not download" "$T/out" && [ "$(ZB)" = 6 ]' "download failure: warning, files untouched"
reset; bump 7 "Zip install"; mkpkg; zupd install
check '[ "$(ZB)" = 7 ] && [ -L "$V/bots" ] && grep -q "OHA v2 installed" "$T/out"' "zip: install downloads the latest version, then installs it"
HOME="$T/home" "$BASH_BIN" "$Z/install/oha-v2.sh" uninstall >/dev/null 2>&1

echo
[ $fails -eq 0 ] && echo "ALL PASSED" || echo "$fails FAILED"
exit $fails
