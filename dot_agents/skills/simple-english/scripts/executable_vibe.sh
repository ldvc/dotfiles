#!/bin/sh
# Advisory: a failure or a host timeout must never turn into a non-zero exit.
trap 'exit 0' HUP INT TERM

self=$(realpath "$0" 2>/dev/null) || self=$0
hook=$(dirname "$self")/hook.sh

command -v jq >/dev/null 2>&1 || exit 0
# Vibe sends only new_string on edit, which matches every line that contains it.
event=$(jq -c '
  (.hook_event_name | tostring) as $e | (.tool_name | tostring) as $t |
  if $e == "session_start" then {event: "session_start"}
  elif $e == "post_tool" and .tool_status != "failure" and ($t == "file_system.write_file" or $t == "file_system.edit") then
    {event: "file_written", cwd, file: .tool_input.file_path} +
    if $t == "file_system.edit" then {new_text: (.tool_input.new_string // "" | tostring)} else {} end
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
# Vibe reads a JSON reply on stdout, with exit 0, for both the rules and the lint report.
printf '%s' "$reply" | jq -c 'objects | (.context // .report) | strings | {hook_specific_output: {additional_context: .}}' 2>/dev/null
exit 0
