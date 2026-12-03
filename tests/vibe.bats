#!/usr/bin/env bats
# Tests for dot_agents/skills/simple-english/scripts/executable_vibe.sh: the Mistral Vibe adapter in front of hook.sh.

bats_require_minimum_version 1.5.0

load helpers/simple_english

setup() {
  simple_english_setup
  HOOK="$SKILL/scripts/vibe.sh"
}

vibe_tool() {
  jq -n --arg t "$1" --arg p "$2" --arg new "${3-}" --arg st "${4:-success}" \
    '{hook_event_name: "post_tool", cwd: "/", tool_name: $t, tool_status: $st,
      tool_input: {file_path: $p, content: "", old_string: "x", new_string: $new}}' | hook
}

@test "session_start replies with the rules as additional_context" {
  run --separate-stderr hook <<<'{"hook_event_name":"session_start","source":"startup","cwd":"/"}'
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
  [ "$(jq -r .hook_specific_output.additional_context <<<"$output")" = "Simple English rules are active. The simple-english skill has the full rule catalog and scripts/lint.sh.
$(cat "$SKILL/rules.md")" ]
}

@test "write_file with hits replies with the report and exits 0" {
  run --separate-stderr vibe_tool file_system.write_file "$FIX/hits.md"
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
  [ "$(jq -r .hook_specific_output.additional_context <<<"$output")" = "simple-english: hits.md has 2 hits.
  line 1, modal: might
  line 2, banned-word: robust
Fix these hits in the file you just wrote, then continue." ]
}

@test "edit lints only new_string" {
  run --separate-stderr vibe_tool file_system.edit "$FIX/edit.md" "The robust part."
  [ "$status" -eq 0 ]
  [ "$(jq -r .hook_specific_output.additional_context <<<"$output")" = "simple-english: edit.md has 1 hits.
  line 3, banned-word: robust
Fix these hits in the file you just wrote, then continue." ]
}

@test "clean file is silent" {
  run --separate-stderr vibe_tool file_system.write_file "$FIX/clean.md"
  silent
}

@test "failed tool call is silent" {
  run --separate-stderr vibe_tool file_system.write_file "$FIX/hits.md" "" failure
  silent
}

@test "skips a .claude path like the other hosts" {
  mkdir -p "$BATS_TEST_TMPDIR/repo/.claude"
  cp "$FIX/hits.md" "$BATS_TEST_TMPDIR/repo/.claude/"
  run --separate-stderr vibe_tool file_system.write_file "$BATS_TEST_TMPDIR/repo/.claude/hits.md"
  silent
}

@test "bad JSON or another tool is silent" {
  run --separate-stderr hook <<<'not json'
  silent
  run --separate-stderr vibe_tool file_system.bash "$FIX/hits.md"
  silent
}

@test "empty stdin ignores event variables from the environment" {
  run --separate-stderr env event=file_written path="$FIX/hits.md" mode=whole sh "$HOOK" </dev/null
  silent
}

@test "ignores a non-builtin tool whose leaf is edit" {
  run --separate-stderr vibe_tool x.edit "$FIX/edit.md" "The robust part."
  silent
}

@test "an array or object in any field runs no command" {
  no_injection hook '{"hook_event_name":"post_tool","cwd":"/","tool_name":"file_system.write_file","tool_status":"success","tool_input":{"file_path":"a.md"}}' \
    .hook_event_name .cwd .tool_name .tool_status .tool_input.file_path
}

@test "TERM during a write_file lint stops the lint at once and leaves no temp file" {
  term_mid_lint "$(jq -nc --arg p "$FIX/hits.md" '{hook_event_name: "post_tool", tool_name: "file_system.write_file", tool_status: "success", tool_input: {file_path: $p}}')"
}

@test "TERM during an edit lint stops the lint at once and leaves no temp file" {
  term_mid_lint "$(jq -nc --arg p "$FIX/edit.md" '{hook_event_name: "post_tool", tool_name: "file_system.edit", tool_status: "success", tool_input: {file_path: $p, new_string: "x"}}')"
}

@test "TERM during mktemp leaves no temp file" {
  term_mid_mktemp "$(jq -nc --arg p "$FIX/hits.md" '{hook_event_name: "post_tool", tool_name: "file_system.write_file", tool_status: "success", tool_input: {file_path: $p}}')"
}

@test "TERM while the reply is formatted prints nothing on stderr" {
  term_mid_reply '{"hook_event_name":"session_start"}'
}

@test "session_start with an unwritable TMPDIR still replies with the rules" {
  TMPDIR="$BATS_TEST_TMPDIR/absent" run --separate-stderr hook <<<'{"hook_event_name":"session_start","source":"startup","cwd":"/"}'
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
  [ "$(jq -r .hook_specific_output.additional_context <<<"$output")" = "Simple English rules are active. The simple-english skill has the full rule catalog and scripts/lint.sh.
$(cat "$SKILL/rules.md")" ]
}

@test "hooks.toml runs vibe.sh for both hooks" {
  run grep '^command' "$REPO_ROOT/private_dot_vibe/hooks.toml"
  [ "$output" = 'command = "sh ~/.agents/skills/simple-english/scripts/vibe.sh"
command = "sh ~/.agents/skills/simple-english/scripts/vibe.sh"' ]
}

@test "a symlink to vibe.sh, or to the skill dir, finds hook.sh, lint.sh and rules.md" {
  mkdir "$BATS_TEST_TMPDIR/bin"
  ln -s "$HOOK" "$BATS_TEST_TMPDIR/bin/vibe"
  ln -s "$SKILL" "$BATS_TEST_TMPDIR/skill-link"
  for HOOK in "$BATS_TEST_TMPDIR/bin/vibe" "$BATS_TEST_TMPDIR/skill-link/scripts/vibe.sh"; do
    run --separate-stderr hook <<<'{"hook_event_name":"session_start"}'
    [[ "$(jq -r .hook_specific_output.additional_context <<<"$output")" == *"$(sed -n 1p "$SKILL/rules.md")"* ]] || false
    run --separate-stderr vibe_tool file_system.write_file "$FIX/hits.md"
    [ "$(jq -r .hook_specific_output.additional_context <<<"$output" | sed -n 1p)" = "simple-english: hits.md has 2 hits." ]
  done
}
