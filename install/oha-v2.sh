#!/usr/bin/env bash
# Open Hyper AI v2 - installer for Linux / macOS
#
#   ./oha-v2.sh install     link <dota>/game/dota/scripts/vscripts/bots -> this repo's bots/
#   ./oha-v2.sh uninstall   remove the link and restore whatever was there before
#   ./oha-v2.sh status      show what is currently installed
#
# Options:
#   --dota "<path to 'dota 2 beta'>"   skip auto detection (or set DOTA_PATH)
#
# What it does:
#   * The current vscripts/bots (e.g. the workshop OHA copy made by quick-install-oha) is MOVED to
#     vscripts/bots.oha-v2-backup - it is not deleted and the workshop item itself is not touched.
#   * vscripts/bots becomes a symlink to the v2 bots folder, so editing the repo updates the game.
#   * In the lobby pick "Local Dev Script" for the bot teams (the workshop entry would still load the
#     original OHA). FretBots: `sv_cheats 1; script_reload_code bots/fretbots` now loads v2.
#   * uninstall puts the backup back exactly as it was.
#
# No root needed as long as your user owns the Steam folder (the normal case).

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
V2_BOTS="$REPO_DIR/bots"
BACKUP_NAME="bots.oha-v2-backup"
STATE_NAME=".oha-v2-install"

die() { echo "ERROR: $*" >&2; exit 1; }
info() { echo "  $*"; }

DOTA_PATH="${DOTA_PATH:-}"
CMD="${1:-}"
shift || true
while [ $# -gt 0 ]; do
  case "$1" in
    --dota) DOTA_PATH="${2:-}"; shift 2 ;;
    *) die "unknown option: $1" ;;
  esac
done

find_dota() {
  if [ -n "$DOTA_PATH" ]; then
    [ -d "$DOTA_PATH/game/dota" ] || die "'$DOTA_PATH' does not look like a 'dota 2 beta' folder"
    echo "$DOTA_PATH"; return
  fi
  local roots=(
    "$HOME/.local/share/Steam"
    "$HOME/.steam/steam"
    "$HOME/.steam/root"
    "$HOME/.steam/debian-installation"
    "$HOME/.var/app/com.valvesoftware.Steam/.local/share/Steam"
    "$HOME/snap/steam/common/.local/share/Steam"
    "$HOME/Library/Application Support/Steam"
  )
  local libs=()
  for r in "${roots[@]}"; do
    [ -d "$r/steamapps" ] || continue
    libs+=("$r")
    local vdf="$r/steamapps/libraryfolders.vdf"
    if [ -f "$vdf" ]; then
      while IFS= read -r p; do libs+=("$p"); done < <(sed -n 's/^[[:space:]]*"path"[[:space:]]*"\(.*\)"[[:space:]]*$/\1/p' "$vdf" | sed 's/\\\\/\\/g')
    fi
  done
  for l in "${libs[@]}"; do
    if [ -d "$l/steamapps/common/dota 2 beta/game/dota" ]; then
      echo "$l/steamapps/common/dota 2 beta"; return
    fi
  done
  die "Dota 2 not found. Pass --dota \"/path/to/steamapps/common/dota 2 beta\""
}

DOTA="$(find_dota)"
VSCRIPTS="$DOTA/game/dota/scripts/vscripts"
TARGET="$VSCRIPTS/bots"
BACKUP="$VSCRIPTS/$BACKUP_NAME"
STATE="$VSCRIPTS/$STATE_NAME"

is_our_link() {
  [ -L "$TARGET" ] && [ "$(readlink -f "$TARGET")" = "$(readlink -f "$V2_BOTS")" ]
}

do_status() {
  echo "Dota 2:    $DOTA"
  echo "vscripts:  $VSCRIPTS"
  if is_our_link; then
    echo "bots:      -> $(readlink "$TARGET")   (OHA v2 INSTALLED)"
  elif [ -L "$TARGET" ]; then
    echo "bots:      -> $(readlink "$TARGET")   (some other symlink)"
  elif [ -d "$TARGET" ]; then
    echo "bots:      folder (not v2)"
  else
    echo "bots:      (none)"
  fi
  if [ -e "$BACKUP" ] || [ -L "$BACKUP" ]; then echo "backup:    $BACKUP"; fi
  if [ -f "$STATE" ]; then echo "state:"; sed 's/^/           /' "$STATE"; fi
}

do_install() {
  [ -f "$V2_BOTS/bot_generic.lua" ] || die "v2 bots folder not found at $V2_BOTS"
  mkdir -p "$VSCRIPTS"
  echo "Installing Open Hyper AI v2"
  info "Dota 2:  $DOTA"
  info "v2 bots: $V2_BOTS"

  if is_our_link; then
    info "Already installed (bots -> v2). Nothing to do."
    return
  fi

  local previous="none"
  if [ -e "$TARGET" ] || [ -L "$TARGET" ]; then
    if [ -e "$BACKUP" ] || [ -L "$BACKUP" ]; then
      die "$BACKUP already exists. Run '$0 uninstall' first or move it away manually."
    fi
    if [ -L "$TARGET" ]; then previous="symlink:$(readlink "$TARGET")"; else previous="folder"; fi
    mv "$TARGET" "$BACKUP"
    info "Backed up existing bots ($previous) -> $BACKUP_NAME"
  fi

  ln -s "$V2_BOTS" "$TARGET"
  {
    echo "installed=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    echo "v2_bots=$V2_BOTS"
    echo "previous=$previous"
  } > "$STATE"

  echo ""
  echo "============================================"
  echo "  OHA v2 installed"
  echo "============================================"
  echo "  Lobby: Custom Lobby, Server Location = Local Host,"
  echo "         bot script for both teams = 'Local Dev Script'."
  echo "  Bots are named *.OHA.  FretBots: sv_cheats 1; script_reload_code bots/fretbots"
  echo "  Uninstall / restore the old script: $0 uninstall"
}

do_uninstall() {
  echo "Uninstalling Open Hyper AI v2"
  if [ -L "$TARGET" ]; then
    if is_our_link; then
      rm "$TARGET"
      info "Removed bots -> v2 link"
    else
      die "vscripts/bots is a symlink to something else ($(readlink "$TARGET")); leaving it alone."
    fi
  elif [ -e "$TARGET" ]; then
    die "vscripts/bots is a real folder, not the v2 link; leaving it alone."
  else
    info "No bots link present."
  fi

  if [ -e "$BACKUP" ] || [ -L "$BACKUP" ]; then
    mv "$BACKUP" "$TARGET"
    info "Restored previous bots from $BACKUP_NAME"
  else
    info "No backup to restore (there was no bots folder before v2)."
  fi
  rm -f "$STATE"
  echo "Done. The original script is active again."
}

case "$CMD" in
  install) do_install ;;
  uninstall) do_uninstall ;;
  status) do_status ;;
  *) echo "usage: $0 install|uninstall|status [--dota <path>]"; exit 2 ;;
esac
