#!/bin/bash
# Move executables in user-local bin dirs aside when the same command is
# installed by Homebrew, so Homebrew-managed binaries are not shadowed by older
# manual installs.
#
# Usage: cleanup-shadowed-bins.sh [--dry-run]
# Env:
#   SHADOW_BIN_DIRS          colon-separated dirs to scan (default: ~/.local/bin:~/.bun/bin)
#   BREW_BIN_DIR             Homebrew bin dir (default: "$(brew --prefix)/bin")
#   SHADOWED_BIN_BACKUP_DIR  backup destination (default: ~/.local/state/dotfiles/shadowed-bins)
set -euo pipefail

DRY_RUN=0
if [ "${1:-}" = "--dry-run" ]; then
  DRY_RUN=1
elif [ "$#" -gt 0 ]; then
  echo "usage: cleanup-shadowed-bins.sh [--dry-run]" >&2
  exit 1
fi

SHADOW_BIN_DIRS="${SHADOW_BIN_DIRS:-$HOME/.local/bin:$HOME/.bun/bin}"
BACKUP_DIR="${SHADOWED_BIN_BACKUP_DIR:-$HOME/.local/state/dotfiles/shadowed-bins}"

if [ -n "${BREW_BIN_DIR:-}" ]; then
  BREW_BIN="$BREW_BIN_DIR"
elif command -v brew >/dev/null 2>&1; then
  BREW_BIN="$(brew --prefix)/bin"
else
  exit 0
fi

[ -d "$BREW_BIN" ] || exit 0

IFS=':' read -r -a dirs <<<"$SHADOW_BIN_DIRS"
shopt -s nullglob
for dir in "${dirs[@]}"; do
  [ -n "$dir" ] && [ -d "$dir" ] || continue
  for local_path in "$dir"/*; do
    [ ! -d "$local_path" ] && [ -x "$local_path" ] || continue
    name="$(basename "$local_path")"
    brew_path="$BREW_BIN/$name"
    [ ! -d "$brew_path" ] && [ -x "$brew_path" ] || continue
    [ "$local_path" -ef "$brew_path" ] && continue

    if [ "$DRY_RUN" = 1 ]; then
      echo "cleanup-shadowed-bins (dry-run): would move $local_path (shadowed $brew_path)"
      continue
    fi

    mkdir -p "$BACKUP_DIR"
    backup="$BACKUP_DIR/$name"
    if [ -e "$backup" ] || [ -L "$backup" ]; then
      backup="$backup.$(date +%s)"
    fi
    mv "$local_path" "$backup"
    echo "cleanup-shadowed-bins: moved $local_path -> $backup (shadowed $brew_path)"
  done
done
