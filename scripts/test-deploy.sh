#!/bin/bash
# Dry-run `dotter deploy` against a throwaway HOME and a throwaway copy of the
# repo, with brew/bun/curl stubbed, so nothing on the real machine changes.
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

for cmd in brew; do
  cat >"$STUBS/$cmd" <<EOF
#!/bin/bash
echo "$cmd \$*" >>"$STUB_LOG"
exit 0
EOF
  chmod +x "$STUBS/$cmd"
done

run_dotter() {
  (
    cd "$WORK"
    env -i \
      HOME="$FAKE_HOME" \
      PATH="$STUBS:/usr/bin:/bin:/usr/sbin:/sbin:$(dirname "$(command -v dotter)"):$(dirname "$(command -v jq)")" \
      TERM="${TERM:-xterm}" \
      dotter deploy -v --force "$@"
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

echo "== 1. fresh deploy into empty HOME =="
printf 'export FAKE=1\n' >"$FAKE_HOME/.zshrc"
run_dotter

echo
echo "== 2. checks =="
while IFS=$'\t' read -r src target; do
  check "$target exists" test -e "$FAKE_HOME/$target"
  if [ -d "$WORK/$src" ]; then
    check "$target is populated and every file links into the sandbox repo" bash -c \
      "[ -n \"\$(find '$FAKE_HOME/$target' -type l)\" ] && ! find '$FAKE_HOME/$target' -type f | grep -q ."
  else
    check "$target links into the sandbox repo" bash -c \
      "[ \"\$(readlink -f '$FAKE_HOME/$target')\" = \"\$(readlink -f '$WORK/$src')\" ]"
  fi
done < <(
  awk -F'"' '
    /^"[^"]+" *= *"~\// { sub(/^~\//, "", $4); print $2 "\t" $4 }
    /^"[^"]+" *= *\{ *target *= *"~\// { sub(/^~\//, "", $4); print $2 "\t" $4 }
  ' "$WORK/.dotter/global.toml"
)
check "~/.agents/skills -> ~/.claude/skills" bash -c "[ \"\$(readlink '$FAKE_HOME/.agents/skills')\" = '$FAKE_HOME/.claude/skills' ]"
check "~/.zshrc sources ~/.zshrc.local" grep -qF '.zshrc.local' "$FAKE_HOME/.zshrc"
check "brew bundle ran (stubbed) against ~/Brewfile" grep -qF 'brew bundle --file=~/Brewfile' "$STUB_LOG"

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
echo "== stub calls =="
cat "$STUB_LOG"

echo
if [ "$failures" -eq 0 ]; then
  echo "all checks passed"
else
  echo "$failures check(s) failed"
  exit 1
fi
