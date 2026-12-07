# Starship has no light/dark palette (starship#6991): use a latte copy of the config on a light terminal background.
# The terminal reports its mode with DEC mode 2031 (contour color-palette update spec), which is on only while zle reads keys.

starship_theme_path() {
  local dir=${XDG_CACHE_HOME:-$HOME/.cache}
  [[ $dir == /* ]] || dir=$HOME/.cache
  REPLY=$dir/zsh/starship-light.toml
}

starship_theme_light() {
  emulate -L zsh
  local src=$HOME/.config/starship.toml line tmp
  local -a out
  starship_theme_path
  [[ -O ${REPLY:h} && -O $REPLY && ! $src -nt $REPLY ]] && return 0
  [[ -r $src ]] || return 1
  while IFS= read -r line || [[ -n $line ]]; do
    [[ $line == palette[\ =]* ]] && line="palette = 'catppuccin_latte'"
    out+=("$line")
  done <$src
  mkdir -p ${REPLY:h} && [[ -O ${REPLY:h} ]] || return 1
  tmp=$(mktemp $REPLY.XXXXXX) || return 1
  print -rl -- "${out[@]}" >|$tmp && mv -f $tmp $REPLY || { rm -f $tmp; return 1 }
}

starship_theme_apply() {
  emulate -L zsh
  starship_theme_path
  (( ! ${+STARSHIP_CONFIG} )) || [[ $STARSHIP_CONFIG == $REPLY ]] || return 0
  if [[ $1 == light ]]; then
    starship_theme_light && export STARSHIP_CONFIG=$REPLY
  else
    unset STARSHIP_CONFIG
  fi
}

# Bound to the replies ESC[?997;1n (dark) and ESC[?997;2n (light), so they arrive in order with the keys.
starship_theme_key() {
  emulate -L zsh
  local old=${STARSHIP_CONFIG-}
  if [[ $KEYS == *2n ]]; then
    starship_theme_apply light
  else
    starship_theme_apply dark
  fi
  [[ ${STARSHIP_CONFIG-} == $old ]] || zle reset-prompt
}

# With typeahead, zle can accept the line before the reply comes, and the command would read the reply.
starship_theme_line_init() { if [[ -t 1 ]] && (( PENDING == 0 )); then print -n '\e[?2031h\e[?996n'; fi }
starship_theme_line_finish() { if [[ -t 1 ]]; then print -n '\e[?2031l'; fi }

if [[ -o zle ]]; then
  autoload -Uz add-zsh-hook add-zle-hook-widget
  zle -N starship_theme_key
  () {
    local km
    for km in emacs viins vicmd; do
      bindkey -M $km '\e[?997;1n' starship_theme_key '\e[?997;2n' starship_theme_key
    done
  }
  add-zle-hook-widget line-init starship_theme_line_init
  add-zle-hook-widget line-finish starship_theme_line_finish
  # Ctrl-D on an empty line exits without line-finish.
  add-zsh-hook zshexit starship_theme_line_finish
fi
