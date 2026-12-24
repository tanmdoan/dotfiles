#!/bin/bash

set -euo pipefail

# Apps rewrite some deployed files in place (Claude Code saves settings.json,
# lazy.nvim updates lazy-lock.json), which replaces dotter's symlink with a
# regular file. dotter skips a target that isn't its symlink, so before each
# deploy copy those edits back into the repo, then remove the target for dotter
# to relink. Review and commit the result with `git diff`.
#
# dotter runs a rendered copy of this hook from .dotter/cache, so find the repo
# through the working directory (dotter must run from the repo root), and keep
# handlebars syntax out of this file.
REPO="$PWD"
if [ ! -f "$REPO/.dotter/global.toml" ]; then
  echo "pre_deploy: run dotter from the dotfiles repo root" >&2
  exit 1
fi

# Strict JSON: deep-merge live into repo. Live wins on shared keys, repo-only
# keys stay, and arrays are replaced whole.
merge_json_back() {
  local source="$REPO/$1" target="$2"
  [ -f "$target" ] && [ ! -L "$target" ] || return 0

  if ! command -v jq >/dev/null 2>&1; then
    echo "pre_deploy: jq is required to merge $target back into $1" >&2
    exit 1
  fi

  local merged
  merged="$(mktemp)"
  jq -s '.[0] * .[1]' "$source" "$target" >"$merged"
  # Write through the existing file to keep its mode (mktemp makes it 0600).
  cat "$merged" >"$source"
  rm "$merged"
  rm "$target"
  echo "pre_deploy: merged $target into $1"
}

# Anything else (JSONC, lockfiles): the live copy replaces the repo copy.
copy_back() {
  local source="$REPO/$1" target="$2"
  [ -f "$target" ] && [ ! -L "$target" ] || return 0

  cp "$target" "$source"
  rm "$target"
  echo "pre_deploy: copied $target into $1"
}

merge_json_back .claude/settings.json ~/.claude/settings.json
merge_json_back .claude/keybindings.json ~/.claude/keybindings.json
copy_back zed/settings.json ~/.config/zed/settings.json
copy_back zed/keymap.json ~/.config/zed/keymap.json
copy_back nvim/lazy-lock.json ~/.config/nvim/lazy-lock.json
