#!/usr/bin/env bats
# Tests for starship-theme.zsh: the prompt uses the latte palette when the terminal reports light mode (DEC mode 2031).
# shellcheck disable=SC2016 # single-quoted snippets are expanded by zsh, not bash

bats_require_minimum_version 1.5.0

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  MODULE="$REPO_ROOT/private_dot_config/zsh/starship-theme.zsh"
  T="$BATS_TEST_TMPDIR"
  mkdir -p "$T/home/.config"
  printf '"$schema" = "x"\n\npalette = '"'catppuccin_mocha'"'\n[palettes.catppuccin_latte]\ntext = "#4c4f69"\n' \
    >"$T/home/.config/starship.toml"
  LIGHT="$T/cache/zsh/starship-light.toml"
}

# theme <snippet> [args...]: runs <snippet> with the module loaded, a scratch HOME and cache.
theme() {
  HOME="$T/home" XDG_CACHE_HOME="$T/cache" zsh -f -c "source '$MODULE'
    $1" zsh "${@:2}"
}

# key <light|dark> <snippet>: runs <snippet>, then the widget as zle runs it for that reply, with zle stubbed.
key() {
  local seq=$'\e[?997;1n'
  [ "$1" = light ] && seq=$'\e[?997;2n'
  theme "zle() { print -r -- \"zle \$*\" }
    $2
    KEYS=\$1 starship_theme_key; print -r -- \${STARSHIP_CONFIG-unset}" "$seq"
}

# in_pty <snippet>: runs <snippet> with the module loaded on a pty; prints its output.
in_pty() {
  HOME="$T/home" XDG_CACHE_HOME="$T/cache" perl -e 'alarm 20; exec @ARGV' zsh -f -c '
    zmodload zsh/zpty
    zpty c zsh -f -c ${(q)1}
    zpty -r c out "*END*"
    zpty -d c
    print -r -- "${out//$'"'\\r'"'}"' zsh "source '$MODULE'
    $1; print END"
}

# shell <rc> <driver>: starts `zsh -fi` on a pty, sources <rc>, runs the zpty <driver>; prints the output.
# The END line starts with spaces: right after Ctrl-C, zle can take its first key as a line of its own.
shell() {
  HOME="$T/home" XDG_CACHE_HOME="$T/cache" perl -e 'alarm 20; exec @ARGV' zsh -f -c '
    zmodload zsh/zpty zsh/zselect
    zpty c "zsh -fi"
    zpty -w c "source ${(q)1}; PS1=P%#; print -r -- RE\"\"ADY"
    zpty -r c x "*READY*"
    eval "$2"
    zpty -w c "  print -r -- E\"\"ND"
    zpty -r c out "*END*"
    zpty -d c
    print -r -- "${out//$'"'\\r'"'}"' zsh "$1" "$2"
}

@test "starship_theme_light: writes the config with the latte palette" {
  run --separate-stderr theme 'starship_theme_light && print -r -- $REPLY'
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
  [ "$output" = "$LIGHT" ]
  [ "$(sed -n 3p "$LIGHT")" = "palette = 'catppuccin_latte'" ]
  [ "$(sed '3d' "$LIGHT")" = "$(sed '3d' "$T/home/.config/starship.toml")" ]
}

@test "starship_theme_light: rewrites the file only when the source is newer" {
  theme starship_theme_light
  echo stale >"$LIGHT"
  touch -t 200001010000 "$LIGHT"
  touch -t 200001010000 "$T/home/.config/starship.toml"
  theme starship_theme_light
  [ "$(cat "$LIGHT")" = stale ]
  touch -t 203001010000 "$T/home/.config/starship.toml"
  theme starship_theme_light
  [ "$(sed -n 3p "$LIGHT")" = "palette = 'catppuccin_latte'" ]
}

@test "starship_theme_light: fails without a source config" {
  rm "$T/home/.config/starship.toml"
  run theme starship_theme_light
  [ "$status" -eq 1 ]
  [ ! -e "$LIGHT" ]
}

@test "starship_theme_key: a light reply sets the light config and redraws the prompt" {
  run key light ''
  [ "${lines[0]}" = "zle reset-prompt" ]
  [ "${lines[1]}" = "$LIGHT" ]
  [ "$(sed -n 3p "$LIGHT")" = "palette = 'catppuccin_latte'" ]
}

@test "starship_theme_key: a dark reply unsets the light config and redraws the prompt" {
  run key dark 'KEYS=$'"'"'\e[?997;2n'"'"' starship_theme_key >/dev/null'
  [ "${lines[0]}" = "zle reset-prompt" ]
  [ "${lines[1]}" = unset ]
}

@test "starship_theme_key: no redraw when the config does not change" {
  run key dark ''
  [ "$output" = unset ]
  run key light 'KEYS=$'"'"'\e[?997;2n'"'"' starship_theme_key >/dev/null'
  [ "$output" = "$LIGHT" ]
}

@test "starship_theme_key: keeps a STARSHIP_CONFIG the user set" {
  export STARSHIP_CONFIG=/mine.toml
  run key light ''
  [ "$output" = /mine.toml ]
  run key dark ''
  [ "$output" = /mine.toml ]
}

@test "starship_theme_key: a child shell can switch back the light config it inherited" {
  export STARSHIP_CONFIG="$LIGHT"
  run key dark ''
  [ "${lines[0]}" = "zle reset-prompt" ]
  [ "${lines[1]}" = unset ]
}

@test "starship_theme_line_init: turns on mode 2031 and asks for the mode; line_finish turns it off" {
  run in_pty 'starship_theme_line_init; print -n "|"; starship_theme_line_finish'
  [ "$output" = $'\e[?2031h\e[?996n|\e[?2031lEND' ] || { printf '%q\n' "$output"; false; }
}

@test "starship_theme_line_init: writes nothing when typeahead is queued" {
  run in_pty 'PENDING=3 starship_theme_line_init; print -n "|"'
  [ "$output" = '|END' ] || { printf '%q\n' "$output"; false; }
}

@test "starship_theme_line_init: writes nothing when stdout is not a terminal" {
  run theme 'starship_theme_line_init; starship_theme_line_finish'
  [ -z "$output" ]
}

@test "starship_theme: registers the hooks and key bindings only when zle is on" {
  run zsh -fi -c "zmodload zsh/zle; source '$MODULE'; add-zle-hook-widget -L; print -r -- \$zshexit_functions
    for km in emacs viins vicmd; do bindkey -M \$km '\e[?997;1n'; bindkey -M \$km '\e[?997;2n'; done" </dev/null
  [ "${lines[0]}" = "zstyle zle-line-init widgets 1:starship_theme_line_init" ]
  [ "${lines[1]}" = "zstyle zle-line-finish widgets 1:starship_theme_line_finish" ]
  [ "${lines[2]}" = starship_theme_line_finish ]
  [ "$(grep -c '" starship_theme_key$' <<<"$output")" -eq 6 ]
  run zsh -f -c "source '$MODULE'; bindkey -M emacs | grep 997"
  [ -z "$output" ]
}

@test "starship_theme: a light reply at the prompt sets the config and inserts nothing" {
  run shell "$MODULE" 'zpty -r c x "*\[\?996n*" || exit 3
    zpty -w -n c $'"'"'\e[?997;2n'"'"'
    zpty -w c "print -r -- \"C=\$STARSHIP_CONFIG\""'
  [[ "$output" == *$'\n'"C=$LIGHT"$'\n'* ]] || { echo "$output"; false; }
}

@test "starship_theme: typeahead meant for a program reaches the program" {
  printf '#!/bin/sh\nread a\necho "got=$a"\n' >"$T/ask.sh"
  chmod +x "$T/ask.sh"
  run shell "$MODULE" "zpty -w -n c \$'$T/ask.sh\\ry\\r'"
  [[ "$output" == *$'\ngot=y\n'* && "$output" != *"not found"* ]] || { echo "$output"; false; }
}

@test "starship_theme: Ctrl-C during a command drops the queued line" {
  run shell "$MODULE" 'zpty -w c "sleep 0.5"; zselect -t 20; zpty -w -n c $'"'"'sleep 3\rtouch '"$T/bad"'\r'"'"'
    zselect -t 150; zpty -w -n c $'"'"'\C-c'"'"'; zselect -t 50'
  [[ "$output" == *END* ]] || { echo "$output"; false; }
  [ ! -e "$T/bad" ]
}

@test "starship_theme: with typeahead queued, a late reply never reaches the command" {
  run shell "$MODULE" 'zpty -r c x "*\[\?996n*" || exit 3
    zpty -w c "sleep 0.3"; zselect -t 5; zpty -w -n c $'"'"'cat >'"$T/out"'\r'"'"'
    buf=; repeat 50 { while zpty -r -t c o; do buf+=$o; done; [[ $buf == *\[\?996n* ]] && break; zselect -t 2 }
    [[ $buf == *\[\?996n* ]] && { zselect -t 3; zpty -w -n c $'"'"'\e[?997;2n'"'"' }
    zselect -t 30; zpty -w -n c $'"'"'hello\r\C-d'"'"'; zselect -t 30'
  [[ "$output" == *END* ]] || { echo "$output"; false; }
  [ "$(cat "$T/out")" = hello ] || { cat -v "$T/out"; false; }
}

@test "starship_theme: Ctrl-D at an empty prompt turns mode 2031 off" {
  run env HOME="$T/home" XDG_CACHE_HOME="$T/cache" perl -e 'alarm 20; exec @ARGV' zsh -f -c '
    zmodload zsh/zpty
    zpty c "zsh -fi"
    zpty -w c "source ${(q)1}"
    zpty -r c x "*\[\?996n*" || exit 3
    zpty -w -n c $'"'"'\C-d'"'"'
    all=; while zpty -r c o; do all+=$o; done
    print -r -- "${all##*\[\?2031}"' zsh "$MODULE"
  [ "${output:0:1}" = l ] || { printf '%q\n' "$output"; false; }
}
