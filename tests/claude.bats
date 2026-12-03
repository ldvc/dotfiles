#!/usr/bin/env bats
# Tests for dot_agents/skills/simple-english/scripts/executable_claude.sh: the Claude Code adapter in front of hook.sh.

bats_require_minimum_version 1.5.0

load helpers/simple_english

setup() {
  simple_english_setup
  HOOK="$SKILL/scripts/claude.sh"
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

@test "SessionStart prints the pointer line then rules.md" {
  run --separate-stderr hook <<<'{"hook_event_name":"SessionStart","source":"startup"}'
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
  [ "$output" = "Simple English rules are active. The simple-english skill has the full rule catalog and scripts/lint.sh.
$(cat "$SKILL/rules.md")" ]
}

@test "SessionStart with an unreadable rules.md is silent" {
  rm "$SKILL/rules.md"
  run --separate-stderr hook <<<'{"hook_event_name":"SessionStart"}'
  silent
}

@test "Write of a .md with hits exits 2 with the hit list on stderr" {
  run --separate-stderr write "$FIX/hits.md"
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  [ "$stderr" = "simple-english: hits.md has 2 hits.
  line 1, modal: might
  line 2, banned-word: robust
Fix these hits in the file you just wrote, then continue." ]
}

@test "Write of a clean .md is silent" {
  run --separate-stderr write "$FIX/clean.md"
  silent
}

@test "Edit lints only the new_string lines" {
  run --separate-stderr edit "$FIX/edit.md" "The robust part."
  [ "$status" -eq 2 ]
  [ "$stderr" = "simple-english: edit.md has 1 hits.
  line 3, banned-word: robust
Fix these hits in the file you just wrote, then continue." ]
}

@test "Edit with an empty new_string is silent" {
  run --separate-stderr edit "$FIX/edit.md" ""
  silent
}

@test "Edit with a structuredPatch lints only the added lines" {
  run --separate-stderr patched
  silent
  run --separate-stderr patched '.tool_response.structuredPatch[0].lines[0] |= "+" + .[1:]'
  [ "$status" -eq 2 ]
  [ "$stderr" = "simple-english: edit-patch.md has 1 hits.
  line 1, banned-word: robust
Fix these hits in the file you just wrote, then continue." ]
}

@test "Edit with a structuredPatch that adds no line is silent" {
  run --separate-stderr patched '.tool_response.structuredPatch[0].lines |= map(select(startswith("+") | not))'
  silent
}

@test "Edit without a structuredPatch falls back to new_string" {
  run --separate-stderr patched 'del(.tool_response.structuredPatch)'
  [ "$status" -eq 2 ]
  [ "$(sed -n 2p <<<"$stderr")" = "  line 1, banned-word: robust" ]
}

@test "relative file_path resolves against cwd" {
  run --separate-stderr write hits.md "$FIX"
  [ "$status" -eq 2 ]
  [[ "$stderr" == "simple-english: hits.md has 2 hits."* ]] || false
}

@test "missing cwd resolves a relative path against the working directory" {
  cd "$FIX"
  run --separate-stderr hook <<<'{"hook_event_name":"PostToolUse","tool_name":"Write","tool_input":{"file_path":"hits.md"}}'
  [ "$status" -eq 2 ]
  [[ "$stderr" == "simple-english: hits.md has 2 hits."* ]] || false
}

@test "non-Markdown or missing path is silent" {
  cp "$FIX/hits.md" "$BATS_TEST_TMPDIR/hits.txt"
  run --separate-stderr write "$BATS_TEST_TMPDIR/hits.txt"
  silent
  run --separate-stderr write "$BATS_TEST_TMPDIR/absent.md"
  silent
}

@test "path with a .claude part, or a symlink into one, is skipped" {
  mkdir -p "$BATS_TEST_TMPDIR/repo/.claude/memory"
  cp "$FIX/hits.md" "$BATS_TEST_TMPDIR/repo/.claude/memory/"
  run --separate-stderr write "$BATS_TEST_TMPDIR/repo/.claude/memory/hits.md"
  silent
  ln -s "$BATS_TEST_TMPDIR/repo/.claude/memory/hits.md" "$BATS_TEST_TMPDIR/notes.md"
  run --separate-stderr write "$BATS_TEST_TMPDIR/notes.md"
  silent
}

@test "path under CLAUDE_CONFIG_DIR, symlinked or not, is skipped" {
  export CLAUDE_CONFIG_DIR="$BATS_TEST_TMPDIR/cfg"
  mkdir -p "$CLAUDE_CONFIG_DIR/projects"
  cp "$FIX/hits.md" "$CLAUDE_CONFIG_DIR/projects/"
  run --separate-stderr write "$CLAUDE_CONFIG_DIR/projects/hits.md"
  silent
  ln -s "$CLAUDE_CONFIG_DIR" "$BATS_TEST_TMPDIR/cfglink"
  export CLAUDE_CONFIG_DIR="$BATS_TEST_TMPDIR/cfglink"
  run --separate-stderr write "$BATS_TEST_TMPDIR/cfg/projects/hits.md"
  silent
}

@test "CLAUDE_CONFIG_DIR=/ does not skip every path" {
  export CLAUDE_CONFIG_DIR=/
  run --separate-stderr write "$FIX/hits.md"
  [ "$status" -eq 2 ]
}

@test "path matching a SIMPLE_ENGLISH_LINT_EXCLUDE glob is skipped" {
  mkdir -p "$HOME/notes/deep"
  cp "$FIX/hits.md" "$HOME/notes/deep/"
  export SIMPLE_ENGLISH_LINT_EXCLUDE="/nowhere/*:~/notes/*"
  run --separate-stderr write "$HOME/notes/deep/hits.md"
  silent
}

@test "caps the list at 12 hits" {
  run --separate-stderr write "$FIX/many.md"
  [ "$status" -eq 2 ]
  [ "$(sed -n 1p <<<"$stderr")" = "simple-english: many.md has 14 hits." ]
  [ "$(grep -c '^  line ' <<<"$stderr")" -eq 12 ]
  [ "$(sed -n 14p <<<"$stderr")" = "  and 2 more." ]
  [ "$(sed -n 15p <<<"$stderr")" = "Fix these hits in the file you just wrote, then continue." ]
}

@test "bad JSON exits 0 silently" {
  for bad in 'not json' '{"hook_event_name":' '5' '["hook_event_name"]'; do
    run --separate-stderr hook <<<"$bad"
    silent
  done
}

@test "an array or object in any field runs no command" {
  no_injection hook '{"hook_event_name":"PostToolUse","cwd":"/","tool_name":"Edit","tool_input":{"file_path":"a.md","new_string":"x"}}' \
    .hook_event_name .cwd .tool_name .tool_input.file_path .tool_input.new_string
}

@test "unknown event or another tool exits 0 silently" {
  run --separate-stderr hook <<<'{"hook_event_name":"Stop","last_assistant_message":"You might."}'
  silent
  run --separate-stderr hook <<<"$(jq -nc --arg p "$FIX/hits.md" '{hook_event_name: "PostToolUse", tool_name: "Bash", tool_input: {file_path: $p}}')"
  silent
}

@test "a neutral event on stdin is not passed through" {
  run --separate-stderr hook <<<"$(jq -nc --arg f "$FIX/hits.md" '{event: "file_written", file: $f}')"
  silent
}

@test "file name with a literal backslash-t prints as written" {
  cp "$FIX/hits.md" "$BATS_TEST_TMPDIR/a\\tb.md"
  run --separate-stderr write "$BATS_TEST_TMPDIR/a\\tb.md"
  [ "$status" -eq 2 ]
  [ "$(sed -n 1p <<<"$stderr")" = 'simple-english: a\tb.md has 2 hits.' ]
}

@test "file name with spaces and quotes works for Write and Edit" {
  f="$BATS_TEST_TMPDIR/it's \"my\" notes.md"
  cp "$FIX/edit.md" "$f"
  run --separate-stderr write "$f"
  [ "$status" -eq 2 ]
  [ "$stderr" = "simple-english: it's \"my\" notes.md has 2 hits.
  line 1, modal: might
  line 3, banned-word: robust
Fix these hits in the file you just wrote, then continue." ]
  run --separate-stderr edit "$f" "The robust part."
  [ "$status" -eq 2 ]
  [ "$(sed -n 2p <<<"$stderr")" = "  line 3, banned-word: robust" ]
}

@test "garbage stdin ignores event variables from the environment" {
  run --separate-stderr env event=file_written hook_event_name=PostToolUse tool=Write path="$FIX/hits.md" sh "$HOOK" <<<'garbage'
  silent
}

@test "empty stdin ignores event variables from the environment" {
  run --separate-stderr env event=file_written hook_event_name=PostToolUse tool=Write path="$FIX/hits.md" mode=whole sh "$HOOK" </dev/null
  silent
}

@test "lint.sh usage error exits 0 silently" {
  rm "$SKILL/scripts/banned-words.tsv"
  run --separate-stderr write "$FIX/hits.md"
  silent
}

@test "Edit leaves no temp file" {
  mkdir "$BATS_TEST_TMPDIR/t"
  TMPDIR="$BATS_TEST_TMPDIR/t" run --separate-stderr edit "$FIX/edit.md" "The robust part."
  [ "$status" -eq 2 ]
  [ -z "$(ls -A "$BATS_TEST_TMPDIR/t")" ]
}

@test "TERM during a Write lint stops the lint at once and leaves no temp file" {
  term_mid_lint "$(jq -nc --arg p "$FIX/hits.md" '{hook_event_name: "PostToolUse", tool_name: "Write", tool_input: {file_path: $p}}')"
}

@test "TERM during an Edit lint stops the lint at once and leaves no temp file" {
  term_mid_lint "$(jq -nc --arg p "$FIX/edit.md" '{hook_event_name: "PostToolUse", tool_name: "Edit", tool_input: {file_path: $p, new_string: "x"}}')"
}

@test "TERM during mktemp leaves no temp file" {
  term_mid_mktemp "$(jq -nc --arg p "$FIX/hits.md" '{hook_event_name: "PostToolUse", tool_name: "Write", tool_input: {file_path: $p}}')"
}

@test "TERM while the reply is formatted prints nothing on stderr" {
  term_mid_reply '{"hook_event_name":"SessionStart"}'
}

@test "SessionStart with an unwritable TMPDIR still prints the rules" {
  TMPDIR="$BATS_TEST_TMPDIR/absent" run --separate-stderr hook <<<'{"hook_event_name":"SessionStart","source":"startup"}'
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
  [ "$output" = "Simple English rules are active. The simple-english skill has the full rule catalog and scripts/lint.sh.
$(cat "$SKILL/rules.md")" ]
}

@test "a symlink to claude.sh, or to the skill dir, finds hook.sh, lint.sh and rules.md" {
  mkdir "$BATS_TEST_TMPDIR/bin"
  ln -s "$HOOK" "$BATS_TEST_TMPDIR/bin/claude"
  ln -s "$SKILL" "$BATS_TEST_TMPDIR/skill-link"
  for HOOK in "$BATS_TEST_TMPDIR/bin/claude" "$BATS_TEST_TMPDIR/skill-link/scripts/claude.sh"; do
    run --separate-stderr hook <<<'{"hook_event_name":"SessionStart"}'
    [ "$status" -eq 0 ]
    [[ "$output" == *"$(sed -n 1p "$SKILL/rules.md")"* ]] || false
    run --separate-stderr write "$FIX/hits.md"
    [ "$status" -eq 2 ]
  done
}

@test "plugin.json runs claude.sh for both hooks" {
  run jq -r '.hooks[][].hooks[].command' "$SRC/dot_claude-plugin/plugin.json"
  [ "$output" = 'sh "${CLAUDE_PLUGIN_ROOT}/scripts/claude.sh"
sh "${CLAUDE_PLUGIN_ROOT}/scripts/claude.sh"' ]
}
