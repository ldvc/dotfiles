#!/bin/sh
# Advisory: any failure exits 0, so the hook never blocks a session.
trap 'exit 0' HUP INT TERM

self=$(realpath "$0" 2>/dev/null) || self=$0
dir=$(dirname "$self")
lint=$dir/lint.sh
rules=$dir/../rules.md

command -v jq >/dev/null 2>&1 || exit 0
input=$(cat)
vars=$(printf '%s' "$input" | jq -r '@sh "event=\(.event // "" | tostring) cwd=\(.cwd // "" | tostring) path=\(.file // "" | tostring) lines=\(.lines // "" | tostring) mode=\(
  if has("lines") then (if (.lines | type) == "string" and .lines != "" then "lines" else "none" end)
  elif has("new_text") then (if (.new_text | type) == "string" and .new_text != "" then "text" else "none" end)
  else "whole" end)"' 2>/dev/null) || exit 0
# jq prints nothing for empty input, and eval must not fall back to event variables from the environment.
[ -n "$vars" ] || exit 0
eval "$vars"

quiet() {
  echo '{}'
  exit 0
}
reply() {
  jq -Rsc --arg k "$1" '{($k): rtrimstr("\n")}'
}

if [ "$event" = session_start ]; then
  [ -r "$rules" ] || quiet
  { echo 'Simple English rules are active. The simple-english skill has the full rule catalog and scripts/lint.sh.'; cat "$rules"; } | reply context
  exit 0
fi
[ "$event" = file_written ] || quiet
case $path in *.md) ;; *) quiet ;; esac
case $path in "~/"*) path=$HOME${path#"~"} ;; esac
case $path in /*) target=$path ;; *) target=${cwd:-$PWD}/$path ;; esac
[ -f "$target" ] || quiet

cfg=${CLAUDE_CONFIG_DIR%/}
cfg=${cfg:-$HOME/.claude}
cfgreal=$(realpath "$cfg" 2>/dev/null) || cfgreal=$cfg

# A symlink can hide a .claude part either way, so the written and resolved forms must both miss.
excluded() (
  set -f
  IFS=:
  case $1/ in */.claude/*) return 0 ;; esac
  case $1 in "$cfg" | "$cfg"/* | "$cfgreal" | "$cfgreal"/*) return 0 ;; esac
  for p in $SIMPLE_ENGLISH_LINT_EXCLUDE; do
    case $p in "~/"*) p=$HOME${p#"~"} ;; esac
    case $1 in $p) return 0 ;; esac
  done
  return 1
)
real=$(realpath "$target" 2>/dev/null) || real=$target
excluded "$target" && quiet
excluded "$real" && quiet

case $mode in
  whole) out=$(sh "$lint" "$target" 2>/dev/null) ;;
  lines) out=$(sh "$lint" --lines "$lines" "$target" 2>/dev/null) ;;
  text)
    tmp=$(mktemp "${TMPDIR:-/tmp}/simple-english.XXXXXX" 2>/dev/null) || quiet
    trap 'rm -f "$tmp"' EXIT
    trap 'rm -f "$tmp"; exit 0' HUP INT TERM
    printf '%s' "$input" | jq -j '.new_text' >"$tmp" 2>/dev/null || quiet
    out=$(sh "$lint" --new-text "$tmp" "$target" 2>/dev/null)
    ;;
  *) quiet ;;
esac
[ $? -eq 1 ] || quiet

printf '%s\n' "$out" | HOOK_TARGET=$target awk '
  { s = substr($0, length(ENVIRON["HOOK_TARGET"]) + 2); k = index(s, ": "); h[NR] = "  line " substr(s, 1, k - 1) ", " substr(s, k + 2) }
  END {
    name = ENVIRON["HOOK_TARGET"]; sub(/.*\//, "", name)
    print "simple-english: " name " has " NR " hits."
    for (i = 1; i <= NR && i <= 12; i++) print h[i]
    if (NR > 12) print "  and " NR - 12 " more."
    print "Fix these hits in the file you just wrote, then continue."
  }' | reply report
exit 0
