#!/bin/bash
# Run `dotter deploy` for each profile (work, personal) against a throwaway HOME
# and a throwaway copy of the repo, with brew stubbed, so nothing on the real
# machine changes.
#
# Usage: scripts/test-deploy.sh [--keep]

set -euo pipefail

KEEP=0
[ "${1:-}" = "--keep" ] && KEEP=1

REAL_HOME="$HOME"
REPO="$(cd "$(dirname "$0")/.." && pwd)"
SANDBOX="$(mktemp -d "${TMPDIR:-/tmp}/dotfiles-test.XXXXXX")"
STUBS="$SANDBOX/stubs"
STUB_LOG="$SANDBOX/stub-calls.log"
# profiles/work is gitignored, so a clone without it (e.g. a personal machine) tests
# only the profiles whose directory is present.
PROFILES=()
for p in work personal; do
  [ -d "$REPO/profiles/$p" ] && PROFILES+=("$p")
done

if [ "$SANDBOX" = "$REAL_HOME" ] || [ -z "$SANDBOX" ]; then
  echo "refusing to run: sandbox resolves to the real home" >&2
  exit 1
fi

cleanup() {
  if [ "$KEEP" = 1 ]; then
    echo "kept sandbox: $SANDBOX"
  else
    rm -rf "$SANDBOX"
  fi
}
trap cleanup EXIT

mkdir -p "$STUBS"

repo_fingerprint() {
  { git -C "$REPO" status --porcelain=v1; git -C "$REPO" diff; } | shasum
}
REPO_BEFORE="$(repo_fingerprint)"

cat >"$STUBS/brew" <<EOF
#!/bin/bash
if [ "\$1" = "--prefix" ]; then
  echo "$SANDBOX/brew-prefix"
  exit 0
fi
echo "brew \$*" >>"$STUB_LOG"
[ -e "$SANDBOX/brew-fails" ] && exit 1
exit 0
EOF
chmod +x "$STUBS/brew"

cat >"$STUBS/mise" <<EOF
#!/bin/bash
echo "mise \$*" >>"$STUB_LOG"
[ -e "$SANDBOX/mise-fails" ] && exit 1
exit 0
EOF
chmod +x "$STUBS/mise"

# Only dotter and jq are exposed from the real machine, so nothing else
# (notably the real brew) can be reached from inside the sandbox.
TOOLS="$SANDBOX/tools"
mkdir -p "$TOOLS"
ln -s "$(command -v dotter)" "$TOOLS/dotter"
ln -s "$(command -v jq)" "$TOOLS/jq"

# Per-run knobs: whether the stub brew is on PATH, and where post_deploy looks
# for brew when it is not.
STUB_PATH="$STUBS:"
BREW_PREFIXES_FOR_RUN="$SANDBOX/no-such-prefix"

# Set per profile by setup_profile.
PROFILE="" FAKE_HOME="" WORK=""

run_dotter() {
  (
    cd "$WORK"
    env -i \
      HOME="$FAKE_HOME" \
      PATH="$STUB_PATH$TOOLS:/usr/bin:/bin:/usr/sbin:/sbin" \
      BREW_PREFIXES="$BREW_PREFIXES_FOR_RUN" \
      TERM="${TERM:-xterm}" \
      dotter deploy -v -y "$@" </dev/null
  )
}

failures=0
check() {
  local desc="$1"
  shift
  if "$@" >/dev/null 2>&1; then
    echo "  ok    $desc"
  else
    echo "  FAIL  $desc"
    failures=$((failures + 1))
  fi
}

setup_profile() {
  PROFILE="$1"
  FAKE_HOME="$SANDBOX/$PROFILE/home"
  WORK="$SANDBOX/$PROFILE/repo"
  mkdir -p "$FAKE_HOME"
  # Copy the working tree (committed and uncommitted). pre_deploy writes back into
  # the repo and dotter writes .dotter/cache*, so the real repo must stay untouched.
  rsync -a --exclude .git --exclude '.dotter/cache' --exclude '.dotter/cache.toml' \
    --exclude '.dotter/local.toml' "$REPO/" "$WORK/"
  printf 'packages = ["%s"]\n\n[files]\n\n[variables]\n' "$PROFILE" >"$WORK/.dotter/local.toml"
}

LEAK_PATTERN='ai-gateway|aicodemetricsd|apiKeyHelper|homebase|pioneer'

test_profile() {
  setup_profile "$1"
  local other
  [ "$PROFILE" = work ] && other=personal || other=work

  echo
  echo "################ profile: $PROFILE ################"
  echo
  echo "== 1. fresh deploy; HOME already holds files from a work setup script =="
  printf 'export FAKE=1\n' >"$FAKE_HOME/.zshrc"
  printf '[user]\n\tname = Work Person\n\temail = work@example.com\n' >"$FAKE_HOME/.gitconfig"
  mkdir -p "$FAKE_HOME/.config/nvim"
  printf -- '-- preexisting\n' >"$FAKE_HOME/.config/nvim/init.lua"
  mkdir -p "$SANDBOX/brew-prefix/bin" "$FAKE_HOME/.local/bin" "$FAKE_HOME/.bun/bin"
  printf '#!/bin/sh\necho brew-agy\n' >"$SANDBOX/brew-prefix/bin/agy"
  printf '#!/bin/sh\necho brew-codex\n' >"$SANDBOX/brew-prefix/bin/codex"
  printf '#!/bin/sh\necho brew-linked\n' >"$SANDBOX/brew-prefix/bin/linked-tool"
  chmod +x "$SANDBOX/brew-prefix/bin/agy" "$SANDBOX/brew-prefix/bin/codex" "$SANDBOX/brew-prefix/bin/linked-tool"
  printf '#!/bin/sh\necho manual-agy\n' >"$FAKE_HOME/.local/bin/agy"
  printf '#!/bin/sh\necho manual-rex\n' >"$FAKE_HOME/.local/bin/rex"
  printf '#!/bin/sh\necho bun-codex\n' >"$FAKE_HOME/.bun/bin/codex"
  chmod +x "$FAKE_HOME/.local/bin/agy" "$FAKE_HOME/.local/bin/rex" "$FAKE_HOME/.bun/bin/codex"
  ln -s "$SANDBOX/brew-prefix/bin/linked-tool" "$FAKE_HOME/.local/bin/linked-tool"
  run_dotter

  echo
  echo "== 2. checks =="
  "$WORK/scripts/mappings.sh" "$WORK/.dotter/global.toml" "$PROFILE" >"$SANDBOX/$PROFILE/mappings.tsv"
  check "mappings for $PROFILE were parsed" test -s "$SANDBOX/$PROFILE/mappings.tsv"

  local src target type
  while IFS=$'\t' read -r src target type; do
    target="${target#\~/}"
    check "$target exists" test -e "$FAKE_HOME/$target"
    if [ "$type" = template ]; then
      check "$target is a rendered regular file" test -f "$FAKE_HOME/$target" -a ! -L "$FAKE_HOME/$target"
    elif [ -d "$WORK/$src" ]; then
      check "$target has one symlink per repo file, and no stray regular files" bash -c \
        "[ \"\$(find '$FAKE_HOME/$target' -type l | wc -l | tr -d ' ')\" = \"\$(find '$WORK/$src' -type f | wc -l | tr -d ' ')\" ] \
          && ! find '$FAKE_HOME/$target' -type f ! -name '*.pre-dotter.bak*' | grep -q ."
    else
      check "$target links into the sandbox repo" bash -c \
        "[ \"\$(readlink -f '$FAKE_HOME/$target')\" = \"\$(readlink -f '$WORK/$src')\" ]"
    fi
  done <"$SANDBOX/$PROFILE/mappings.tsv"

  check "~/.agents/skills -> ~/.claude/skills" bash -c "[ \"\$(readlink '$FAKE_HOME/.agents/skills')\" = '$FAKE_HOME/.claude/skills' ]"
  check "~/.zshrc sources ~/.zshrc.local" grep -qF '.zshrc.local' "$FAKE_HOME/.zshrc"
  check "brew bundle ran (stubbed) against the sandbox Brewfile" grep -qF "brew bundle --file=$FAKE_HOME/Brewfile" "$STUB_LOG"
  check "mise install ran (stubbed)" grep -qF "mise install --yes" "$STUB_LOG"
  check "Brewfile is valid Ruby" ruby -c "$WORK/Brewfile"
  check "work .gitconfig carried into ~/.gitconfig.local" grep -q work@example.com "$FAKE_HOME/.gitconfig.local"
  check "work .gitconfig backed up" bash -c "grep -q work@example.com '$FAKE_HOME'/.gitconfig.pre-dotter.bak*"
  check "pre-existing nvim/init.lua backed up" bash -c "grep -q preexisting '$FAKE_HOME'/.config/nvim/init.lua.pre-dotter.bak*"
  check "pre-existing files did not stop the repo versions deploying" test -L "$FAKE_HOME/.gitconfig" -a -L "$FAKE_HOME/.config/nvim/init.lua"
  check "shadowed ~/.local/bin/agy moved aside for Homebrew" test ! -e "$FAKE_HOME/.local/bin/agy" -a -x "$FAKE_HOME/.local/state/dotfiles/shadowed-bins/agy"
  check "shadowed ~/.bun/bin/codex moved aside for Homebrew" test ! -e "$FAKE_HOME/.bun/bin/codex" -a -x "$FAKE_HOME/.local/state/dotfiles/shadowed-bins/codex"
  check "non-Homebrew ~/.local/bin/rex kept untouched" test -x "$FAKE_HOME/.local/bin/rex"
  check "symlink pointing to Homebrew binary kept untouched" test -L "$FAKE_HOME/.local/bin/linked-tool"

  echo
  echo "== 2b. profile isolation =="
  check "settings.json is a generated regular file" test -f "$FAKE_HOME/.claude/settings.json" -a ! -L "$FAKE_HOME/.claude/settings.json"
  check "shared skill deployed" test -e "$FAKE_HOME/.claude/skills/efficient-fable/SKILL.md"
  check "shared settings deployed" jq -e '.editorMode == "vim"' "$FAKE_HOME/.claude/settings.json"
  check "gemini CLI settings deployed" jq -e '.editorMode == "vim"' "$FAKE_HOME/.gemini/antigravity-cli/settings.json"
  if [ "$PROFILE" = work ]; then
    check "work skill deployed" test -e "$FAKE_HOME/.claude/skills/pr-it/SKILL.md"
    check "work gateway settings deployed" jq -e '.apiKeyHelper and .hooks and .model and .env.ANTHROPIC_BASE_URL' "$FAKE_HOME/.claude/settings.json"
    check "work handoffs line rendered into CLAUDE.md" grep -q homebase "$FAKE_HOME/.claude/CLAUDE.md"
    check "work handoffs line rendered into GEMINI.md" grep -q homebase "$FAKE_HOME/.gemini/GEMINI.md"
    check "work handoffs line rendered into AGENTS.md" grep -q homebase "$FAKE_HOME/.codex/AGENTS.md" "$FAKE_HOME/.agents/AGENTS.md"
    check "work shell config deployed" test -e "$FAKE_HOME/.9to5rc"
  else
    check "no work skill on personal" test ! -e "$FAKE_HOME/.claude/skills/pr-it"
    check "no work shell config on personal" test ! -e "$FAKE_HOME/.9to5rc"
    # find -L: BSD grep -R does not follow file symlinks, which would make this vacuous.
    check "no work-only text anywhere in the personal home" bash -c \
      "[ -z \"\$(find -L '$FAKE_HOME' -type f ! -name '*.pre-dotter.bak*' ! -name .gitconfig.local -print0 | xargs -0 /usr/bin/grep -IlE '$LEAK_PATTERN')\" ]"
  fi

  echo
  echo "== 3. settings routing: live edits go back to the base or the overlay =="
  local live="$FAKE_HOME/.claude/settings.json"
  local base="$WORK/claude/settings.base.json"
  local overlay="$WORK/profiles/$PROFILE/claude/settings.json"
  if [ "$PROFILE" = personal ] && [ -f "$WORK/profiles/work/claude/settings.json" ]; then
    # A home that previously ran the work profile still holds work keys.
    jq -s '.[0] * .[1]' "$base" "$WORK/profiles/work/claude/settings.json" >"$live.seed"
    mv "$live.seed" "$live"
  fi
  rm -f "$live.tmp"
  jq '.theme = "sandbox-theme" | .newSharedKey = true | .model = "sandbox-model"' "$live" >"$live.tmp"
  mv "$live.tmp" "$live"
  run_dotter >"$SANDBOX/$PROFILE/route.log" 2>&1
  check "edit to a shared key landed in the base" jq -e '.theme == "sandbox-theme" and .newSharedKey == true' "$base"
  check "the new shared key was reported" grep -qF newSharedKey "$SANDBOX/$PROFILE/route.log"
  if [ -d "$WORK/profiles/work" ]; then
    check "the base never holds work-owned keys" jq -e '(has("apiKeyHelper") or has("hooks") or has("model") or (.env | has("ANTHROPIC_BASE_URL"))) | not' "$base"
  fi
  if [ "$PROFILE" = work ]; then
    check "edit to an overlay-owned key landed in the overlay" jq -e '.model == "sandbox-model"' "$overlay"
    check "overlay keeps its gateway settings" jq -e '.apiKeyHelper and .hooks' "$overlay"
  else
    check "work-owned edits were dropped, not kept in the personal overlay" jq -e '. == {}' "$overlay"
    check "composed settings hold no work-only text" bash -c "! grep -qE '$LEAK_PATTERN' '$live'"
  fi
  check "composed settings reflect the routed base" jq -e '.theme == "sandbox-theme"' "$live"
  check "other profile's overlay was not touched" jq -e '. == {}' "$WORK/profiles/personal/claude/settings.json" 2>/dev/null \
    || [ "$PROFILE" = personal ]
  check "real repo unchanged by the deploy" test "$REPO_BEFORE" = "$(repo_fingerprint)"

  echo
  echo "== 4. idempotency =="
  local before after
  before="$(find "$FAKE_HOME" -type l -exec readlink {} + | sort | shasum)$(shasum <"$live")"
  run_dotter >/dev/null 2>&1
  after="$(find "$FAKE_HOME" -type l -exec readlink {} + | sort | shasum)$(shasum <"$live")"
  check "second deploy leaves the same symlinks and settings" test "$before" = "$after"
  check "no backup files accumulate on redeploy" bash -c \
    "[ \"\$(find '$FAKE_HOME' -name '*.pre-dotter.bak.*' | wc -l | tr -d ' ')\" = 0 ]"

  echo
  echo "== 5. brew bundle failure must fail the deploy but not skip other hook steps =="
  touch "$SANDBOX/brew-fails"
  rm -f "$FAKE_HOME/.agents/skills"
  if run_dotter >"$SANDBOX/$PROFILE/brew-fail.log" 2>&1; then
    check "deploy fails when brew bundle fails" false
  else
    check "deploy fails when brew bundle fails" grep -qF "'brew bundle' failed" "$SANDBOX/$PROFILE/brew-fail.log"
  fi
  check "skills mirror still created despite brew failure" test -L "$FAKE_HOME/.agents/skills"
  rm -f "$SANDBOX/brew-fails"

  echo
  echo "== 6. brew installed but not on PATH (fresh Homebrew): post_deploy must find it =="
  mkdir -p "$SANDBOX/prefix/bin"
  cat >"$SANDBOX/prefix/bin/brew" <<EOF
#!/bin/bash
if [ "\$1" = shellenv ]; then
  echo 'export PATH="$SANDBOX/prefix/bin:\$PATH"'
  exit 0
fi
if [ "\$1" = "--prefix" ]; then
  echo "$SANDBOX/prefix"
  exit 0
fi
echo "prefix-brew \$*" >>"$STUB_LOG"
exit 0
EOF
  chmod +x "$SANDBOX/prefix/bin/brew"
  STUB_PATH=""
  BREW_PREFIXES_FOR_RUN="$SANDBOX/prefix"
  run_dotter >"$SANDBOX/$PROFILE/brew-prefix.log" 2>&1
  check "brew found via its install prefix and bundle ran" grep -qF "prefix-brew bundle --file=$FAKE_HOME/Brewfile" "$STUB_LOG"

  echo
  echo "== 7. brew missing entirely, and no ~/.zshrc yet =="
  BREW_PREFIXES_FOR_RUN="$SANDBOX/no-such-prefix"
  rm -f "$FAKE_HOME/.zshrc"
  if run_dotter >"$SANDBOX/$PROFILE/no-brew.log" 2>&1; then
    check "deploy fails with a clear message when brew is missing" false
  else
    check "deploy fails with a clear message when brew is missing" grep -qF "brew not found" "$SANDBOX/$PROFILE/no-brew.log"
  fi
  check "missing ~/.zshrc only warns" grep -qF "~/.zshrc not found yet" "$SANDBOX/$PROFILE/no-brew.log"
  STUB_PATH="$STUBS:"
}

echo "== 0. mapping parser covers every mapping in global.toml =="
M="$REPO/scripts/mappings.sh"
G="$REPO/.dotter/global.toml"
total="$(grep -c '^"' "$G")"
parsed=$(( $("$M" "$G" work | wc -l) + $("$M" "$G" personal | wc -l) - $("$M" "$G" none | wc -l) ))
check "work + personal - shared == all $total mappings" test "$total" -gt 0 -a "$parsed" = "$total"
for p in "${PROFILES[@]}"; do
  check "profiles/$p has claude/owns.json and claude/settings.json" \
    test -f "$REPO/profiles/$p/claude/owns.json" -a -f "$REPO/profiles/$p/claude/settings.json"
done

for p in "${PROFILES[@]}"; do
  test_profile "$p"
done

echo
echo "== 8. profile selection errors =="
WORK="$SANDBOX/${PROFILES[0]}/repo"
FAKE_HOME="$SANDBOX/${PROFILES[0]}/home"
printf 'packages = ["work", "personal"]\n' >"$WORK/.dotter/local.toml"
[ "${#PROFILES[@]}" -gt 1 ] && check "two profiles selected is rejected" bash -c "! REPO='$WORK' '$WORK/scripts/active-profile.sh'"
printf 'packages = ["base"]\n' >"$WORK/.dotter/local.toml"
check "no profile selected is rejected" bash -c "! REPO='$WORK' '$WORK/scripts/active-profile.sh'"
rm "$WORK/.dotter/local.toml"
if run_dotter >"$SANDBOX/no-local.log" 2>&1; then
  check "deploy without local.toml fails" false
else
  check "deploy without local.toml fails and names the file" grep -qF "local.toml" "$SANDBOX/no-local.log"
fi

echo
echo "== stub calls =="
sort "$STUB_LOG" | uniq -c

echo
if [ "$failures" -eq 0 ]; then
  echo "all checks passed"
else
  echo "$failures check(s) failed"
  exit 1
fi
