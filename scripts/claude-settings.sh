#!/bin/bash
# ~/.claude/settings.json is generated: claude/settings.base.json (shared) deep-merged
# with profiles/<profile>/claude/settings.json (overlay). Each profile lists the
# settings paths it owns in profiles/<profile>/claude/owns.json.
#
#   split   <profile>  route edits made to the live file back into base / overlay
#   compose <profile>  write the live file from base + overlay
#
# Routing of each live leaf (scalars and arrays are leaves, objects are walked):
#   under a path the active profile owns   -> its overlay
#   under a path another profile owns      -> dropped (never leaks into the base)
#   anything else                          -> the shared base
set -euo pipefail

REPO="${REPO:-$(cd "$(dirname "$0")/.." && pwd)}"
LIVE="$HOME/.claude/settings.json"
BASE="$REPO/claude/settings.base.json"

cmd="${1:?usage: claude-settings.sh split|compose <profile>}"
profile="${2:?usage: claude-settings.sh split|compose <profile>}"
OVERLAY="$REPO/profiles/$profile/claude/settings.json"
OWNS="$REPO/profiles/$profile/claude/owns.json"

for f in "$BASE" "$OVERLAY" "$OWNS"; do
  [ -f "$f" ] || { echo "claude-settings: missing $f" >&2; exit 1; }
done

other_owns() {
  local files=() dir
  for dir in "$REPO"/profiles/*/; do
    [ "$(basename "$dir")" = "$profile" ] && continue
    [ -f "$dir/claude/owns.json" ] && files+=("$dir/claude/owns.json")
  done
  if [ "${#files[@]}" -eq 0 ]; then
    echo '[]'
  else
    jq -s 'add // []' "${files[@]}"
  fi
}

# Write through the existing file to keep its mode.
write_json() {
  local target="$1" content="$2"
  printf '%s\n' "$content" >"$target"
}

split() {
  [ -f "$LIVE" ] && [ ! -L "$LIVE" ] || return 0

  if ! jq empty "$LIVE" 2>/dev/null; then
    echo "claude-settings: $LIVE is not valid JSON; fix or delete it, then re-run" >&2
    exit 1
  fi

  local result
  result="$(jq -n \
    --slurpfile live "$LIVE" --slurpfile base "$BASE" --slurpfile overlay "$OVERLAY" \
    --slurpfile own_active "$OWNS" --argjson own_other "$(other_owns)" '
    def leafpaths:
      def walk_leaves($p):
        if type == "object" then to_entries[] | .key as $k | .value | walk_leaves($p + [$k])
        else $p end;
      walk_leaves([]);
    def owned($os):
      . as $p | any($os[]; . as $q | $p[0:($q | length)] == $q);

    $live[0] as $L | $base[0] as $B | $overlay[0] as $A | $own_active[0] as $mine |
    reduce ($L | leafpaths) as $p ({base: {}, overlay: {}};
      ($L | getpath($p)) as $v |
      if ($p | owned($mine)) then .overlay |= setpath($p; $v)
      elif ($p | owned($own_other)) then .
      else .base |= setpath($p; $v) end
    ) as $routed |
    {
      base: (($B | delpaths($mine + $own_other)) * $routed.base),
      overlay: ($A * $routed.overlay),
      added: ([($routed.base | leafpaths)] - [($B | leafpaths)] | map(join(".")))
    }')"

  write_json "$BASE" "$(jq -S '.base' <<<"$result")"
  write_json "$OVERLAY" "$(jq -S '.overlay' <<<"$result")"

  local added
  added="$(jq -r '.added | join(", ")' <<<"$result")"
  if [ -n "$added" ]; then
    echo "claude-settings: new in shared base (move to profiles/$profile/claude/owns.json if profile-specific): $added"
  fi
}

compose() {
  mkdir -p "$(dirname "$LIVE")"
  local tmp
  tmp="$(mktemp "$LIVE.XXXXXX")"
  if ! jq -S -s '.[0] * .[1]' "$BASE" "$OVERLAY" >"$tmp"; then
    rm -f "$tmp"
    echo "claude-settings: failed to compose settings" >&2
    exit 1
  fi
  chmod 644 "$tmp"
  mv -f "$tmp" "$LIVE"
  echo "claude-settings: wrote $LIVE (base + $profile)"
}

case "$cmd" in
  split) split ;;
  compose) compose ;;
  *) echo "usage: claude-settings.sh split|compose <profile>" >&2; exit 1 ;;
esac
