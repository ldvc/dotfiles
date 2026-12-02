#!/usr/bin/env bats
# Tests for dot_agents/skills/simple-english/scripts/executable_hook.sh: SessionStart rules and PostToolUse lint of written Markdown.

bats_require_minimum_version 1.5.0

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  SRC="$REPO_ROOT/dot_agents/skills/simple-english"
  SKILL="$BATS_TEST_TMPDIR/skill"
  mkdir -p "$SKILL/scripts"
  cp "$SRC/rules.md" "$SKILL/"
  cp "$SRC/scripts/executable_hook.sh" "$SKILL/scripts/hook.sh"
  cp "$SRC/scripts/executable_lint.sh" "$SKILL/scripts/lint.sh"
  cp "$SRC/scripts/banned-words.tsv" "$SKILL/scripts/"
  HOOK="$SKILL/scripts/hook.sh"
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

silent() {
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ -z "$stderr" ]
}

@test "SessionStart prints the pointer line then rules.md" {
  run --separate-stderr hook <<<'{"hook_event_name":"SessionStart","source":"startup"}'
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
  [ "$output" = "Simple English rules are active. The simple-english skill has the full rule catalog and scripts/lint.sh.
$(cat "$SKILL/rules.md")" ]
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

patched() {
  jq --arg p "$FIX/edit-patch.md" ".tool_input.file_path = \$p | ${1:-.}" "$FIX/edit-patch.json" | hook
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

@test "non-Markdown path is silent" {
  cp "$FIX/hits.md" "$BATS_TEST_TMPDIR/hits.txt"
  run --separate-stderr write "$BATS_TEST_TMPDIR/hits.txt"
  silent
}

@test "path with a .claude part is skipped" {
  mkdir -p "$BATS_TEST_TMPDIR/repo/.claude/memory"
  cp "$FIX/hits.md" "$BATS_TEST_TMPDIR/repo/.claude/memory/"
  run --separate-stderr write "$BATS_TEST_TMPDIR/repo/.claude/memory/hits.md"
  silent
}

@test "symlink into a .claude dir is skipped" {
  mkdir -p "$BATS_TEST_TMPDIR/x/.claude"
  cp "$FIX/hits.md" "$BATS_TEST_TMPDIR/x/.claude/hits.md"
  ln -s "$BATS_TEST_TMPDIR/x/.claude/hits.md" "$BATS_TEST_TMPDIR/notes.md"
  run --separate-stderr write "$BATS_TEST_TMPDIR/notes.md"
  silent
}

@test "path under CLAUDE_CONFIG_DIR is skipped" {
  export CLAUDE_CONFIG_DIR="$BATS_TEST_TMPDIR/cfg"
  mkdir -p "$CLAUDE_CONFIG_DIR/projects"
  cp "$FIX/hits.md" "$CLAUDE_CONFIG_DIR/projects/"
  run --separate-stderr write "$CLAUDE_CONFIG_DIR/projects/hits.md"
  silent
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
  run --separate-stderr hook <<<'not json'
  silent
}

no_injection() {
  mkdir "$BATS_TEST_TMPDIR/run"
  cd "$BATS_TEST_TMPDIR/run"
  for f in "${@:3}"; do
    for v in '["x","touch","P"]' '{"a":["x","touch","P"]}'; do
      run sh "$HOOK" $1 <<<"$(jq -c --argjson v "$v" "$f = \$v" <<<"$2")"
      [ "$status" -eq 0 ]
      [ -z "$(ls -A)" ]
    done
  done
}

@test "an array or object in any field runs no command" {
  no_injection "" '{"hook_event_name":"PostToolUse","cwd":"/","tool_name":"Write","tool_input":{"file_path":"a.md"}}' \
    .hook_event_name .cwd .tool_name .tool_input.file_path
}

@test "unknown event exits 0 silently" {
  run --separate-stderr hook <<<'{"hook_event_name":"Stop","last_assistant_message":"You might."}'
  silent
}

@test "file name with a literal backslash-t prints as written" {
  cp "$FIX/hits.md" "$BATS_TEST_TMPDIR/a\\tb.md"
  run --separate-stderr write "$BATS_TEST_TMPDIR/a\\tb.md"
  [ "$status" -eq 2 ]
  [ "$(sed -n 1p <<<"$stderr")" = 'simple-english: a\tb.md has 2 hits.' ]
  [ "$(sed -n 2p <<<"$stderr")" = "  line 1, modal: might" ]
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
  run --separate-stderr env event=PostToolUse tool=Write path="$FIX/hits.md" sh "$HOOK" <<<'garbage'
  silent
}

@test "missing cwd resolves a relative path against the working directory" {
  cd "$FIX"
  run --separate-stderr hook <<<'{"hook_event_name":"PostToolUse","tool_name":"Write","tool_input":{"file_path":"hits.md"}}'
  [ "$status" -eq 2 ]
  [[ "$stderr" == "simple-english: hits.md has 2 hits."* ]] || false
}

@test "Edit leaves no temp file" {
  mkdir "$BATS_TEST_TMPDIR/t"
  TMPDIR="$BATS_TEST_TMPDIR/t" run --separate-stderr edit "$FIX/edit.md" "The robust part."
  [ "$status" -eq 2 ]
  [ -z "$(ls -A "$BATS_TEST_TMPDIR/t")" ]
}

@test "TERM during an Edit lint removes the temp file" {
  printf 'echo "$2" >"$READY"; sleep 1\n' >"$SKILL/scripts/lint.sh"
  jq -n --arg p "$FIX/edit.md" '{hook_event_name: "PostToolUse", tool_name: "Edit", tool_input: {file_path: $p, new_string: "x"}}' >"$BATS_TEST_TMPDIR/in.json"
  READY="$BATS_TEST_TMPDIR/ready" sh "$HOOK" <"$BATS_TEST_TMPDIR/in.json" &
  pid=$!
  for _ in $(seq 100); do [ -s "$BATS_TEST_TMPDIR/ready" ] && break; sleep 0.05; done
  tmp=$(cat "$BATS_TEST_TMPDIR/ready")
  [ -f "$tmp" ]
  kill -TERM "$pid"
  wait "$pid" || true
  [ ! -e "$tmp" ]
}

@test "lint.sh usage error gives exit 0 silently" {
  rm "$SKILL/scripts/banned-words.tsv"
  run --separate-stderr write "$FIX/hits.md"
  silent
}

@test "missing file exits 0 silently" {
  run --separate-stderr write "$BATS_TEST_TMPDIR/absent.md"
  silent
}

@test "path under a symlinked CLAUDE_CONFIG_DIR is skipped" {
  mkdir -p "$BATS_TEST_TMPDIR/dotfiles/claude"
  cp "$FIX/hits.md" "$BATS_TEST_TMPDIR/dotfiles/claude/"
  ln -s "$BATS_TEST_TMPDIR/dotfiles/claude" "$BATS_TEST_TMPDIR/cfglink"
  export CLAUDE_CONFIG_DIR="$BATS_TEST_TMPDIR/cfglink"
  run --separate-stderr write "$BATS_TEST_TMPDIR/dotfiles/claude/hits.md"
  silent
}

@test "CLAUDE_CONFIG_DIR=/ does not skip every path" {
  export CLAUDE_CONFIG_DIR=/
  run --separate-stderr write "$FIX/hits.md"
  [ "$status" -eq 2 ]
}

@test "a symlink to hook.sh finds lint.sh and rules.md" {
  mkdir "$BATS_TEST_TMPDIR/bin"
  ln -s "$HOOK" "$BATS_TEST_TMPDIR/bin/hook"
  HOOK="$BATS_TEST_TMPDIR/bin/hook"
  run --separate-stderr hook <<<'{"hook_event_name":"SessionStart"}'
  [ "$status" -eq 0 ]
  [[ "$output" == *"$(sed -n 1p "$SKILL/rules.md")"* ]] || false
  run --separate-stderr write "$FIX/hits.md"
  [ "$status" -eq 2 ]
}

vibe_tool() {
  jq -n --arg t "$1" --arg p "$2" --arg new "${3-}" --arg st "${4:-success}" \
    '{hook_event_name: "post_tool", cwd: "/", tool_name: $t, tool_status: $st,
      tool_input: {file_path: $p, content: "", old_string: "x", new_string: $new}}' | sh "$HOOK" --vibe
}

@test "--vibe session_start replies with the rules as additional_context" {
  run --separate-stderr sh "$HOOK" --vibe <<<'{"hook_event_name":"session_start","source":"startup","cwd":"/"}'
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
  [ "$(jq -r .hook_specific_output.additional_context <<<"$output")" = "Simple English rules are active. The simple-english skill has the full rule catalog and scripts/lint.sh.
$(cat "$SKILL/rules.md")" ]
}

@test "--vibe write_file with hits replies with the report and exits 0" {
  run --separate-stderr vibe_tool file_system.write_file "$FIX/hits.md"
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
  [ "$(jq -r .hook_specific_output.additional_context <<<"$output")" = "simple-english: hits.md has 2 hits.
  line 1, modal: might
  line 2, banned-word: robust
Fix these hits in the file you just wrote, then continue." ]
}

@test "--vibe edit lints only new_string" {
  run --separate-stderr vibe_tool file_system.edit "$FIX/edit.md" "The robust part."
  [ "$status" -eq 0 ]
  [ "$(jq -r .hook_specific_output.additional_context <<<"$output")" = "simple-english: edit.md has 1 hits.
  line 3, banned-word: robust
Fix these hits in the file you just wrote, then continue." ]
}

@test "--vibe clean file is silent" {
  run --separate-stderr vibe_tool file_system.write_file "$FIX/clean.md"
  silent
}

@test "--vibe failed tool call is silent" {
  run --separate-stderr vibe_tool file_system.write_file "$FIX/hits.md" "" failure
  silent
}

@test "--vibe skips a .claude path like the Claude mode" {
  mkdir -p "$BATS_TEST_TMPDIR/repo/.claude"
  cp "$FIX/hits.md" "$BATS_TEST_TMPDIR/repo/.claude/"
  run --separate-stderr vibe_tool file_system.write_file "$BATS_TEST_TMPDIR/repo/.claude/hits.md"
  silent
}

@test "--vibe bad JSON or another tool is silent" {
  run --separate-stderr sh "$HOOK" --vibe <<<'not json'
  silent
  run --separate-stderr vibe_tool file_system.bash "$FIX/hits.md"
  silent
}

@test "--vibe ignores a non-builtin tool whose leaf is edit" {
  run --separate-stderr vibe_tool x.edit "$FIX/edit.md" "The robust part."
  silent
}

@test "--vibe an array or object in any field runs no command" {
  no_injection --vibe '{"hook_event_name":"post_tool","cwd":"/","tool_name":"file_system.write_file","tool_status":"success","tool_input":{"file_path":"a.md"}}' \
    .hook_event_name .cwd .tool_name .tool_status .tool_input.file_path
}

@test "pi extension passes a 2 MiB edit event to hook.sh and removes its temp dir" {
  command -v node >/dev/null || skip "node is not installed"
  mkdir -p "$HOME/.agents/skills" "$BATS_TEST_TMPDIR/t"
  ln -s "$SKILL" "$HOME/.agents/skills/simple-english"
  TMPDIR="$BATS_TEST_TMPDIR/t" run --separate-stderr node --input-type=module -e '
    import { execFile } from "node:child_process";
    const [ext, file] = process.argv.slice(1);
    const on = {};
    const pi = {
      on: (name, fn) => (on[name] = fn),
      exec: (cmd, args, { cwd }) => new Promise((ok) =>
        execFile(cmd, args, { cwd }, (err, stdout, stderr) => ok({ code: err ? (err.code ?? 1) : 0, stdout, stderr }))),
    };
    (await import(ext)).default(pi);
    const newText = "The robust part." + "\n".repeat(2 << 20);
    const r = await on.tool_result({ toolName: "edit", isError: false, content: [], input: { path: file, edits: [{ newText }] } }, { cwd: "/" });
    console.log(r?.content.map((c) => c.text).join("\n"));
  ' "$REPO_ROOT/dot_pi/agent/extensions/simple-english.ts" "$FIX/edit.md"
  [ "$status" -eq 0 ]
  [ "$(sed -n 2p <<<"$output")" = "  line 3, banned-word: robust" ]
  [ -z "$(ls -A "$BATS_TEST_TMPDIR/t")" ]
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

@test "neutral session_start replies with the rules as context" {
  run --separate-stderr hook <<<'{"event":"session_start"}'
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
  [ "$(jq -r .context <<<"$output")" = "Simple English rules are active. The simple-english skill has the full rule catalog and scripts/lint.sh.
$(cat "$SKILL/rules.md")" ]
  [ "$(jq -r 'keys | join(",")' <<<"$output")" = context ]
}

@test "neutral file_written lints the whole file and replies with the report" {
  run --separate-stderr file_written "$FIX/hits.md"
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
  [ "$(jq -r .report <<<"$output")" = "simple-english: hits.md has 2 hits.
  line 1, modal: might
  line 2, banned-word: robust
Fix these hits in the file you just wrote, then continue." ]
}

@test "neutral file_written with lines lints only those lines" {
  run --separate-stderr neutral --arg f "$FIX/edit.md" '{event: "file_written", cwd: "/", file: $f, lines: "3-3"}'
  [ "$status" -eq 0 ]
  [ "$(jq -r .report <<<"$output")" = "simple-english: edit.md has 1 hits.
  line 3, banned-word: robust
Fix these hits in the file you just wrote, then continue." ]
  run --separate-stderr neutral --arg f "$FIX/edit.md" '{event: "file_written", cwd: "/", file: $f, lines: "2-2"}'
  empty_json
}

@test "neutral file_written with new_text lints only matching lines" {
  run --separate-stderr neutral --arg f "$FIX/edit.md" '{event: "file_written", cwd: "/", file: $f, new_text: "The robust part."}'
  [ "$status" -eq 0 ]
  [ "$(jq -r .report <<<"$output")" = "simple-english: edit.md has 1 hits.
  line 3, banned-word: robust
Fix these hits in the file you just wrote, then continue." ]
}

@test "neutral empty new_text or empty lines replies {}" {
  run --separate-stderr neutral --arg f "$FIX/edit.md" '{event: "file_written", cwd: "/", file: $f, new_text: ""}'
  empty_json
  run --separate-stderr neutral --arg f "$FIX/edit.md" '{event: "file_written", cwd: "/", file: $f, lines: ""}'
  empty_json
}

@test "neutral ~ path expands to HOME" {
  mkdir -p "$HOME/notes"
  cp "$FIX/hits.md" "$HOME/notes/"
  run --separate-stderr file_written "~/notes/hits.md" /nowhere
  [ "$status" -eq 0 ]
  [[ "$(jq -r .report <<<"$output")" == "simple-english: hits.md has 2 hits."* ]] || false
}

@test "neutral relative path resolves against cwd, or the working directory without cwd" {
  run --separate-stderr file_written hits.md "$FIX"
  [ "$status" -eq 0 ]
  [[ "$(jq -r .report <<<"$output")" == "simple-english: hits.md has 2 hits."* ]] || false
  cd "$FIX"
  run --separate-stderr hook <<<'{"event":"file_written","file":"hits.md"}'
  [[ "$(jq -r .report <<<"$output")" == "simple-english: hits.md has 2 hits."* ]] || false
}

@test "neutral clean, non-Markdown, missing or unknown event replies {}" {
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

@test "neutral .claude path replies {}" {
  mkdir -p "$BATS_TEST_TMPDIR/repo/.claude"
  cp "$FIX/hits.md" "$BATS_TEST_TMPDIR/repo/.claude/"
  run --separate-stderr file_written "$BATS_TEST_TMPDIR/repo/.claude/hits.md"
  empty_json
}

@test "neutral bad JSON exits 0 with no non-JSON output" {
  for bad in 'not json' '{"event":' '5' '["event"]'; do
    run --separate-stderr hook <<<"$bad"
    [ "$status" -eq 0 ]
    [ -z "$stderr" ]
    [ -z "$output" ] || jq -e . <<<"$output" >/dev/null
  done
}

@test "neutral an array or object in any field runs no command" {
  no_injection "" '{"event":"file_written","cwd":"/","file":"a.md","lines":"1-1"}' .event .cwd .file .lines
  rm -r "$BATS_TEST_TMPDIR/run"
  no_injection "" '{"event":"file_written","cwd":"/","file":"a.md","new_text":"x"}' .new_text
}

@test "neutral new_text leaves no temp file" {
  mkdir "$BATS_TEST_TMPDIR/t"
  TMPDIR="$BATS_TEST_TMPDIR/t" run --separate-stderr neutral --arg f "$FIX/edit.md" '{event: "file_written", file: $f, new_text: "The robust part."}'
  [ "$status" -eq 0 ]
  [ -n "$(jq -r .report <<<"$output")" ]
  [ -z "$(ls -A "$BATS_TEST_TMPDIR/t")" ]
}

@test "neutral lint usage error replies {}" {
  run --separate-stderr neutral --arg f "$FIX/edit.md" '{event: "file_written", cwd: "/", file: $f, lines: "abc"}'
  empty_json
}

@test "neutral non-string lines or new_text replies {}" {
  for v in 5 null; do
    run --separate-stderr neutral --arg f "$FIX/edit.md" --argjson v "$v" '{event: "file_written", cwd: "/", file: $f, lines: $v}'
    empty_json
    run --separate-stderr neutral --arg f "$FIX/edit.md" --argjson v "$v" '{event: "file_written", cwd: "/", file: $f, new_text: $v}'
    empty_json
  done
}

@test "neutral session_start with an unreadable rules.md replies {}" {
  rm "$SKILL/rules.md"
  run --separate-stderr hook <<<'{"event":"session_start"}'
  empty_json
}

@test "neutral path under CLAUDE_CONFIG_DIR or a SIMPLE_ENGLISH_LINT_EXCLUDE glob replies {}" {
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

@test "neutral report caps the list at 12 hits" {
  run --separate-stderr file_written "$FIX/many.md"
  [ "$status" -eq 0 ]
  report=$(jq -r .report <<<"$output")
  [ "$(sed -n 1p <<<"$report")" = "simple-english: many.md has 14 hits." ]
  [ "$(grep -c '^  line ' <<<"$report")" -eq 12 ]
  [ "$(sed -n 14p <<<"$report")" = "  and 2 more." ]
}

@test "neutral report reply is one line with only the report key" {
  run --separate-stderr file_written "$FIX/hits.md"
  [ "$status" -eq 0 ]
  [ "$(wc -l <<<"$output")" -eq 1 ]
  [ "$(jq -r 'keys | join(",")' <<<"$output")" = report ]
}

@test "neutral input ignores mode and lines from the environment" {
  jq -nc --arg f "$FIX/edit.md" '{event: "file_written", cwd: "/", file: $f, new_text: "The robust part."}' >"$BATS_TEST_TMPDIR/in.json"
  run --separate-stderr env mode=lines lines=1-1 sh "$HOOK" <"$BATS_TEST_TMPDIR/in.json"
  [ "$status" -eq 0 ]
  [ "$(sed -n 2p <<<"$(jq -r .report <<<"$output")")" = "  line 3, banned-word: robust" ]
}

@test "neutral mktemp failure replies {} with no stderr" {
  TMPDIR="$BATS_TEST_TMPDIR/absent" run --separate-stderr neutral --arg f "$FIX/edit.md" '{event: "file_written", cwd: "/", file: $f, new_text: "x"}'
  empty_json
}

@test "neutral TERM during a new_text lint exits 0 and leaves no temp file" {
  mkdir "$BATS_TEST_TMPDIR/t"
  jq -nc --arg f "$FIX/edit.md" '{event: "file_written", cwd: "/", file: $f, new_text: "x"}' >"$BATS_TEST_TMPDIR/in.json"
  printf 'echo "$2" >"$READY"; sleep 1\n' >"$SKILL/scripts/lint.sh"
  TMPDIR="$BATS_TEST_TMPDIR/t" READY="$BATS_TEST_TMPDIR/ready" sh "$HOOK" <"$BATS_TEST_TMPDIR/in.json" &
  pid=$!
  for _ in $(seq 100); do [ -s "$BATS_TEST_TMPDIR/ready" ] && break; sleep 0.05; done
  tmp=$(cat "$BATS_TEST_TMPDIR/ready")
  [ -f "$tmp" ]
  kill -TERM "$pid"
  rc=0
  wait "$pid" || rc=$?
  [ "$rc" -eq 0 ]
  [ ! -e "$tmp" ]
}

@test "neutral TERM during a whole-file lint exits 0" {
  jq -nc --arg f "$FIX/hits.md" '{event: "file_written", cwd: "/", file: $f}' >"$BATS_TEST_TMPDIR/in.json"
  printf 'echo "$1" >"$READY"; sleep 1\n' >"$SKILL/scripts/lint.sh"
  READY="$BATS_TEST_TMPDIR/ready" sh "$HOOK" <"$BATS_TEST_TMPDIR/in.json" &
  pid=$!
  for _ in $(seq 100); do [ -s "$BATS_TEST_TMPDIR/ready" ] && break; sleep 0.05; done
  [ -s "$BATS_TEST_TMPDIR/ready" ]
  kill -TERM "$pid"
  rc=0
  wait "$pid" || rc=$?
  [ "$rc" -eq 0 ]
}
