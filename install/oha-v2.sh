#!/usr/bin/env bash
# Open Hyper AI v2 - installer for Linux / macOS
#
#   ./oha-v2.sh install [--copy]   install v2 into <dota>/game/dota/scripts/vscripts/bots
#   ./oha-v2.sh sync               re-copy the repo into vscripts/bots (only for --copy installs)
#   ./oha-v2.sh uninstall          remove v2 and restore whatever was there before
#   ./oha-v2.sh status             show what is currently installed
#
# Options:
#   --dota "<path to 'dota 2 beta'>"   skip auto detection (or set DOTA_PATH)
#   --copy                             copy the files instead of symlinking (use this for Flatpak/Snap
#                                      Steam, which cannot see files outside its sandbox)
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

DOTA_PATH="${DOTA_PATH:-}"
MODE="link"
CMD="${1:-}"
[ $# -gt 0 ] && shift
while [ $# -gt 0 ]; do
  case "$1" in
    --dota) [ $# -ge 2 ] || die "--dota needs a path"; DOTA_PATH="$2"; shift 2 ;;
    --copy) MODE="copy"; shift ;;
    -h|--help) CMD="help"; shift ;;
    *) die "unknown option: $1" ;;
  esac
done

case "$CMD" in
  install|uninstall|status|sync) ;;
  *) echo "usage: $0 install [--copy] | sync | uninstall | status   [--dota <path>]"; exit 2 ;;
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

DOTA="$(find_dota)"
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
}

copy_bots() {
  # fresh copy of the repo's bots folder into TARGET (TARGET must not exist)
  mkdir -p "$TARGET"
  (cd "$V2_BOTS" && tar cf - .) | (cd "$TARGET" && tar xf -)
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
  install) do_install ;;
  sync) do_sync ;;
  uninstall) do_uninstall ;;
  status) do_status ;;
esac
