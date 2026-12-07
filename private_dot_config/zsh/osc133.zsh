# OSC 133 marks each prompt, so a terminal such as Rex can jump between prompts (⌘↑/⌘↓).
# zsh has no PROMPT_COMMAND, and starship sends no OSC 133 for zsh.
osc133_prompt() { print -n "\e]133;D;$?\a\e]133;A\a" }

if [[ -o zle ]]; then
  autoload -Uz add-zsh-hook
  add-zsh-hook precmd osc133_prompt
fi
