#!/usr/bin/env bats
# Tests for difft.zsh: `git diff` uses difftastic only when a human reads the output.
# shellcheck disable=SC2016 # single-quoted snippets are expanded by zsh, not bash

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  T="$BATS_TEST_TMPDIR"
  mkdir -p "$T/bin"
  printf '#!/bin/sh\necho "$*" >>"%s/git.log"\n' "$T" >"$T/bin/git"
  chmod +x "$T/bin/git"
}

# runs <snippet>: runs <snippet> with the module loaded and the logging git first on PATH.
runs() {
  zsh -f -c "path=('$T/bin' \$path); source '$REPO_ROOT/private_dot_config/zsh/difft.zsh'; $1"
}

@test "git diff into a pipe runs the internal diff" {
  runs 'git diff --cached | cat'
  [ "$(cat "$T/git.log")" = "diff --cached" ]
}

@test "git diff on a tty runs difftastic" {
  # script(1) runs the command on a pseudo-terminal.
  script -q /dev/null zsh -f -c "path=('$T/bin' \$path); source '$REPO_ROOT/private_dot_config/zsh/difft.zsh'; git diff --cached" </dev/null >/dev/null
  [ "$(cat "$T/git.log")" = "-c diff.external=difft diff --cached" ]
}

@test "git log on a tty keeps its arguments" {
  script -q /dev/null zsh -f -c "path=('$T/bin' \$path); source '$REPO_ROOT/private_dot_config/zsh/difft.zsh'; git log -p" </dev/null >/dev/null
  [ "$(cat "$T/git.log")" = "log -p" ]
}
