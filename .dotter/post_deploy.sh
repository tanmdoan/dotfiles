#!/bin/bash

set -uo pipefail

# dotter runs hooks from the repo root.
REPO="$PWD"
export REPO
PROFILE="$("$REPO/scripts/active-profile.sh")" || exit 1

"$REPO/scripts/claude-settings.sh" compose "$PROFILE" || exit 1

# Keep ~/.agents/skills mirrored to the dotter-managed ~/.claude/skills so the
# Vercel agent-skill runtime and Claude Code see the same repo-sourced skills.
# Repo is the source of truth; this only points the folder, it never writes skills.
CLAUDE_SKILLS="$HOME/.claude/skills"
AGENTS_SKILLS="$HOME/.agents/skills"

mkdir -p "$HOME/.agents"

if [ -L "$AGENTS_SKILLS" ]; then
  [ "$(readlink "$AGENTS_SKILLS")" = "$CLAUDE_SKILLS" ] || ln -sfn "$CLAUDE_SKILLS" "$AGENTS_SKILLS"
elif [ -e "$AGENTS_SKILLS" ]; then
  mv "$AGENTS_SKILLS" "$AGENTS_SKILLS.pre-symlink.bak.$(date +%s)"
  ln -s "$CLAUDE_SKILLS" "$AGENTS_SKILLS"
else
  ln -s "$CLAUDE_SKILLS" "$AGENTS_SKILLS"
fi

# ~/.zshrc is owned by the work setup script, so dotter doesn't manage it. Once it
# exists, ensure it sources our personal config (idempotent — safe to re-run).
ZSHRC="$HOME/.zshrc"
if [ -f "$ZSHRC" ]; then
  if ! grep -qF '.zshrc.local' "$ZSHRC"; then
    printf '\n# load personal dotfiles config (added by dotfiles post_deploy)\n[[ -f ~/.zshrc.local ]] && source ~/.zshrc.local\n' >> "$ZSHRC"
    echo "Wired ~/.zshrc.local into ~/.zshrc"
  fi
else
  echo "⚠️  ~/.zshrc not found yet — after your work setup script creates it, re-run 'dotter deploy' to wire in ~/.zshrc.local"
fi

# Runs last and reports its own status: a failed bundle must not skip the steps
# above, but it must still fail the deploy instead of passing silently.
# Right after Homebrew installs, brew is often not on PATH yet.
if ! command -v brew >/dev/null 2>&1; then
  for prefix in ${BREW_PREFIXES:-/opt/homebrew /usr/local}; do
    if [ -x "$prefix/bin/brew" ]; then
      eval "$("$prefix/bin/brew" shellenv)"
      break
    fi
  done
fi

if ! command -v brew >/dev/null 2>&1; then
  echo "post_deploy: brew not found — install Homebrew, then re-run 'dotter deploy'" >&2
  exit 1
fi

if ! brew bundle --file="$HOME/Brewfile"; then
  echo "post_deploy: 'brew bundle' failed — fix the error above and re-run 'dotter deploy'" >&2
  exit 1
fi

"$REPO/scripts/cleanup-shadowed-bins.sh" || exit 1

if command -v mise >/dev/null 2>&1; then
  if ! (cd "$HOME" && mise install --yes); then
    echo "post_deploy: 'mise install' failed — fix the error above and re-run 'dotter deploy'" >&2
    exit 1
  fi
fi
