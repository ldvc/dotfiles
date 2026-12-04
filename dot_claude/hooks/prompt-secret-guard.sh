#!/bin/bash
# Block a prompt that holds a secret, so it never reaches the model. Fails open with a warning: the threat is an accidental paste, and failing closed would block every prompt on a host without jq.

command -v jq >/dev/null || { printf '%s\n' '{"systemMessage":"prompt-secret-guard: jq missing, guard off"}'; exit 0; }

reason='Prompt not sent: it looks like it holds a secret (AWS key, GitHub token, JWT or private key). Store the value with pass insert <name> or in the macOS keychain, and reference it by name instead. The prompt can still be in local session files, so rotate a live secret.'

# Prefixes need a key body after them, so prose and identifiers such as publicKeyJwk pass.
if jq -e '.prompt | strings | test("AKIA[0-9A-Z]{16}|ghp_[A-Za-z0-9]{36}|\\beyJ[A-Za-z0-9_-]{10,}|eyJ[A-Za-z0-9_-]{10,}\\.[A-Za-z0-9_-]*\\.|-----BEGIN [A-Z ]*PRIVATE KEY")' >/dev/null 2>&1; then
  # Exit 2 keeps the block if the JSON fails validation; suppressOriginalPrompt keeps the secret out of the block message.
  jq -nc --arg r "$reason" '{decision: "block", reason: $r, hookSpecificOutput: {hookEventName: "UserPromptSubmit", suppressOriginalPrompt: true}}'
  printf '%s\n' "$reason" >&2
  exit 2
fi
exit 0
