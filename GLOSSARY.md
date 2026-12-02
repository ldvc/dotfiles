# Dotfiles

This repo holds the shell, editor and coding-agent configuration that chezmoi applies to the home directory of each Mac.

## Coding agents

**Host**:
A coding-agent program that loads the shared agent rules and skills. The hosts are Claude Code, pi, opencode and Mistral Vibe.
_Avoid_: agent, client

**Host adapter**:
The part of a host integration that translates between the host and the simple-english core. It turns the host's hook events into neutral events, and the core's reply into the host's own output.
_Avoid_: plugin, wrapper, shim

**Simple-english core**:
The host-independent part of the simple-english hook. It takes a neutral event and returns a rules injection or a lint report.
_Avoid_: hook (alone), Claude hook

**Neutral event**:
A host-independent message that tells the simple-english core what happened: a session start, or a file that the host wrote.
_Avoid_: Claude event, hook payload

**Rules injection**:
The text that a host adds once to the model's context, when a session or a host process starts. It makes the model follow the simple-english rules.
_Avoid_: system prompt

**Lint report**:
The list of simple-english hits in a file that the host just wrote, which the host gives back to the model.
_Avoid_: lint output, warnings
