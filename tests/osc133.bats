#!/usr/bin/env bats
# Tests for osc133.zsh: each prompt sends OSC 133 marks, so the terminal can jump between prompts.
# shellcheck disable=SC2016 # single-quoted snippets are expanded by zsh, not bash

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
}

@test "osc133_prompt: marks the end of the last command with its status, then the prompt start" {
  run zsh -f -c "source '$REPO_ROOT/private_dot_config/zsh/osc133.zsh'; (exit 3); osc133_prompt"
  [ "$output" = $'\e]133;D;3\a\e]133;A\a' ]
}

@test "osc133_prompt: registers a precmd hook when zle is on" {
  run zsh -fi -c "zmodload zsh/zle; source '$REPO_ROOT/private_dot_config/zsh/osc133.zsh'
    print -r -- \${precmd_functions[(r)osc133_prompt]}" </dev/null
  [ "$output" = osc133_prompt ]
}
