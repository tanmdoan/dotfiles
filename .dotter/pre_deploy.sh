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

export REPO
PROFILE="$("$REPO/scripts/active-profile.sh")"
echo "pre_deploy: profile $PROFILE"

# Strict JSON: deep-merge live into repo. Live wins on shared keys, repo-only
# keys stay, and arrays are replaced whole.
merge_json_back() {
  local source="$REPO/$1" target="$2"
  [ -f "$target" ] && [ ! -L "$target" ] || return 0
  [ "$source" -ef "$target" ] && return 0

  if ! command -v jq >/dev/null 2>&1; then
    echo "pre_deploy: jq is required to merge $target back into $1 (macOS 15+ ships it; otherwise: brew install jq)" >&2
    exit 1
  fi

  local merged
  merged="$(mktemp)"
  if ! jq -s '.[0] * .[1]' "$source" "$target" >"$merged"; then
    rm -f "$merged"
    echo "pre_deploy: $target is not valid JSON; fix or delete it, then re-run" >&2
    exit 1
  fi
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
  [ "$source" -ef "$target" ] && return 0

  cp "$target" "$source"
  rm "$target"
  echo "pre_deploy: copied $target into $1"
}

# A target that exists as a regular file makes dotter skip it. Files placed by
# another setup script (e.g. a work ~/.gitconfig) are moved aside so the repo
# version wins, and nothing is lost.
backup_one() {
  local source="$1" target="$2"
  [ -e "$target" ] && [ ! -L "$target" ] || return 0
  # A parent directory symlinked into the repo makes the target the repo file itself.
  [ "$source" -ef "$target" ] && return 0

  if cmp -s "$source" "$target"; then
    rm "$target"
    return 0
  fi

  local backup="$target.pre-dotter.bak"
  [ -e "$backup" ] && backup="$backup.$(date +%s)"
  mv "$target" "$backup"
  echo "pre_deploy: moved existing $target to $backup"
}

backup_unmanaged() {
  local source="$REPO/$1" target="${2/#\~/$HOME}" file
  if [ -d "$source" ]; then
    while IFS= read -r file; do
      backup_one "$file" "$target/${file#"$source"/}"
    done < <(find "$source" -type f)
  else
    backup_one "$source" "$target"
  fi
}

# The repo .gitconfig includes ~/.gitconfig.local last for machine-specific
# values (work email). Carry an existing standalone .gitconfig over to it so
# those values keep applying.
if [ -f ~/.gitconfig ] && [ ! -L ~/.gitconfig ] && [ ! -e ~/.gitconfig.local ] \
  && ! cmp -s "$REPO/.gitconfig" ~/.gitconfig; then
  cp ~/.gitconfig ~/.gitconfig.local
  echo "pre_deploy: copied existing ~/.gitconfig to ~/.gitconfig.local"
fi

"$REPO/scripts/claude-settings.sh" split "$PROFILE"
merge_json_back .claude/keybindings.json ~/.claude/keybindings.json
merge_json_back .gemini/antigravity-cli/settings.json ~/.gemini/antigravity-cli/settings.json
copy_back zed/settings.json ~/.config/zed/settings.json
copy_back zed/keymap.json ~/.config/zed/keymap.json
copy_back nvim/lazy-lock.json ~/.config/nvim/lazy-lock.json
copy_back mise/config.toml ~/.config/mise/config.toml
copy_back karabiner.json ~/.config/karabiner/karabiner.json

# Templates are rendered into regular files that dotter tracks itself, so a
# rendered target must not be treated as foreign. Only files dotter does not
# own, and that differ from the repo, get moved aside.
while IFS=$'\t' read -r source target type; do
  [ -n "$source" ] || continue
  [ "$type" = template ] && continue
  backup_unmanaged "$source" "$target"
done < <("$REPO/scripts/mappings.sh" "$REPO/.dotter/global.toml" "$PROFILE")
