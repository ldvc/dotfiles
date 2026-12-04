#!/usr/bin/env bats
# Tests for dot_claude/hooks/prompt-secret-guard.sh: UserPromptSubmit block on a secret in the prompt.

bats_require_minimum_version 1.5.0

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  HOOK="$REPO_ROOT/dot_claude/hooks/prompt-secret-guard.sh"
  # Built from parts so no scanner sees a whole secret in this file.
  AWS_KEY="AKIA""ABCDEFGHIJ234567"
  GH_TOKEN="ghp""_aBcDeFgHiJkLmNoPqRsTuVwXyZ0123456789"
  JWT="ey""JhbGciOiJIUzI1NiJ9.ey""JzdWIiOiJ4In0.c2lnbmF0dXJl"
  BEGIN="-----""BEGIN"
  JWE_HEAD="ey""JhbGciOiJkaXIiLCJlbmMiOiJBMjU2R0NNIn0"
}

guard() {
  jq -n --arg p "$1" '{hook_event_name: "UserPromptSubmit", prompt: $p}' | bash "$HOOK"
}

assert_blocked() {
  local secret="$1"
  [ "$status" -eq 2 ]
  [ "$(jq -r .decision <<<"$output")" = "block" ]
  [ "$(jq -r .hookSpecificOutput.hookEventName <<<"$output")" = "UserPromptSubmit" ]
  [ "$(jq -r .hookSpecificOutput.suppressOriginalPrompt <<<"$output")" = "true" ]
  [[ "$(jq -r .reason <<<"$output")" == *"pass"*"keychain"* ]] || false
  [[ "$stderr" == *"pass"*"keychain"* ]] || false
  [[ "$output" != *"$secret"* ]] || false
  [[ "$stderr" != *"$secret"* ]] || false
}

@test "blocks an AWS access key ID" {
  run --separate-stderr guard "use $AWS_KEY for the bucket"
  assert_blocked "$AWS_KEY"
}

@test "blocks a GitHub token" {
  run --separate-stderr guard "token is $GH_TOKEN"
  assert_blocked "$GH_TOKEN"
}

@test "blocks a JWT" {
  run --separate-stderr guard "Authorization: Bearer $JWT"
  assert_blocked "$JWT"
}

@test "blocks a JWE glued to the text before it" {
  run --separate-stderr guard "token%3D$JWE_HEAD..aXY.Y3Q.dGFn"
  assert_blocked "$JWE_HEAD"
}

@test "blocks a multi-line private key block" {
  key="$BEGIN OPENSSH PRIVATE KEY-----
b3BlbnNzaC1rZXktdjEAAAAABG5vbmUAAAAEbm9uZQAAAAAAAAABAAAAMwAAAAtzc2gtZW
-----END OPENSSH PRIVATE KEY-----"
  run --separate-stderr guard "why does ssh reject this key?
$key"
  assert_blocked "b3BlbnNzaC1rZXktdjEAAAAABG5v"
}

@test "blocks RSA and encrypted private key headers" {
  for kind in RSA ENCRYPTED; do
    run --separate-stderr guard "$BEGIN $kind PRIVATE KEY-----"
    assert_blocked "nothing-to-leak"
  done
  run --separate-stderr guard "$BEGIN PRIVATE KEY-----"
  assert_blocked "nothing-to-leak"
}

@test "lets a certificate through" {
  run --separate-stderr guard "$BEGIN CERTIFICATE-----"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "lets prose and identifiers with the JWT prefix through" {
  for p in "rename publicKeyJwk to jwk" "rename publicKeyJwkThumbprintValue" "a JWT header starts with ey""J in base64"; do
    run --separate-stderr guard "$p"
    [ "$status" -eq 0 ]
    [ -z "$output" ]
  done
}

@test "lets a clean prompt through silently" {
  run --separate-stderr guard "refactor the AKIA docs and the ghp_ prefix check"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ -z "$stderr" ]
}

@test "fails open on garbage stdin" {
  run --separate-stderr bash "$HOOK" <<<'not json'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ -z "$stderr" ]
}

@test "fails open on a missing prompt field" {
  run --separate-stderr bash "$HOOK" <<<'{"hook_event_name":"UserPromptSubmit"}'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ -z "$stderr" ]
}

@test "fails open without jq, with a warning to the user" {
  run --separate-stderr env PATH=/nonexistent /bin/bash "$HOOK" <<<"{\"prompt\":\"$AWS_KEY\"}"
  [ "$status" -eq 0 ]
  [ "$(jq -r .systemMessage <<<"$output")" = "prompt-secret-guard: jq missing, guard off" ]
  [ -z "$stderr" ]
}
