#!/bin/sh
# Advisory: any failure exits 0, so the hook never blocks a session.

self=$(realpath "$0" 2>/dev/null) || self=$0
dir=$(dirname "$self")
lint=$dir/lint.sh
rules=$dir/../rules.md

command -v jq >/dev/null 2>&1 || exit 0
input=$(cat)
# Mistral Vibe sends its own event and tool names and reads a JSON reply on stdout, with exit 0.
vibe=0
if [ "${1-}" = --vibe ]; then
  vibe=1
  input=$(printf '%s' "$input" | jq -c '{
    hook_event_name: ({session_start: "SessionStart", post_tool: "PostToolUse"}[.hook_event_name // ""] // ""),
    cwd,
    tool_name: (if .tool_status == "failure" then "" else ({"file_system.write_file": "Write", "file_system.edit": "Edit"}[.tool_name // ""] // "") end),
    tool_input
  }' 2>/dev/null) || exit 0
fi
reply() {
  if [ "$vibe" = 1 ]; then jq -Rsc '{hook_specific_output: {additional_context: rtrimstr("\n")}}'; else cat; fi
}
vars=$(printf '%s' "$input" | jq -r '@sh "event=\(.hook_event_name // "" | tostring) cwd=\(.cwd // "" | tostring) tool=\(.tool_name // "" | tostring) path=\(.tool_input.file_path // "" | tostring)"' 2>/dev/null) || exit 0
eval "$vars"

if [ "$event" = SessionStart ]; then
  [ -r "$rules" ] || exit 0
  { echo 'Simple English rules are active for files you write. Chat replies follow the caveman skill, not these rules. The simple-english skill has the full rule catalog and scripts/lint.sh.'; cat "$rules"; } | reply
  exit 0
fi
[ "$event" = PostToolUse ] || exit 0
case $path in *.md) ;; *) exit 0 ;; esac
case $path in /*) target=$path ;; *) target=${cwd:-$PWD}/$path ;; esac
[ -f "$target" ] || exit 0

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
excluded "$target" && exit 0
excluded "$real" && exit 0

case $tool in
  Write) out=$(sh "$lint" "$target" 2>/dev/null) ;;
  Edit)
    # Claude Code sends the patch; other agents send only new_string, which matches every line that contains it.
    lines=$(printf '%s' "$input" | jq -r '.tool_response.structuredPatch | if type != "array" then "-" else [.[] |
      reduce .lines[] as $l ({n: .newStart, r: []}; if $l | startswith("+") then .r += ["\(.n)-\(.n)"] | .n += 1
        elif $l | test("^[-\\\\]") then . else .n += 1 end) | .r[]] | join(",") end' 2>/dev/null) || exit 0
    case $lines in
      '') exit 0 ;;
      -)
        tmp=$(mktemp "${TMPDIR:-/tmp}/simple-english.XXXXXX") || exit 0
        trap 'rm -f "$tmp"' EXIT
        trap 'rm -f "$tmp"; exit 0' HUP INT TERM
        printf '%s' "$input" | jq -j '.tool_input.new_string // ""' >"$tmp" 2>/dev/null || exit 0
        out=$(sh "$lint" --new-text "$tmp" "$target" 2>/dev/null)
        ;;
      *) out=$(sh "$lint" --lines "$lines" "$target" 2>/dev/null) ;;
    esac
    ;;
  *) exit 0 ;;
esac
[ $? -eq 1 ] || exit 0

printf '%s\n' "$out" | HOOK_TARGET=$target awk '
  { s = substr($0, length(ENVIRON["HOOK_TARGET"]) + 2); k = index(s, ": "); h[NR] = "  line " substr(s, 1, k - 1) ", " substr(s, k + 2) }
  END {
    name = ENVIRON["HOOK_TARGET"]; sub(/.*\//, "", name)
    print "simple-english: " name " has " NR " hits."
    for (i = 1; i <= NR && i <= 12; i++) print h[i]
    if (NR > 12) print "  and " NR - 12 " more."
    print "Fix these hits in the file you just wrote, then continue."
  }' | if [ "$vibe" = 1 ]; then reply; else cat >&2; fi
[ "$vibe" = 1 ] && exit 0
exit 2
