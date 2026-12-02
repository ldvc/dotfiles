#!/usr/bin/env bats
# Tests for dot_pi/agent/extensions/simple-english.ts: the pi extension that sends neutral events to hook.sh.

bats_require_minimum_version 1.5.0

load helpers/simple_english

setup() {
  command -v node >/dev/null || skip "node is not installed"
  simple_english_setup
  EXT="$REPO_ROOT/dot_pi/agent/extensions/simple-english.ts"
  STUB="$HOME/.agents/skills/simple-english/scripts/hook.sh"
}

# stub_hook REPLY [EXIT]: hook.sh appends each stdin event to $HOME/calls and prints REPLY.
stub_hook() {
  mkdir -p "$(dirname "$STUB")"
  printf '%s' "$1" >"$HOME/reply"
  printf 'cat >>"$HOME/calls"; echo >>"$HOME/calls"; cat "$HOME/reply"; exit %s\n' "${2:-0}" >"$STUB"
}

# pi HANDLER EVENT_JSON: runs one extension handler with ctx.cwd=/work and prints its return value as JSON.
pi() {
  node --input-type=module -e '
    import { execFile } from "node:child_process";
    const [ext, name, event] = process.argv.slice(1);
    const on = {};
    const pi = {
      on: (n, fn) => (on[n] = fn),
      exec: (cmd, args) => new Promise((ok) =>
        execFile(cmd, args, (err, stdout, stderr) => ok({ code: err ? (err.code ?? 1) : 0, stdout, stderr }))),
    };
    (await import(ext)).default(pi);
    console.log(JSON.stringify((await on[name](JSON.parse(event), { cwd: "/work" })) ?? null));
  ' "$EXT" "$1" "$2"
}

tool_result() {
  pi tool_result "$(jq -nc --arg t "$1" --argjson input "$2" '{toolName: $t, isError: false, content: [{type: "text", text: "ok"}], input: $input}')"
}

calls() {
  [ "$(jq -cS . "$HOME/calls")" = "$(jq -cS . <<<"$1")" ]
}

no_calls() {
  [ ! -e "$HOME/calls" ]
}

@test "before_agent_start sends session_start and appends the reply context to the system prompt" {
  stub_hook '{"context":"RULES"}'
  run --separate-stderr pi before_agent_start '{"systemPrompt":"base"}'
  [ "$status" -eq 0 ]
  [ "$(jq -r .systemPrompt <<<"$output")" = "base

RULES" ]
  calls '{"event":"session_start"}'
}

@test "before_agent_start without a context leaves the system prompt alone" {
  stub_hook '{}'
  run --separate-stderr pi before_agent_start '{"systemPrompt":"base"}'
  [ "$output" = null ]
}

@test "write sends file_written for the whole file" {
  stub_hook '{}'
  run --separate-stderr tool_result write '{"path":"docs/a.md","content":"x"}'
  [ "$status" -eq 0 ]
  [ "$output" = null ]
  calls '{"event":"file_written","cwd":"/work","file":"docs/a.md"}'
}

@test "edit with two edits sends one call per edit and joins the reports" {
  stub_hook '{"report":"R"}'
  run --separate-stderr tool_result edit '{"path":"a.md","edits":[{"oldText":"x","newText":"One."},{"oldText":"y","newText":"Two."}]}'
  [ "$status" -eq 0 ]
  calls '{"event":"file_written","cwd":"/work","file":"a.md","new_text":"One."}
{"event":"file_written","cwd":"/work","file":"a.md","new_text":"Two."}'
  [ "$(jq -c .content <<<"$output")" = '[{"type":"text","text":"ok"},{"type":"text","text":"R\nR"}]' ]
}

@test "edit without an edits array, or with an empty one, sends nothing" {
  stub_hook '{}'
  for input in '{"path":"a.md"}' '{"path":"a.md","edits":"x"}' '{"path":"a.md","edits":[]}'; do
    run --separate-stderr tool_result edit "$input"
    [ "$output" = null ]
  done
  no_calls
}

@test "a leading @ is stripped and ~ is passed through to hook.sh" {
  stub_hook '{}'
  for path in "@docs/a.md" "~/a.md" "@~/a.md"; do
    tool_result write "$(jq -nc --arg p "$path" '{path: $p}')"
  done
  [ "$(jq -r .file "$HOME/calls")" = "docs/a.md
~/a.md
~/a.md" ]
}

@test "a failed call, another tool or a non-string path sends nothing" {
  stub_hook '{"report":"R"}'
  run --separate-stderr pi tool_result '{"toolName":"write","isError":true,"content":[],"input":{"path":"a.md"}}'
  [ "$output" = null ]
  run --separate-stderr tool_result read '{"path":"a.md"}'
  [ "$output" = null ]
  run --separate-stderr tool_result write '{"path":["a.md"]}'
  [ "$output" = null ]
  no_calls
}

@test "the reply report is appended to the tool result content" {
  stub_hook '{"report":"R"}'
  run --separate-stderr tool_result write '{"path":"a.md"}'
  [ "$status" -eq 0 ]
  [ "$(jq -c .content <<<"$output")" = '[{"type":"text","text":"ok"},{"type":"text","text":"R"}]' ]
}

@test "a bad JSON reply, or a failed hook.sh, adds nothing" {
  stub_hook 'simple-english: not json'
  run --separate-stderr tool_result write '{"path":"a.md"}'
  [ "$output" = null ]
  run --separate-stderr pi before_agent_start '{"systemPrompt":"base"}'
  [ "$output" = null ]
  stub_hook '{"report":"R","context":"RULES"}' 1
  run --separate-stderr tool_result write '{"path":"a.md"}'
  [ "$output" = null ]
  run --separate-stderr pi before_agent_start '{"systemPrompt":"base"}'
  [ "$output" = null ]
}

@test "pi extension passes a 2 MiB edit event to hook.sh and removes its temp dir" {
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
  ' "$EXT" "$FIX/edit.md"
  [ "$status" -eq 0 ]
  [ "$(sed -n 2p <<<"$output")" = "  line 3, banned-word: robust" ]
  [ -z "$(ls -A "$BATS_TEST_TMPDIR/t")" ]
}

@test "a pi.exec that outlives the 10 s timeout resolves at the timeout with nothing appended" {
  stub_hook '{"report":"R"}'
  run --separate-stderr node --input-type=module -e '
    import { mock } from "node:test";
    mock.timers.enable({ apis: ["setTimeout"] });
    const on = {};
    let called;
    const execCalled = new Promise((ok) => (called = ok));
    const pi = { on: (n, fn) => (on[n] = fn), exec: (_cmd, _args, opts) => (called(opts.timeout), new Promise(() => {})) };
    (await import(process.argv[1])).default(pi);
    let settled = false;
    const done = on.tool_result({ toolName: "write", isError: false, content: [], input: { path: "a.md" } }, { cwd: "/work" })
      .then((r) => ((settled = true), r));
    const timeout = await execCalled;
    const turn = () => new Promise((ok) => setImmediate(ok));
    mock.timers.tick(9_999);
    await turn();
    const early = settled;
    mock.timers.tick(1);
    console.log(JSON.stringify({ timeout, early, result: (await done) ?? null }));
    process.exit(0);
  ' "$EXT"
  [ "$output" = '{"timeout":10000,"early":false,"result":null}' ]
}

# real_edit FILE EDITS_JSON: runs the edit handler against the real hook.sh and prints the appended text.
real_edit() {
  mkdir -p "$HOME/.agents/skills"
  ln -sfn "$SKILL" "$HOME/.agents/skills/simple-english"
  node --input-type=module -e '
    import { execFile } from "node:child_process";
    const [ext, file, edits] = process.argv.slice(1);
    const on = {};
    const pi = {
      on: (name, fn) => (on[name] = fn),
      exec: (cmd, args, { cwd }) => new Promise((ok) =>
        execFile(cmd, args, { cwd }, (err, stdout, stderr) => ok({ code: err ? (err.code ?? 1) : 0, stdout, stderr }))),
    };
    (await import(ext)).default(pi);
    const r = await on.tool_result({ toolName: "edit", isError: false, content: [], input: { path: file, edits: JSON.parse(edits) } }, { cwd: "/" });
    console.log(r?.content.map((c) => c.text).join("\n") ?? "");
  ' "$EXT" "$1" "$2"
}

@test "pi extension reports hits from two edits in separate places" {
  doc="$BATS_TEST_TMPDIR/doc.md"
  printf '# Title\n\nThe robust part.\n\nPlain text.\n\nYou might go.\n' >"$doc"
  run --separate-stderr real_edit "$doc" '[{"newText":"The robust part."},{"newText":"You might go."}]'
  [ "$status" -eq 0 ]
  [[ "$output" == *"line 3, banned-word: robust"* ]] || false
  [[ "$output" == *"line 7"* ]] || false
}

@test "pi extension adds no hit on the line above an edit when another edit is empty" {
  doc="$BATS_TEST_TMPDIR/doc.md"
  printf '# Title\n\nThe robust part.\nPlain text.\n' >"$doc"
  run --separate-stderr real_edit "$doc" '[{"newText":""},{"newText":"Plain text."}]'
  [ "$status" -eq 0 ]
  [[ "$output" != *robust* ]] || false
}
