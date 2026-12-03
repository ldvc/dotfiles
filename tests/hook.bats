#!/usr/bin/env bats
# Tests for dot_agents/skills/simple-english/scripts/executable_hook.sh: the core, driven by the neutral event only.

bats_require_minimum_version 1.5.0

load helpers/simple_english

setup() {
  simple_english_setup
  HOOK="$SKILL/scripts/hook.sh"
}

neutral() {
  jq -nc "$@" | hook
}

file_written() {
  neutral --arg f "$1" --arg cwd "${2:-/}" '{event: "file_written", cwd: $cwd, file: $f}'
}

empty_json() {
  [ "$status" -eq 0 ]
  [ "$output" = "{}" ]
  [ -z "$stderr" ]
}

@test "session_start replies with the rules as context" {
  run --separate-stderr hook <<<'{"event":"session_start"}'
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
  [ "$(jq -r .context <<<"$output")" = "Simple English rules are active. The simple-english skill has the full rule catalog and scripts/lint.sh.
$(cat "$SKILL/rules.md")" ]
  [ "$(jq -r 'keys | join(",")' <<<"$output")" = context ]
}

@test "file_written lints the whole file and replies with the report" {
  run --separate-stderr file_written "$FIX/hits.md"
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
  [ "$(jq -r .report <<<"$output")" = "simple-english: hits.md has 2 hits.
  line 1, modal: might
  line 2, banned-word: robust
Fix these hits in the file you just wrote, then continue." ]
}

@test "file_written with lines lints only those lines" {
  run --separate-stderr neutral --arg f "$FIX/edit.md" '{event: "file_written", cwd: "/", file: $f, lines: "3-3"}'
  [ "$status" -eq 0 ]
  [ "$(jq -r .report <<<"$output")" = "simple-english: edit.md has 1 hits.
  line 3, banned-word: robust
Fix these hits in the file you just wrote, then continue." ]
  run --separate-stderr neutral --arg f "$FIX/edit.md" '{event: "file_written", cwd: "/", file: $f, lines: "2-2"}'
  empty_json
}

@test "file_written with new_text lints only matching lines" {
  run --separate-stderr neutral --arg f "$FIX/edit.md" '{event: "file_written", cwd: "/", file: $f, new_text: "The robust part."}'
  [ "$status" -eq 0 ]
  [ "$(jq -r .report <<<"$output")" = "simple-english: edit.md has 1 hits.
  line 3, banned-word: robust
Fix these hits in the file you just wrote, then continue." ]
}

@test "empty new_text or empty lines replies {}" {
  run --separate-stderr neutral --arg f "$FIX/edit.md" '{event: "file_written", cwd: "/", file: $f, new_text: ""}'
  empty_json
  run --separate-stderr neutral --arg f "$FIX/edit.md" '{event: "file_written", cwd: "/", file: $f, lines: ""}'
  empty_json
}

@test "~ path expands to HOME" {
  mkdir -p "$HOME/notes"
  cp "$FIX/hits.md" "$HOME/notes/"
  run --separate-stderr file_written "~/notes/hits.md" /nowhere
  [ "$status" -eq 0 ]
  [[ "$(jq -r .report <<<"$output")" == "simple-english: hits.md has 2 hits."* ]] || false
}

@test "relative path resolves against cwd, or the working directory without cwd" {
  run --separate-stderr file_written hits.md "$FIX"
  [ "$status" -eq 0 ]
  [[ "$(jq -r .report <<<"$output")" == "simple-english: hits.md has 2 hits."* ]] || false
  cd "$FIX"
  run --separate-stderr hook <<<'{"event":"file_written","file":"hits.md"}'
  [[ "$(jq -r .report <<<"$output")" == "simple-english: hits.md has 2 hits."* ]] || false
}

@test "clean, non-Markdown, missing or unknown event replies {}" {
  run --separate-stderr file_written "$FIX/clean.md"
  empty_json
  cp "$FIX/hits.md" "$BATS_TEST_TMPDIR/hits.txt"
  run --separate-stderr file_written "$BATS_TEST_TMPDIR/hits.txt"
  empty_json
  run --separate-stderr file_written "$BATS_TEST_TMPDIR/absent.md"
  empty_json
  run --separate-stderr hook <<<'{"event":"stop"}'
  empty_json
}

@test ".claude path, or a symlink into one, replies {}" {
  mkdir -p "$BATS_TEST_TMPDIR/repo/.claude"
  cp "$FIX/hits.md" "$BATS_TEST_TMPDIR/repo/.claude/"
  run --separate-stderr file_written "$BATS_TEST_TMPDIR/repo/.claude/hits.md"
  empty_json
  ln -s "$BATS_TEST_TMPDIR/repo/.claude/hits.md" "$BATS_TEST_TMPDIR/notes.md"
  run --separate-stderr file_written "$BATS_TEST_TMPDIR/notes.md"
  empty_json
}

@test "bad JSON exits 0 with no non-JSON output" {
  for bad in 'not json' '{"event":' '5' '["event"]'; do
    run --separate-stderr hook <<<"$bad"
    [ "$status" -eq 0 ]
    [ -z "$stderr" ]
    [ -z "$output" ] || jq -e . <<<"$output" >/dev/null
  done
}

@test "an array or object in any field runs no command" {
  no_injection hook '{"event":"file_written","cwd":"/","file":"a.md","lines":"1-1"}' .event .cwd .file .lines
  rm -r "$BATS_TEST_TMPDIR/run"
  no_injection hook '{"event":"file_written","cwd":"/","file":"a.md","new_text":"x"}' .new_text
}

@test "new_text leaves no temp file" {
  mkdir "$BATS_TEST_TMPDIR/t"
  TMPDIR="$BATS_TEST_TMPDIR/t" run --separate-stderr neutral --arg f "$FIX/edit.md" '{event: "file_written", file: $f, new_text: "The robust part."}'
  [ "$status" -eq 0 ]
  [ -n "$(jq -r .report <<<"$output")" ]
  [ -z "$(ls -A "$BATS_TEST_TMPDIR/t")" ]
}

@test "lint usage error replies {}" {
  run --separate-stderr neutral --arg f "$FIX/edit.md" '{event: "file_written", cwd: "/", file: $f, lines: "abc"}'
  empty_json
  rm "$SKILL/scripts/banned-words.tsv"
  run --separate-stderr file_written "$FIX/hits.md"
  empty_json
}

@test "non-string lines or new_text replies {}" {
  for v in 5 null; do
    run --separate-stderr neutral --arg f "$FIX/edit.md" --argjson v "$v" '{event: "file_written", cwd: "/", file: $f, lines: $v}'
    empty_json
    run --separate-stderr neutral --arg f "$FIX/edit.md" --argjson v "$v" '{event: "file_written", cwd: "/", file: $f, new_text: $v}'
    empty_json
  done
}

@test "session_start with an unreadable rules.md replies {}" {
  rm "$SKILL/rules.md"
  run --separate-stderr hook <<<'{"event":"session_start"}'
  empty_json
}

@test "path under CLAUDE_CONFIG_DIR or a SIMPLE_ENGLISH_LINT_EXCLUDE glob replies {}" {
  export CLAUDE_CONFIG_DIR="$BATS_TEST_TMPDIR/cfg"
  mkdir -p "$CLAUDE_CONFIG_DIR/projects" "$HOME/notes/deep"
  cp "$FIX/hits.md" "$CLAUDE_CONFIG_DIR/projects/"
  cp "$FIX/hits.md" "$HOME/notes/deep/"
  run --separate-stderr file_written "$CLAUDE_CONFIG_DIR/projects/hits.md"
  empty_json
  export SIMPLE_ENGLISH_LINT_EXCLUDE="/nowhere/*:~/notes/*"
  run --separate-stderr file_written "$HOME/notes/deep/hits.md"
  empty_json
}

@test "report caps the list at 12 hits" {
  run --separate-stderr file_written "$FIX/many.md"
  [ "$status" -eq 0 ]
  report=$(jq -r .report <<<"$output")
  [ "$(sed -n 1p <<<"$report")" = "simple-english: many.md has 14 hits." ]
  [ "$(grep -c '^  line ' <<<"$report")" -eq 12 ]
  [ "$(sed -n 14p <<<"$report")" = "  and 2 more." ]
  [ "$(sed -n 15p <<<"$report")" = "Fix these hits in the file you just wrote, then continue." ]
}

@test "report reply is one line with only the report key" {
  run --separate-stderr file_written "$FIX/hits.md"
  [ "$status" -eq 0 ]
  [ "$(wc -l <<<"$output")" -eq 1 ]
  [ "$(jq -r 'keys | join(",")' <<<"$output")" = report ]
}

@test "input ignores mode and lines from the environment" {
  jq -nc --arg f "$FIX/edit.md" '{event: "file_written", cwd: "/", file: $f, new_text: "The robust part."}' >"$BATS_TEST_TMPDIR/in.json"
  run --separate-stderr env mode=lines lines=1-1 sh "$HOOK" <"$BATS_TEST_TMPDIR/in.json"
  [ "$status" -eq 0 ]
  [ "$(sed -n 2p <<<"$(jq -r .report <<<"$output")")" = "  line 3, banned-word: robust" ]
}

@test "mktemp failure replies {} with no stderr" {
  TMPDIR="$BATS_TEST_TMPDIR/absent" run --separate-stderr neutral --arg f "$FIX/edit.md" '{event: "file_written", cwd: "/", file: $f, new_text: "x"}'
  empty_json
}

@test "whole-file lint with an unwritable TMPDIR still replies with the report" {
  TMPDIR="$BATS_TEST_TMPDIR/absent" run --separate-stderr file_written "$FIX/hits.md"
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
  [ "$(jq -r .report <<<"$output")" = "simple-english: hits.md has 2 hits.
  line 1, modal: might
  line 2, banned-word: robust
Fix these hits in the file you just wrote, then continue." ]
}

@test "TERM during a new_text lint stops the lint at once and leaves no temp file" {
  term_mid_lint "$(jq -nc --arg f "$FIX/edit.md" '{event: "file_written", cwd: "/", file: $f, new_text: "x"}')"
}

@test "TERM during a whole-file lint stops the lint at once and leaves no temp file" {
  term_mid_lint "$(jq -nc --arg f "$FIX/hits.md" '{event: "file_written", cwd: "/", file: $f}')"
}

@test "path under a symlinked CLAUDE_CONFIG_DIR replies {}" {
  mkdir -p "$BATS_TEST_TMPDIR/dotfiles/claude"
  cp "$FIX/hits.md" "$BATS_TEST_TMPDIR/dotfiles/claude/"
  ln -s "$BATS_TEST_TMPDIR/dotfiles/claude" "$BATS_TEST_TMPDIR/cfglink"
  export CLAUDE_CONFIG_DIR="$BATS_TEST_TMPDIR/cfglink"
  run --separate-stderr file_written "$BATS_TEST_TMPDIR/dotfiles/claude/hits.md"
  empty_json
}

@test "CLAUDE_CONFIG_DIR=/ does not skip every path" {
  export CLAUDE_CONFIG_DIR=/
  run --separate-stderr file_written "$FIX/hits.md"
  [ "$status" -eq 0 ]
  [ -n "$(jq -r '.report // empty' <<<"$output")" ]
}

@test "file name with a literal backslash-t prints as written" {
  cp "$FIX/hits.md" "$BATS_TEST_TMPDIR/a\\tb.md"
  run --separate-stderr file_written "$BATS_TEST_TMPDIR/a\\tb.md"
  [ "$status" -eq 0 ]
  report=$(jq -r .report <<<"$output")
  [ "$(sed -n 1p <<<"$report")" = 'simple-english: a\tb.md has 2 hits.' ]
  [ "$(sed -n 2p <<<"$report")" = "  line 1, modal: might" ]
}

@test "file name with spaces and quotes works for the whole file and for new_text" {
  f="$BATS_TEST_TMPDIR/it's \"my\" notes.md"
  cp "$FIX/edit.md" "$f"
  run --separate-stderr file_written "$f"
  [ "$status" -eq 0 ]
  [ "$(jq -r .report <<<"$output")" = "simple-english: it's \"my\" notes.md has 2 hits.
  line 1, modal: might
  line 3, banned-word: robust
Fix these hits in the file you just wrote, then continue." ]
  run --separate-stderr neutral --arg f "$f" '{event: "file_written", cwd: "/", file: $f, new_text: "The robust part."}'
  [ "$status" -eq 0 ]
  [ "$(sed -n 2p <<<"$(jq -r .report <<<"$output")")" = "  line 3, banned-word: robust" ]
}

@test "garbage stdin ignores event variables from the environment" {
  run --separate-stderr env event=file_written path="$FIX/hits.md" cwd=/ mode=whole sh "$HOOK" <<<'garbage'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ -z "$stderr" ]
}

@test "empty stdin ignores event variables from the environment" {
  run --separate-stderr env event=file_written path="$FIX/hits.md" cwd=/ mode=whole sh "$HOOK" </dev/null
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ -z "$stderr" ]
}

@test "whitespace-only stdin ignores event variables from the environment" {
  run --separate-stderr env event=file_written path="$FIX/hits.md" cwd=/ mode=whole sh "$HOOK" <<<'  '
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ -z "$stderr" ]
}

@test "a symlink to hook.sh, or to the skill dir, finds lint.sh and rules.md" {
  mkdir "$BATS_TEST_TMPDIR/bin"
  ln -s "$HOOK" "$BATS_TEST_TMPDIR/bin/hook"
  ln -s "$SKILL" "$BATS_TEST_TMPDIR/skill-link"
  for HOOK in "$BATS_TEST_TMPDIR/bin/hook" "$BATS_TEST_TMPDIR/skill-link/scripts/hook.sh"; do
    run --separate-stderr hook <<<'{"event":"session_start"}'
    [ "$status" -eq 0 ]
    [[ "$(jq -r .context <<<"$output")" == *"$(sed -n 1p "$SKILL/rules.md")"* ]] || false
    run --separate-stderr file_written "$FIX/hits.md"
    [ "$status" -eq 0 ]
    [[ "$(jq -r .report <<<"$output")" == "simple-english: hits.md has 2 hits."* ]] || false
  done
}

@test "Claude-shaped input replies {} and exits 0" {
  run --separate-stderr hook <<<'{"hook_event_name":"SessionStart","source":"startup"}'
  empty_json
  run --separate-stderr hook <<<"$(jq -nc --arg p "$FIX/hits.md" '{hook_event_name: "PostToolUse", cwd: "/", tool_name: "Write", tool_input: {file_path: $p}}')"
  empty_json
}

@test "TERM during the whole-file mktemp exits 0 and leaves no temp file" {
  term_mid_mktemp "$(jq -nc --arg f "$FIX/hits.md" '{event: "file_written", cwd: "/", file: $f}')"
}

@test "TERM during the new_text mktemp exits 0 and leaves no temp file" {
  term_mid_mktemp "$(jq -nc --arg f "$FIX/edit.md" '{event: "file_written", cwd: "/", file: $f, new_text: "x"}')"
}
