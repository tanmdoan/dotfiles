#!/bin/bash
# Dry-run `dotter deploy` against a throwaway HOME and a throwaway copy of the
# repo, with brew stubbed, so nothing on the real machine changes.
#
# Usage: scripts/test-deploy.sh [--keep]

set -euo pipefail

KEEP=0
[ "${1:-}" = "--keep" ] && KEEP=1

REAL_HOME="$HOME"
REPO="$(cd "$(dirname "$0")/.." && pwd)"
SANDBOX="$(mktemp -d "${TMPDIR:-/tmp}/dotfiles-test.XXXXXX")"
FAKE_HOME="$SANDBOX/home"
WORK="$SANDBOX/repo"
STUBS="$SANDBOX/stubs"
STUB_LOG="$SANDBOX/stub-calls.log"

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

mkdir -p "$FAKE_HOME" "$STUBS"

repo_fingerprint() {
  { git -C "$REPO" status --porcelain=v1; git -C "$REPO" diff; } | shasum
}
REPO_BEFORE="$(repo_fingerprint)"

# Copy the working tree (committed and uncommitted). pre_deploy writes back into
# the repo and dotter writes .dotter/cache*, so the real repo must stay untouched.
rsync -a --exclude .git --exclude '.dotter/cache' --exclude '.dotter/cache.toml' "$REPO/" "$WORK/"

cat >"$STUBS/brew" <<EOF
#!/bin/bash
echo "brew \$*" >>"$STUB_LOG"
[ -e "$SANDBOX/brew-fails" ] && exit 1
exit 0
EOF
chmod +x "$STUBS/brew"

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

run_dotter() {
  (
    cd "$WORK"
    env -i \
      HOME="$FAKE_HOME" \
      PATH="$STUB_PATH$TOOLS:/usr/bin:/bin:/usr/sbin:/sbin" \
      BREW_PREFIXES="$BREW_PREFIXES_FOR_RUN" \
      TERM="${TERM:-xterm}" \
      dotter deploy -v "$@"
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

echo "== 1. fresh deploy; HOME already holds files from a work setup script =="
printf 'export FAKE=1\n' >"$FAKE_HOME/.zshrc"
printf '[user]\n\tname = Work Person\n\temail = work@example.com\n' >"$FAKE_HOME/.gitconfig"
mkdir -p "$FAKE_HOME/.config/nvim"
printf -- '-- preexisting\n' >"$FAKE_HOME/.config/nvim/init.lua"
run_dotter

echo
echo "== 2. checks =="
# Same mapping extraction as pre_deploy.sh; the count assertion below catches
# any mapping form that parsing would silently skip.
awk -F'"' '
  /^"[^"]+" *= */ {
    if (match($0, /target *= *"[^"]+"/)) {
      t = substr($0, RSTART, RLENGTH)
      sub(/^target *= *"/, "", t)
      sub(/"$/, "", t)
      print $2 "\t" t
    } else {
      print $2 "\t" $4
    }
  }
' "$WORK/.dotter/global.toml" >"$SANDBOX/mappings.tsv"
expected_mappings="$(grep -c '^"' "$WORK/.dotter/global.toml")"
check "all $expected_mappings mappings in global.toml were parsed" \
  test "$expected_mappings" -gt 0 -a "$(wc -l <"$SANDBOX/mappings.tsv" | tr -d ' ')" = "$expected_mappings"

while IFS=$'\t' read -r src target; do
  target="${target#\~/}"
  check "$target exists" test -e "$FAKE_HOME/$target"
  if [ -d "$WORK/$src" ]; then
    check "$target has one symlink per repo file, and no stray regular files" bash -c \
      "[ \"\$(find '$FAKE_HOME/$target' -type l | wc -l | tr -d ' ')\" = \"\$(find '$WORK/$src' -type f | wc -l | tr -d ' ')\" ] \
        && ! find '$FAKE_HOME/$target' -type f ! -name '*.pre-dotter.bak*' | grep -q ."
  else
    check "$target links into the sandbox repo" bash -c \
      "[ \"\$(readlink -f '$FAKE_HOME/$target')\" = \"\$(readlink -f '$WORK/$src')\" ]"
  fi
done <"$SANDBOX/mappings.tsv"
check "~/.agents/skills -> ~/.claude/skills" bash -c "[ \"\$(readlink '$FAKE_HOME/.agents/skills')\" = '$FAKE_HOME/.claude/skills' ]"
check "~/.zshrc sources ~/.zshrc.local" grep -qF '.zshrc.local' "$FAKE_HOME/.zshrc"
check "brew bundle ran (stubbed) against the sandbox Brewfile" grep -qF "brew bundle --file=$FAKE_HOME/Brewfile" "$STUB_LOG"
check "Brewfile is valid Ruby" ruby -c "$WORK/Brewfile"
check "work .gitconfig carried into ~/.gitconfig.local" grep -q work@example.com "$FAKE_HOME/.gitconfig.local"
check "work .gitconfig backed up" bash -c "grep -q work@example.com '$FAKE_HOME'/.gitconfig.pre-dotter.bak*"
check "pre-existing nvim/init.lua backed up" bash -c "grep -q preexisting '$FAKE_HOME'/.config/nvim/init.lua.pre-dotter.bak*"
check "pre-existing files did not stop the repo versions deploying" test -L "$FAKE_HOME/.gitconfig" -a -L "$FAKE_HOME/.config/nvim/init.lua"

echo
echo "== 3. redeploy with app-rewritten files (pre_deploy merge path) =="
rm -f "$FAKE_HOME/.claude/settings.json"
printf '{"model":"sandbox-model","sandboxOnly":true}\n' >"$FAKE_HOME/.claude/settings.json"
run_dotter
check "settings.json is a symlink again" test -L "$FAKE_HOME/.claude/settings.json"
check "live key merged back into sandbox repo copy" grep -q sandboxOnly "$WORK/.claude/settings.json"
check "real repo unchanged by the deploy" test "$REPO_BEFORE" = "$(repo_fingerprint)"

echo
echo "== 4. idempotency =="
before="$(find "$FAKE_HOME" -type l -exec readlink {} + | sort | shasum)"
run_dotter
after="$(find "$FAKE_HOME" -type l -exec readlink {} + | sort | shasum)"
check "second deploy leaves the same symlinks" test "$before" = "$after"

echo
echo "== 5. brew bundle failure must fail the deploy but not skip other hook steps =="
touch "$SANDBOX/brew-fails"
rm -f "$FAKE_HOME/.agents/skills"
if run_dotter >"$SANDBOX/brew-fail.log" 2>&1; then
  check "deploy fails when brew bundle fails" false
else
  check "deploy fails when brew bundle fails" grep -qF "'brew bundle' failed" "$SANDBOX/brew-fail.log"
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
echo "prefix-brew \$*" >>"$STUB_LOG"
exit 0
EOF
chmod +x "$SANDBOX/prefix/bin/brew"
STUB_PATH=""
BREW_PREFIXES_FOR_RUN="$SANDBOX/prefix"
run_dotter >"$SANDBOX/brew-prefix.log" 2>&1
check "brew found via its install prefix and bundle ran" grep -qF "prefix-brew bundle --file=$FAKE_HOME/Brewfile" "$STUB_LOG"

echo
echo "== 7. brew missing entirely, and no ~/.zshrc yet =="
BREW_PREFIXES_FOR_RUN="$SANDBOX/no-such-prefix"
rm -f "$FAKE_HOME/.zshrc"
if run_dotter >"$SANDBOX/no-brew.log" 2>&1; then
  check "deploy fails with a clear message when brew is missing" false
else
  check "deploy fails with a clear message when brew is missing" grep -qF "brew not found" "$SANDBOX/no-brew.log"
fi
check "missing ~/.zshrc only warns" grep -qF "~/.zshrc not found yet" "$SANDBOX/no-brew.log"
STUB_PATH="$STUBS:"

echo
echo "== stub calls =="
cat "$STUB_LOG"

echo
if [ "$failures" -eq 0 ]; then
  echo "all checks passed"
else
  echo "$failures check(s) failed"
  exit 1
fi
