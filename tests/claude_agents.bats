#!/usr/bin/env bats
# Tests for dot_claude/agents/: Claude Code ignores unknown frontmatter keys, so a typo would silently drop the model, the effort or the tool limits.

setup() {
  AGENTS_DIR="${AGENTS_DIR:-$(cd "$BATS_TEST_DIRNAME/.." && pwd)/dot_claude/agents}"
}

frontmatter() {
  awk 'NR == 1 && $0 == "---" { inside = 1; next } inside && $0 == "---" { exit } inside' "$1"
}

@test "each agent sets model, effort and denies Edit, Write and Agent" {
  local f fm
  for f in "$AGENTS_DIR"/*.md; do
    fm="$(frontmatter "$f")"
    grep -q '^model: [a-z]' <<<"$fm" || { echo "$f: no model"; return 1; }
    grep -q '^effort: [a-z]' <<<"$fm" || { echo "$f: no effort"; return 1; }
    local deny
    deny="$(grep '^disallowedTools:' <<<"$fm")" || { echo "$f: no disallowedTools"; return 1; }
    for t in Edit Write Agent; do
      grep -qw "$t" <<<"$deny" || { echo "$f: disallowedTools lacks $t"; return 1; }
    done
  done
}
