#!/usr/bin/env bash
# Open Hyper AI v2 - installer for Linux / macOS
#
#   ./oha-v2.sh install [--copy]   get the latest version from GitHub, then install v2 into
#                                  <dota>/game/dota/scripts/vscripts/bots
#   ./oha-v2.sh update             get the latest version from GitHub (+ sync a --copy install)
#   ./oha-v2.sh sync               re-copy the repo into vscripts/bots (only for --copy installs)
#   ./oha-v2.sh uninstall          remove v2 and restore whatever was there before
#   ./oha-v2.sh status             show what is currently installed (+ update check)
#   ./oha-v2.sh check              check GitHub for a newer v2 build and list the new commits
#
# Options:
#   --dota "<path to 'dota 2 beta'>"   skip auto detection (or set DOTA_PATH)
#   --copy                             copy the files instead of symlinking (use this for Flatpak/Snap
#                                      Steam, which cannot see files outside its sandbox)
#   --no-update                        install the files that are here, don't ask GitHub (or OHA_NO_UPDATE=1)
#
# Getting the latest version (install / update):
#   * git clone: fast-forwards to GitHub's main. Your edits in bots/customize are kept (stashed around the
#     update). Other local changes, another branch or commits that are not on GitHub: nothing is touched.
#   * zip download: downloads GitHub's latest archive and swaps the folders. Customize files you edited are
#     kept; the new version of such a file is saved next to it as <name>.new.
#   * offline / GitHub unreachable: installs what is here.
#
# What it does:
#   * The current vscripts/bots (e.g. the workshop OHA copy made by quick-install-oha) is MOVED to
#     vscripts/bots.oha-v2-backup - it is not deleted and the workshop item itself is not touched.
#   * vscripts/bots becomes a symlink to the v2 bots folder (or a copy with --copy).
#   * In the lobby pick "Local Dev Script" for the bot teams (the workshop entry would still load the
#     original OHA). FretBots: `sv_cheats 1; script_reload_code bots/fretbots` now loads v2.
#   * uninstall puts the backup back exactly as it was.
#
# Works with the bash 3.2 that ships with macOS. Do not run it with sudo.

set -eu

die() { echo "ERROR: $*" >&2; exit 1; }
info() { echo "  $*"; }
warn() { echo "  WARNING: $*" >&2; }

# physical path of a directory (follows symlinks), empty if it does not exist
resolve_dir() { (cd -P -- "$1" 2>/dev/null && pwd -P) || true; }

# locate this script even when it is called through a symlink
SCRIPT_PATH="${BASH_SOURCE[0]}"
while [ -L "$SCRIPT_PATH" ]; do
  link="$(readlink "$SCRIPT_PATH")"
  case "$link" in
    /*) SCRIPT_PATH="$link" ;;
    *) SCRIPT_PATH="$(dirname "$SCRIPT_PATH")/$link" ;;
  esac
done
SCRIPT_DIR="$(resolve_dir "$(dirname "$SCRIPT_PATH")")"
REPO_DIR="$(resolve_dir "$SCRIPT_DIR/..")"
V2_BOTS="$REPO_DIR/bots"
BACKUP_NAME="bots.oha-v2-backup"
STATE_NAME=".oha-v2-install"
COPY_MARKER=".oha-v2-copy"
GITHUB_REPO="MathiasEvensen/dota2-oha-v2"
GITHUB_BRANCH="main"
BUILD_REL="funclib/systems/build.lua"   # relative to bots/
# overridable for tests
GITHUB_TARBALL_URL="${OHA_GITHUB_TARBALL_URL:-https://github.com/$GITHUB_REPO/archive/refs/heads/$GITHUB_BRANCH.tar.gz}"
GITHUB_GIT_URL="${OHA_GITHUB_GIT_URL:-https://github.com/$GITHUB_REPO.git}"
GITHUB_RAW_URL="${OHA_GITHUB_RAW_URL:-https://raw.githubusercontent.com/$GITHUB_REPO/$GITHUB_BRANCH/bots/$BUILD_REL}"

DOTA_PATH="${DOTA_PATH:-}"
MODE="link"
NO_UPDATE="${OHA_NO_UPDATE:-}"
CMD="${1:-}"
[ $# -gt 0 ] && shift
while [ $# -gt 0 ]; do
  case "$1" in
    --dota) [ $# -ge 2 ] || die "--dota needs a path"; DOTA_PATH="$2"; shift 2 ;;
    --copy) MODE="copy"; shift ;;
    --no-update) NO_UPDATE=1; shift ;;
    -h|--help) CMD="help"; shift ;;
    *) die "unknown option: $1" ;;
  esac
done

case "$CMD" in
  install|uninstall|status|sync|check|update) ;;
  *) echo "usage: $0 install [--copy] [--no-update] | update | sync | uninstall | status | check   [--dota <path>]"; exit 2 ;;
esac

if [ "$(id -u)" -eq 0 ] && [ -z "${OHA_ALLOW_ROOT:-}" ]; then
  die "do not run this with sudo/root (it would look for Steam in root's home and create root-owned files).
       Run it as your normal user. (Set OHA_ALLOW_ROOT=1 to override.)"
fi

STEAM_KIND="native"
find_dota() {
  if [ -n "$DOTA_PATH" ]; then
    [ -d "$DOTA_PATH/game/dota" ] || die "'$DOTA_PATH' does not look like a 'dota 2 beta' folder (no game/dota inside)"
    echo "$DOTA_PATH"; return 0
  fi
  local r vdf p
  for r in \
    "$HOME/.local/share/Steam" \
    "$HOME/.steam/steam" \
    "$HOME/.steam/root" \
    "$HOME/.steam/debian-installation" \
    "$HOME/.var/app/com.valvesoftware.Steam/.local/share/Steam" \
    "$HOME/.var/app/com.valvesoftware.Steam/data/Steam" \
    "$HOME/snap/steam/common/.local/share/Steam" \
    "$HOME/Library/Application Support/Steam"
  do
    [ -d "$r/steamapps" ] || continue
    # the steam root itself, then every library listed in libraryfolders.vdf
    if [ -d "$r/steamapps/common/dota 2 beta/game/dota" ]; then echo "$r/steamapps/common/dota 2 beta"; return 0; fi
    vdf="$r/steamapps/libraryfolders.vdf"
    [ -f "$vdf" ] || continue
    while IFS= read -r p; do
      [ -n "$p" ] || continue
      if [ -d "$p/steamapps/common/dota 2 beta/game/dota" ]; then echo "$p/steamapps/common/dota 2 beta"; return 0; fi
    done <<EOF
$(sed -n 's/^[[:space:]]*"path"[[:space:]]*"\(.*\)"[[:space:]]*$/\1/p' "$vdf" | sed 's/\\\\/\\/g')
EOF
  done
  die "Dota 2 not found. Pass --dota \"/path/to/steamapps/common/dota 2 beta\""
}

if [ "$CMD" = "check" ] || [ "$CMD" = "update" ]; then
  DOTA="$(find_dota 2>/dev/null)" || DOTA=""   # check / update work without Dota, they only touch the repo
else
  DOTA="$(find_dota)"
fi
case "$DOTA" in
  */.var/app/*) STEAM_KIND="flatpak" ;;
  */snap/*) STEAM_KIND="snap" ;;
esac
VSCRIPTS="$DOTA/game/dota/scripts/vscripts"
TARGET="$VSCRIPTS/bots"
BACKUP="$VSCRIPTS/$BACKUP_NAME"
STATE="$VSCRIPTS/$STATE_NAME"

exists() { [ -e "$1" ] || [ -L "$1" ]; }
is_our_link() {
  [ -L "$TARGET" ] && [ -n "$(resolve_dir "$TARGET")" ] && [ "$(resolve_dir "$TARGET")" = "$(resolve_dir "$V2_BOTS")" ]
}
is_our_copy() { [ -d "$TARGET" ] && [ ! -L "$TARGET" ] && [ -f "$TARGET/$COPY_MARKER" ]; }

describe_target() {
  if is_our_link; then echo "-> $(readlink "$TARGET")   (OHA v2 installed, symlink)"
  elif is_our_copy; then echo "folder   (OHA v2 installed, copy of $(cat "$TARGET/$COPY_MARKER"))"
  elif [ -L "$TARGET" ]; then
    if [ -e "$TARGET" ]; then echo "-> $(readlink "$TARGET")   (some other symlink)"
    else echo "-> $(readlink "$TARGET")   (BROKEN symlink)"; fi
  elif [ -d "$TARGET" ]; then echo "folder   (not v2)"
  elif exists "$TARGET"; then echo "file?!   (not v2)"
  else echo "(none)"; fi
}

do_status() {
  echo "Dota 2:    $DOTA ($STEAM_KIND Steam)"
  echo "vscripts:  $VSCRIPTS"
  echo "v2 repo:   $V2_BOTS"
  echo "bots:      $(describe_target)"
  if exists "$BACKUP"; then echo "backup:    $BACKUP"; fi
  if [ -f "$STATE" ]; then echo "state:"; sed 's/^/           /' "$STATE"; fi
  if [ -z "${OHA_NO_UPDATE_CHECK:-}" ]; then echo ""; do_check; fi
}

# build number / date from a build.lua on stdin
read_build() { sed -n 's/^[[:space:]]*build[[:space:]]*=[[:space:]]*\([0-9][0-9]*\).*/\1/p' | head -n 1; }
read_date() { sed -n "s/^[[:space:]]*date[[:space:]]*=[[:space:]]*'\([^']*\)'.*/\1/p" | head -n 1; }

do_check() {
  local lb ld rb="" rd="" remote="" commits="" git_ok=""
  lb="$(read_build < "$V2_BOTS/$BUILD_REL" 2>/dev/null || true)"
  ld="$(read_date < "$V2_BOTS/$BUILD_REL" 2>/dev/null || true)"
  echo "v2 build:  ${lb:-?} (${ld:-?})"
  if [ -n "$DOTA" ] && is_our_copy; then
    local cb
    cb="$(read_build < "$TARGET/$BUILD_REL" 2>/dev/null || true)"
    if [ "${cb:-}" != "${lb:-}" ]; then
      warn "the installed copy is build ${cb:-?} but the repo is build ${lb:-?} - run: $0 sync"
    fi
  fi

  # preferred: fetch into the clone, so we can list the exact commits that are missing
  if command -v git >/dev/null 2>&1 && git -C "$REPO_DIR" rev-parse --git-dir >/dev/null 2>&1; then
    if git -C "$REPO_DIR" fetch --quiet "$GITHUB_GIT_URL" "$GITHUB_BRANCH" 2>/dev/null; then
      remote="$(git -C "$REPO_DIR" show "FETCH_HEAD:bots/$BUILD_REL" 2>/dev/null || true)"
      commits="$(git -C "$REPO_DIR" log --no-merges --format='  %h %s' -n 20 HEAD..FETCH_HEAD -- bots install 2>/dev/null || true)"
      git_ok=1
    fi
  fi
  # fallback (zip download / no git): just the build file
  if [ -z "$git_ok" ]; then
    local url="$GITHUB_RAW_URL"
    if command -v curl >/dev/null 2>&1; then remote="$(curl -fsSL --max-time 15 "$url" 2>/dev/null || true)"
    elif command -v wget >/dev/null 2>&1; then remote="$(wget -qO- --timeout=15 "$url" 2>/dev/null || true)"
    fi
  fi
  rb="$(printf '%s\n' "$remote" | read_build)"
  rd="$(printf '%s\n' "$remote" | read_date)"
  if [ -z "$rb" ]; then
    if [ -n "$git_ok" ]; then warn "GitHub ($GITHUB_REPO, $GITHUB_BRANCH) has no build stamp yet - nothing to compare."
    else warn "could not reach GitHub ($GITHUB_REPO) - offline? Skipping the update check."; fi
    return 0
  fi
  echo "GitHub:    build $rb (${rd:-?})   https://github.com/$GITHUB_REPO"

  if [ -z "$lb" ] || [ "$rb" -gt "$lb" ]; then
    echo ""
    echo "  UPDATE AVAILABLE: build $rb (${rd:-?}), you have build ${lb:-?} (${ld:-?})"
    if [ -n "$commits" ]; then echo "  New commits:"; echo "$commits"; fi
  else
    if [ "$rb" -lt "$lb" ]; then echo "  Your build is newer than GitHub's (unpushed changes?)."
    else echo "  Bot scripts are up to date."; fi
    if [ -n "$commits" ]; then echo "  Newer commits on GitHub that you don't have:"; echo "$commits"; fi
  fi
  # the build number can match while commits are still missing (e.g. installer-only changes)
  if { [ -n "$git_ok" ] && [ -n "$commits" ]; } || [ -z "$lb" ] || [ "$rb" -gt "$lb" ]; then
    echo "  To update:  $0 update"
  fi
}

# ---------------------------------------------------------------------------------------------------
# Getting the latest version from GitHub. Never fatal: if anything goes wrong the files that are here
# stay as they are and install carries on with them.
# ---------------------------------------------------------------------------------------------------
UPDATED=""
G() { git -C "$REPO_DIR" -c user.name=oha-v2 -c user.email=oha-v2@localhost -c core.hooksPath= "$@"; }

update_git() {
  local branch dirty other stashed="" commits
  branch="$(G symbolic-ref --quiet --short HEAD 2>/dev/null || true)"
  if [ "$branch" != "$GITHUB_BRANCH" ]; then
    warn "the repo is on branch '${branch:-(detached)}', not '$GITHUB_BRANCH' - not updating"; return 0
  fi
  if ! G fetch --quiet "$GITHUB_GIT_URL" "$GITHUB_BRANCH" 2>/dev/null; then
    warn "could not reach GitHub ($GITHUB_REPO) - using the version that is here"; return 0
  fi
  if G merge-base --is-ancestor FETCH_HEAD HEAD 2>/dev/null; then info "Already up to date."; return 0; fi
  if ! G merge-base --is-ancestor HEAD FETCH_HEAD 2>/dev/null; then
    warn "this clone has commits that are not on GitHub - not updating (merge by hand: git -C \"$REPO_DIR\" pull)"
    return 0
  fi
  dirty="$(G status --porcelain --untracked-files=no)"
  other="$(printf '%s\n' "$dirty" | grep -v '^...bots/customize/' | grep -v '^$' || true)"
  if [ -n "$other" ]; then
    warn "local changes outside bots/customize - not updating:"
    printf '%s\n' "$other" | sed 's/^/      /' >&2
    return 0
  fi
  if [ -n "$dirty" ]; then
    if ! G stash push --quiet -m "oha-v2 update: your bots/customize changes" -- bots/customize >/dev/null 2>&1; then
      warn "could not set your bots/customize changes aside - not updating"; return 0
    fi
    stashed=1
  fi
  commits="$(G log --no-merges --format='    %h %s' -n 20 HEAD..FETCH_HEAD 2>/dev/null || true)"
  if G merge --ff-only --quiet FETCH_HEAD >/dev/null 2>&1; then
    UPDATED=1
    info "Updated. New commits:"
    if [ -n "$commits" ]; then echo "$commits"; fi
  else
    warn "the update failed - using the version that is here"
  fi
  if [ -n "$stashed" ]; then
    if G stash pop --quiet >/dev/null 2>&1; then
      info "Kept your changes in bots/customize."
    else
      # conflicting edits: never leave conflict markers in a Lua file the game loads
      G checkout --quiet HEAD -- bots/customize >/dev/null 2>&1 || true
      G reset --quiet >/dev/null 2>&1 || true
      warn "your bots/customize changes clash with the update. The new files are in place; your version is"
      warn "kept in the git stash (git -C \"$REPO_DIR\" stash show -p). Re-apply your settings by hand."
    fi
  fi
}

# keep customize files the user edited (compared with the pristine copy saved at the last download)
keep_customize() {
  local new="$1" orig="$REPO_DIR/.oha-v2-customize-orig" f mine theirs kept=""
  [ -d "$V2_BOTS/customize" ] || return 0
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    mine="$V2_BOTS/customize/$f"
    theirs="$new/bots/customize/$f"
    if [ -f "$theirs" ] && cmp -s "$mine" "$theirs"; then continue; fi    # same as the new version
    if [ -f "$orig/$f" ] && cmp -s "$mine" "$orig/$f"; then continue; fi # not edited: take the new version
    mkdir -p "$(dirname "$theirs")"
    if [ -f "$theirs" ]; then cp -p "$theirs" "$theirs.new"; fi
    cp -p "$mine" "$theirs"
    kept="$kept $f"
  done <<EOF
$(cd "$V2_BOTS/customize" && find . -type f ! -name '*.new' | sed 's|^\./||')
EOF
  if [ -n "$kept" ]; then
    info "Kept your edited customize files:$kept"
    info "(the new versions are next to them as *.new - compare them for new options)"
  fi
}

update_download() {
  local tmp url="$GITHUB_TARBALL_URL" found new lb rb name moved=""
  tmp="$(mktemp -d "${TMPDIR:-/tmp}/oha-v2-update.XXXXXX")" || { warn "no temp folder - not updating"; return 0; }
  if command -v curl >/dev/null 2>&1; then curl -fsSL --max-time 300 -o "$tmp/src.tar.gz" "$url" 2>/dev/null
  elif command -v wget >/dev/null 2>&1; then wget -q --timeout=300 -O "$tmp/src.tar.gz" "$url" 2>/dev/null
  else false; fi || {
    warn "could not download the latest version - using the version that is here"; rm -rf "$tmp"; return 0; }
  mkdir "$tmp/x"
  (cd "$tmp/x" && tar xzf ../src.tar.gz) 2>/dev/null || { warn "the download is broken - not updating"; rm -rf "$tmp"; return 0; }
  found="$(find "$tmp/x" -mindepth 3 -maxdepth 3 -type f -path '*/bots/bot_generic.lua' | head -n 1)"
  [ -n "$found" ] || { warn "the download has no bots folder - not updating"; rm -rf "$tmp"; return 0; }
  new="$(dirname "$(dirname "$found")")"
  lb="$(read_build < "$V2_BOTS/$BUILD_REL" 2>/dev/null || true)"
  rb="$(read_build < "$new/bots/$BUILD_REL" 2>/dev/null || true)"
  if [ -n "$lb" ] && [ -n "$rb" ] && [ "$rb" -le "$lb" ]; then
    info "Already up to date (build $lb)."; rm -rf "$tmp"; return 0
  fi
  # pristine customize files of the new version, to recognise your edits at the next update
  mkdir -p "$tmp/orig"
  (cd "$new/bots/customize" 2>/dev/null && tar cf - .) | (cd "$tmp/orig" && tar xf -) 2>/dev/null || true
  keep_customize "$new"

  # swap every top-level entry of the download in. Renaming (instead of overwriting) means this running
  # script keeps reading its old file.
  for name in $(cd "$new" && ls -A); do
    if [ -e "$REPO_DIR/$name" ] || [ -L "$REPO_DIR/$name" ]; then
      rm -rf -- "$REPO_DIR/.oha-old-$name"
      if ! mv -- "$REPO_DIR/$name" "$REPO_DIR/.oha-old-$name"; then warn "could not replace $name"; continue; fi
      moved="$moved $name"
    fi
    if ! mv -- "$new/$name" "$REPO_DIR/$name"; then
      warn "could not move the new $name in place - keeping the old one"
      if [ -e "$REPO_DIR/.oha-old-$name" ]; then mv -- "$REPO_DIR/.oha-old-$name" "$REPO_DIR/$name"; fi
    fi
  done
  for name in $moved; do rm -rf -- "$REPO_DIR/.oha-old-$name"; done
  rm -rf -- "$REPO_DIR/.oha-v2-customize-orig"
  mv -- "$tmp/orig" "$REPO_DIR/.oha-v2-customize-orig" 2>/dev/null || true
  rm -rf "$tmp"
  UPDATED=1
  info "Updated to build ${rb:-?} ($(read_date < "$V2_BOTS/$BUILD_REL" 2>/dev/null || echo '?'))."
}

do_update() {
  local before after
  before="$(read_build < "$V2_BOTS/$BUILD_REL" 2>/dev/null || true)"
  echo "Getting the latest OHA v2 from GitHub ($GITHUB_REPO, $GITHUB_BRANCH)"
  if command -v git >/dev/null 2>&1 && git -C "$REPO_DIR" rev-parse --git-dir >/dev/null 2>&1; then
    update_git
  else
    update_download
  fi
  after="$(read_build < "$V2_BOTS/$BUILD_REL" 2>/dev/null || true)"
  if [ -n "$UPDATED" ] && [ "${before:-}" != "${after:-}" ]; then info "Bot scripts: build ${before:-?} -> ${after:-?}"; fi
  if [ -n "$UPDATED" ] && [ -n "$DOTA" ] && is_our_copy; then do_sync; fi
}

copy_bots() {
  # fresh copy of the repo's bots folder into TARGET (TARGET must not exist)
  # (set -e is off when called from an if, so chain the steps)
  mkdir -p "$TARGET" &&
    (cd "$V2_BOTS" && tar cf - .) | (cd "$TARGET" && tar xf -) &&
    echo "$V2_BOTS" > "$TARGET/$COPY_MARKER"
}

do_install() {
  [ -f "$V2_BOTS/bot_generic.lua" ] || die "v2 bots folder not found at $V2_BOTS"
  [ -d "$VSCRIPTS" ] || mkdir -p "$VSCRIPTS"
  [ -w "$VSCRIPTS" ] || die "no write permission for $VSCRIPTS"
  echo "Installing Open Hyper AI v2 ($MODE)"
  info "Dota 2:  $DOTA"
  info "v2 bots: $V2_BOTS"

  if [ "$MODE" = "link" ] && [ "$STEAM_KIND" != "native" ]; then
    warn "$STEAM_KIND Steam usually cannot follow a symlink to $REPO_DIR (outside its sandbox)."
    warn "If the bots don't load, run: $0 uninstall && $0 install --copy"
  fi

  if is_our_link || is_our_copy; then
    info "Already installed: bots is $(describe_target)"
    info "Run '$0 uninstall' first to switch between link and copy mode."
    [ "$MODE" = "copy" ] && is_our_copy && info "Use '$0 sync' to refresh the copy."
    return 0
  fi

  local previous="none"
  if exists "$TARGET"; then
    if exists "$BACKUP"; then
      die "both vscripts/bots and $BACKUP_NAME exist, and bots is not v2.
       Something replaced v2 after it was installed (e.g. the workshop quick-install script).
       Check both folders, then delete or rename one of them manually."
    fi
    if [ -L "$TARGET" ]; then previous="symlink:$(readlink "$TARGET")"; else previous="folder"; fi
    mv "$TARGET" "$BACKUP"
    info "Backed up existing bots ($previous) -> $BACKUP_NAME"
  elif exists "$BACKUP"; then
    info "No bots folder present, keeping the existing $BACKUP_NAME for uninstall."
    previous="(kept earlier backup)"
  fi

  if [ "$MODE" = "copy" ]; then
    copy_bots
  else
    ln -s "$V2_BOTS" "$TARGET"
  fi
  # zip download: remember the customize files as they came, so a later update can tell your edits apart
  if ! git -C "$REPO_DIR" rev-parse --git-dir >/dev/null 2>&1 && [ ! -d "$REPO_DIR/.oha-v2-customize-orig" ] \
     && [ -d "$V2_BOTS/customize" ]; then
    mkdir -p "$REPO_DIR/.oha-v2-customize-orig"
    (cd "$V2_BOTS/customize" && tar cf - .) | (cd "$REPO_DIR/.oha-v2-customize-orig" && tar xf -) 2>/dev/null || true
  fi
  {
    echo "installed=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    echo "mode=$MODE"
    echo "v2_bots=$V2_BOTS"
    echo "previous=$previous"
  } > "$STATE"

  echo ""
  echo "============================================"
  echo "  OHA v2 installed"
  echo "============================================"
  echo "  Lobby: Custom Lobby, Server Location = Local Host,"
  echo "         bot script for both teams = 'Local Dev Script'."
  echo "  Bots are named *.OHA2.  FretBots: sv_cheats 1; script_reload_code bots/fretbots"
  [ "$MODE" = "copy" ] && echo "  After editing the repo run: $0 sync"
  echo "  Uninstall / restore the old script: $0 uninstall"
}

do_sync() {
  if is_our_link; then info "Symlink install - nothing to sync, the game reads the repo directly."; return 0; fi
  is_our_copy || die "vscripts/bots is not a v2 copy install ($(describe_target))"
  local tmp="$VSCRIPTS/.bots.oha-v2-sync.$$"
  mv "$TARGET" "$tmp"
  if copy_bots; then
    rm -rf -- "$tmp"
    info "Copied $V2_BOTS -> $TARGET"
  else
    rm -rf -- "$TARGET"; mv "$tmp" "$TARGET"
    die "copy failed, previous copy restored"
  fi
}

do_uninstall() {
  echo "Uninstalling Open Hyper AI v2"
  if is_our_link; then
    rm -- "$TARGET"
    info "Removed bots -> v2 symlink"
  elif is_our_copy; then
    rm -rf -- "$TARGET"
    info "Removed v2 copy"
  elif exists "$TARGET"; then
    echo "  vscripts/bots is not v2: $(describe_target)" >&2
    if exists "$BACKUP"; then
      echo "  Something replaced v2 after it was installed (e.g. the workshop quick-install script)." >&2
      echo "  Nothing was changed. Your pre-v2 backup is still at: $BACKUP" >&2
    fi
    exit 1
  else
    info "No bots folder present."
  fi

  if exists "$BACKUP"; then
    mv "$BACKUP" "$TARGET"
    info "Restored previous bots from $BACKUP_NAME"
  else
    info "No backup to restore (there was no bots folder before v2)."
  fi
  rm -f -- "$STATE"
  echo "Done. The original script is active again."
}

case "$CMD" in
  install)
    if [ -z "$NO_UPDATE" ]; then
      do_update
      echo ""
      # the installer itself may have changed: let the new one do the actual install
      if [ -n "$UPDATED" ] && [ -f "$REPO_DIR/install/oha-v2.sh" ]; then
        set -- install --no-update
        [ "$MODE" = "copy" ] && set -- "$@" --copy
        [ -n "$DOTA_PATH" ] && set -- "$@" --dota "$DOTA_PATH"
        exec "${BASH:-bash}" "$REPO_DIR/install/oha-v2.sh" "$@"
      fi
    fi
    do_install ;;
  update) do_update ;;
  sync) do_sync ;;
  uninstall) do_uninstall ;;
  status) do_status ;;
  check) do_check ;;
esac
