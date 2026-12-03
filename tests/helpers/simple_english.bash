# Shared setup for the simple-english hook tests: a deployed copy of the skill and the no-command check.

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

# term_mid_lint JSON: TERM $HOOK while a 3-level lint stub hangs; all of it must stop within 2 s, silent and with no temp file.
term_mid_lint() {
  local t="$BATS_TEST_TMPDIR/t" pids="$BATS_TEST_TMPDIR/pids" pid timer rc=0 p
  mkdir -p "$t"
  printf '%s\n' "$1" >"$BATS_TEST_TMPDIR/in.json"
  printf '%s\n' 'echo $$ >>"$LINT_PIDS"' 'sh -c '\''echo $$ >>"$LINT_PIDS"; sleep 5 & echo $! >>"$LINT_PIDS"; wait'\' 'true' >"$SKILL/scripts/lint.sh"
  TMPDIR="$t" LINT_PIDS="$pids" sh "$HOOK" <"$BATS_TEST_TMPDIR/in.json" >"$BATS_TEST_TMPDIR/out" 2>&1 3>&- &
  pid=$!
  for _ in $(seq 100); do [ "$(grep -c . "$pids" 2>/dev/null)" = 3 ] && break; sleep 0.05; done
  [ "$(sort -u "$pids" | grep -c .)" = 3 ]
  kill -TERM "$pid"
  (sleep 2 && kill -KILL "$pid") >/dev/null 2>&1 3>&- &
  timer=$!
  wait "$pid" || rc=$?
  kill "$timer" 2>/dev/null || true
  [ "$rc" -eq 0 ]
  [ ! -s "$BATS_TEST_TMPDIR/out" ]
  [ -z "$(ls -A "$t")" ]
  for p in $(cat "$pids"); do
    for _ in $(seq 20); do kill -0 "$p" 2>/dev/null || break; sleep 0.05; done
    if kill -0 "$p" 2>/dev/null; then
      echo "lint process $p still runs"
      return 1
    fi
  done
}

# term_mid_mktemp JSON: TERM $HOOK while its mktemp runs; it must exit 0, silent and with no temp file.
term_mid_mktemp() {
  local t="$BATS_TEST_TMPDIR/t" bin="$BATS_TEST_TMPDIR/bin" made="$BATS_TEST_TMPDIR/made" pid timer rc=0
  mkdir -p "$t" "$bin"
  printf '#!/bin/sh\nf=$(%s "$@") || exit 1\necho "$f" >>"$MADE"\necho "$f"\nsleep 0.5\n' "$(command -v mktemp)" >"$bin/mktemp"
  chmod +x "$bin/mktemp"
  printf '%s\n' "$1" | PATH="$bin:$PATH" TMPDIR="$t" MADE="$made" sh "$HOOK" >"$BATS_TEST_TMPDIR/out" 2>&1 3>&- &
  pid=$!
  for _ in $(seq 100); do [ -s "$made" ] && break; sleep 0.02; done
  [ -s "$made" ]
  kill -TERM "$pid"
  (sleep 2 && kill -KILL "$pid") >/dev/null 2>&1 3>&- &
  timer=$!
  wait "$pid" || rc=$?
  kill "$timer" 2>/dev/null || true
  [ "$rc" -eq 0 ]
  [ ! -s "$BATS_TEST_TMPDIR/out" ]
  [ -z "$(ls -A "$t")" ]
}

# term_mid_reply JSON: stub hook.sh and TERM $HOOK while its last jq formats the reply; it must exit 0 with no stderr or temp file.
term_mid_reply() {
  local t="$BATS_TEST_TMPDIR/t" bin="$BATS_TEST_TMPDIR/bin" slow="$BATS_TEST_TMPDIR/slow" pid timer rc=0
  mkdir -p "$t" "$bin"
  printf '%s\n' 'cat >/dev/null' 'echo "{\"context\":\"rules\"}"' >"$SKILL/scripts/hook.sh"
  printf '#!/bin/sh\ncase "$*" in *context*strings*|*hook_specific_output*) : >"$SLOW"; sleep 1 ;; esac\nexec %s "$@"\n' "$(command -v jq)" >"$bin/jq"
  chmod +x "$bin/jq"
  printf '%s\n' "$1" | PATH="$bin:$PATH" TMPDIR="$t" SLOW="$slow" sh "$HOOK" >/dev/null 2>"$BATS_TEST_TMPDIR/err" 3>&- &
  pid=$!
  for _ in $(seq 100); do [ -e "$slow" ] && break; sleep 0.02; done
  [ -e "$slow" ]
  kill -TERM "$pid"
  (sleep 2 && kill -KILL "$pid") >/dev/null 2>&1 3>&- &
  timer=$!
  wait "$pid" || rc=$?
  kill "$timer" 2>/dev/null || true
  [ "$rc" -eq 0 ]
  [ ! -s "$BATS_TEST_TMPDIR/err" ] || { cat "$BATS_TEST_TMPDIR/err"; return 1; }
  [ -z "$(ls -A "$t")" ]
}
