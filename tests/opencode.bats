#!/usr/bin/env bats
# Tests for private_dot_config/opencode/plugins/simple-english.ts: the opencode plugin (V1 server and V2 setup) that sends neutral events to hook.sh.

bats_require_minimum_version 1.5.0

load helpers/simple_english

setup() {
  command -v node >/dev/null || skip "node is not installed"
  simple_english_setup
  PLUGIN="$REPO_ROOT/private_dot_config/opencode/plugins/simple-english.ts"
  STUB="$HOME/.agents/skills/simple-english/scripts/hook.sh"
}

# stub_hook REPLY: hook.sh appends each stdin event to $HOME/calls and prints REPLY.
stub_hook() {
  mkdir -p "$(dirname "$STUB")"
  printf '%s' "$1" >"$HOME/reply"
  printf 'cat >>"$HOME/calls"; echo >>"$HOME/calls"; cat "$HOME/reply"\n' >"$STUB"
}

# opencode PATH HOOK ARG: runs one plugin hook and prints what it left in its output object as JSON.
# V1 gets directory /work. V2 sessions live in /proj/sub, and ctx.location is /fallback.
opencode() {
  node --input-type=module -e '
    const [plugin, path, name, arg] = process.argv.slice(1);
    const { server, setup } = (await import(plugin)).default;
    const a = JSON.parse(arg || "{}");
    if (path === "v1") {
      const hooks = await server({ directory: "/work" });
      const output = name === "rules" ? { system: [] } : { output: "ok" };
      await hooks[name === "rules" ? "experimental.chat.system.transform" : "tool.execute.after"](a.input ?? {}, output);
      console.log(JSON.stringify(output));
    } else {
      const hooks = {};
      await setup({
        location: { directory: "/fallback" },
        session: {
          get: async ({ sessionID }) => {
            if (sessionID !== "s1") throw new Error("no session");
            return { location: { directory: "/proj" }, subpath: "sub" };
          },
          hook: async (n, fn) => (hooks["session." + n] = fn),
        },
        tool: { hook: async (n, fn) => (hooks["tool." + n] = fn) },
      });
      const event = name === "rules" ? { system: [] } : { sessionID: "s1", status: "completed", result: { output: "ok" }, ...a };
      await hooks[name === "rules" ? "session.context" : "tool.execute.after"](event);
      console.log(JSON.stringify(name === "rules" ? event.system : event.result));
    }
  ' "$PLUGIN" "$1" "$2" "${3:-}"
}

v1_tool() {
  opencode v1 tool "$(jq -nc --arg t "$1" --argjson args "$2" '{input: {tool: $t, args: $args}}')"
}

v2_tool() {
  local extra=${3:-'{}'}
  opencode v2 tool "$(jq -nc --arg t "$1" --argjson input "$2" "{tool: \$t, input: \$input} + $extra")"
}

calls() {
  [ "$(jq -cS . "$HOME/calls")" = "$(jq -cS . <<<"$1")" ]
}

no_calls() {
  [ ! -e "$HOME/calls" ]
}

@test "V1 sends session_start and pushes the reply context into the system prompt" {
  stub_hook '{"context":"RULES"}'
  run --separate-stderr opencode v1 rules
  [ "$status" -eq 0 ]
  [ "$output" = '{"system":["RULES"]}' ]
  calls '{"event":"session_start"}'
}

@test "V2 sends session_start and pushes the reply context into the system prompt" {
  stub_hook '{"context":"RULES"}'
  run --separate-stderr opencode v2 rules
  [ "$status" -eq 0 ]
  [ "$output" = '[{"type":"text","text":"RULES"}]' ]
  calls '{"event":"session_start"}'
}

@test "V1 write sends file_written for the whole file" {
  stub_hook '{}'
  run --separate-stderr v1_tool write '{"filePath":"a.md","content":"x"}'
  [ "$output" = '{"output":"ok"}' ]
  calls '{"event":"file_written","cwd":"/work","file":"a.md"}'
}

@test "V1 edit sends file_written with new_text from newString" {
  stub_hook '{}'
  run --separate-stderr v1_tool edit '{"filePath":"a.md","oldString":"x","newString":"New."}'
  calls '{"event":"file_written","cwd":"/work","file":"a.md","new_text":"New."}'
}

@test "V2 write and edit send file_written in the session directory" {
  stub_hook '{}'
  v2_tool write '{"path":"a.md","content":"x"}'
  v2_tool edit '{"path":"b.md","oldString":"x","newString":"New."}'
  calls '{"event":"file_written","cwd":"/proj/sub","file":"a.md"}
{"event":"file_written","cwd":"/proj/sub","file":"b.md","new_text":"New."}'
}

@test "V2 falls back to the plugin directory when the session lookup fails" {
  stub_hook '{}'
  v2_tool write '{"path":"a.md"}' '{sessionID: "gone"}'
  calls '{"event":"file_written","cwd":"/fallback","file":"a.md"}'
}

@test "V1 appends the reply report to the tool output" {
  stub_hook '{"report":"R"}'
  run --separate-stderr v1_tool write '{"filePath":"a.md"}'
  [ "$output" = '{"output":"ok\n\nR"}' ]
}

@test "V2 appends the reply report to the result content, from output or content" {
  stub_hook '{"report":"R"}'
  run --separate-stderr v2_tool write '{"path":"a.md"}'
  [ "$(jq -c .content <<<"$output")" = '"ok\n\nR"' ]
  run --separate-stderr v2_tool edit '{"path":"a.md","newString":"x"}' '{result: {content: [{type: "text", text: "ok"}]}}'
  [ "$(jq -c .content <<<"$output")" = '[{"type":"text","text":"ok"},{"type":"text","text":"R"}]' ]
}

@test "V2 with a status other than completed sends nothing" {
  stub_hook '{"report":"R"}'
  run --separate-stderr v2_tool write '{"path":"a.md"}' '{status: "error"}'
  [ "$output" = '{"output":"ok"}' ]
  no_calls
}

@test "another tool or a non-string path sends nothing" {
  stub_hook '{"report":"R"}'
  run --separate-stderr v1_tool read '{"filePath":"a.md"}'
  [ "$output" = '{"output":"ok"}' ]
  run --separate-stderr v2_tool write '{"path":["a.md"]}'
  [ "$output" = '{"output":"ok"}' ]
  no_calls
}

@test "a bad JSON reply adds nothing on either path" {
  stub_hook 'simple-english: not json'
  run --separate-stderr v1_tool write '{"filePath":"a.md"}'
  [ "$output" = '{"output":"ok"}' ]
  run --separate-stderr v2_tool write '{"path":"a.md"}'
  [ "$output" = '{"output":"ok"}' ]
  run --separate-stderr opencode v1 rules
  [ "$output" = '{"system":[]}' ]
  run --separate-stderr opencode v2 rules
  [ "$output" = '[]' ]
}

@test "a hook.sh that outlives the 10 s timeout resolves at the timeout with nothing appended" {
  mkdir -p "$(dirname "$STUB")"
  printf '%s\n' "trap 'exit 0' TERM" 'sleep 3' 'echo "{\"report\":\"R\"}"' >"$STUB"
  run --separate-stderr node --input-type=module -e '
    import { mock } from "node:test";
    const { server } = (await import(process.argv[1])).default;
    mock.timers.enable({ apis: ["setTimeout"] });
    const hooks = await server({ directory: "/work" });
    const output = { output: "ok" };
    let settled = false;
    const started = Date.now();
    const done = hooks["tool.execute.after"]({ tool: "write", args: { filePath: "a.md" } }, output).then(() => (settled = true));
    const turn = () => new Promise((ok) => setImmediate(ok));
    await turn();
    mock.timers.tick(9_999);
    await turn();
    const early = settled;
    mock.timers.tick(1);
    await done;
    console.log(JSON.stringify({ early, output, waited: Date.now() - started >= 2000 }));
    process.exit(0);
  ' "$PLUGIN"
  [ "$output" = '{"early":false,"output":{"output":"ok"},"waited":false}' ]
}

# real_tool TOOL ARGS_JSON: runs the V1 tool hook against the real hook.sh and prints the tool output.
real_tool() {
  mkdir -p "$HOME/.agents/skills"
  ln -sfn "$SKILL" "$HOME/.agents/skills/simple-english"
  v1_tool "$@" | jq -r .output
}

@test "V1 write against the real hook.sh appends the lint report" {
  run --separate-stderr real_tool write "$(jq -nc --arg f "$FIX/edit.md" '{filePath: $f}')"
  [ "$status" -eq 0 ]
  [[ "$output" == "ok"*"line 3, banned-word: robust"* ]] || false
}

@test "V1 edit against the real hook.sh reports only the lines of newString" {
  doc="$BATS_TEST_TMPDIR/doc.md"
  printf '# Title\n\nThe robust part.\n\nYou might go.\n' >"$doc"
  run --separate-stderr real_tool edit "$(jq -nc --arg f "$doc" '{filePath: $f, oldString: "x", newString: "You might go."}')"
  [ "$status" -eq 0 ]
  [[ "$output" == *"line 5"* ]] || false
  [[ "$output" != *robust* ]] || false
}
