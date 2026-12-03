#!/bin/sh
# Advisory: a failure or a host timeout must never turn into a non-zero exit.
trap 'exit 0' HUP INT TERM

self=$(realpath "$0" 2>/dev/null) || self=$0
hook=$(dirname "$self")/hook.sh

command -v jq >/dev/null 2>&1 || exit 0
# Claude Code sends the patch; without one, new_string matches every line that contains it.
event=$(jq -c '
  (.hook_event_name | tostring) as $e | (.tool_name | tostring) as $t |
  if $e == "SessionStart" then {event: "session_start"}
  elif $e == "PostToolUse" and ($t == "Write" or $t == "Edit") then
    {event: "file_written", cwd, file: .tool_input.file_path} +
    if $t == "Write" then {}
    elif (.tool_response.structuredPatch | type) == "array" then {lines: ([.tool_response.structuredPatch[] |
      reduce .lines[] as $l ({n: .newStart, r: []}; if $l | startswith("+") then .r += ["\(.n)-\(.n)"] | .n += 1
        elif $l | test("^[-\\\\]") then . else .n += 1 end) | .r[]] | join(","))}
    else {new_text: (.tool_input.new_string // "" | tostring)} end
  else empty end' 2>/dev/null) || exit 0
[ -n "$event" ] || exit 0
out=''
trap 'rm -f "$out"' EXIT
trap '[ -z "$!" ] || { kill -TERM "$!" 2>/dev/null; wait "$!" 2>/dev/null; }; rm -f "$out"; exit 0' HUP INT TERM
if out=$(mktemp "${TMPDIR:-/tmp}/simple-english.XXXXXX" 2>/dev/null); then
  # A shell runs a trap only after its foreground child exits, so background + wait lets a host timeout stop hook.sh at once.
  printf '%s\n' "$event" | sh "$hook" >"$out" 2>/dev/null &
  wait "$!"
  trap 'rm -f "$out"; exit 0' HUP INT TERM
  reply=$(cat "$out")
else
  reply=$(printf '%s\n' "$event" | sh "$hook" 2>/dev/null)
fi

# Claude Code adds stdout to the context at session start and shows stderr to the model on exit 2.
if text=$(printf '%s' "$reply" | jq -er '.context | strings' 2>/dev/null); then
  printf '%s\n' "$text"
elif text=$(printf '%s' "$reply" | jq -er '.report | strings' 2>/dev/null); then
  printf '%s\n' "$text" >&2
  exit 2
fi
exit 0
