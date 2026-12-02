# Shared setup for the simple-english hook tests: a deployed copy of the skill, Claude-shaped events and the no-command check.

simple_english_setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  SRC="$REPO_ROOT/dot_agents/skills/simple-english"
  SKILL="$BATS_TEST_TMPDIR/skill"
  mkdir -p "$SKILL/scripts"
  cp "$SRC/rules.md" "$SKILL/"
  for s in hook lint claude vibe; do
    cp "$SRC/scripts/executable_$s.sh" "$SKILL/scripts/$s.sh"
  done
  cp "$SRC/scripts/banned-words.tsv" "$SKILL/scripts/"
  FIX="$BATS_TEST_DIRNAME/fixtures/simple-english/hook"
  export HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME"
  unset CLAUDE_CONFIG_DIR SIMPLE_ENGLISH_LINT_EXCLUDE
}

hook() {
  sh "$HOOK"
}

write() {
  jq -n --arg p "$1" --arg cwd "${2:-/}" \
    '{hook_event_name: "PostToolUse", cwd: $cwd, tool_name: "Write", tool_input: {file_path: $p, content: ""}}' | hook
}

edit() {
  jq -n --arg p "$1" --arg new "$2" \
    '{hook_event_name: "PostToolUse", cwd: "/", tool_name: "Edit", tool_input: {file_path: $p, old_string: "x", new_string: $new, replace_all: false}}' | hook
}

patched() {
  jq --arg p "$FIX/edit-patch.md" ".tool_input.file_path = \$p | ${1:-.}" "$FIX/edit-patch.json" | hook
}

silent() {
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ -z "$stderr" ]
}

# no_injection CMD JSON FIELD...: CMD reads each JSON variant on stdin; none may create a file.
no_injection() {
  mkdir "$BATS_TEST_TMPDIR/run"
  cd "$BATS_TEST_TMPDIR/run"
  for f in "${@:3}"; do
    for v in '["x","touch","P"]' '{"a":["x","touch","P"]}'; do
      run "$1" <<<"$(jq -c --argjson v "$v" "$f = \$v" <<<"$2")"
      [ "$status" -eq 0 ]
      [ -z "$(ls -A)" ]
    done
  done
}
