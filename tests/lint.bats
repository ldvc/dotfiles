#!/usr/bin/env bats
# Tests for dot_agents/skills/simple-english/scripts/executable_lint.sh: Markdown prose linter (sentence length, semicolon, modal, banned word).

bats_require_minimum_version 1.5.0

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  LINT="$REPO_ROOT/dot_agents/skills/simple-english/scripts/executable_lint.sh"
  FIX="$BATS_TEST_DIRNAME/fixtures/simple-english"
  # The user global config signs commits and sets diff options.
  export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
}

lint() {
  sh "$LINT" "$@"
}

hits() {
  grep -c ": $1: " <<<"$output" || true
}

@test "slop fixture gives length, modal, banned-word hits and one semicolon" {
  run --separate-stderr lint --type procedural "$FIX/slop.md"
  [ "$status" -eq 1 ]
  [ -z "$stderr" ]
  [ "$(hits sentence-length)" -ge 1 ]
  [ "$(hits modal)" -ge 1 ]
  [ "$(hits banned-word)" -ge 1 ]
  [ "$(hits semicolon)" -eq 1 ]
  grep -Eq ": sentence-length: [0-9]+ words \(limit 20\): Leveraging our robust .{58}\.\.\.$" <<<"$output"
}

@test "clean fixture gives no output and exit 0" {
  run --separate-stderr lint --type procedural "$FIX/clean.md"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ -z "$stderr" ]
}

@test "delve and landscape are two banned-word hits" {
  run --separate-stderr lint "$FIX/delve.md"
  [ "$status" -eq 1 ]
  [ "$output" = "$FIX/delve.md:1: banned-word: delve
$FIX/delve.md:1: banned-word: landscape" ]
}

@test "table rows give no sentence-length hit" {
  run --separate-stderr lint "$FIX/table.md"
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
  [ "$(hits sentence-length)" -eq 0 ]
}

@test "list items give no sentence-length hit" {
  run --separate-stderr lint "$FIX/list.md"
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
  [ "$(hits sentence-length)" -eq 0 ]
}

@test "bold label and list give no sentence-length hit" {
  run --separate-stderr lint "$FIX/label-list.md"
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
  [ "$(hits sentence-length)" -eq 0 ]
}

@test "a table cell with should gives one modal hit" {
  run --separate-stderr lint "$FIX/table-modal.md"
  [ "$status" -eq 1 ]
  [ "$output" = "$FIX/table-modal.md:3: modal: should" ]
}

@test "30-word prose gives a sentence-length hit" {
  run --separate-stderr lint "$FIX/long-prose.md"
  [ "$status" -eq 1 ]
  [ "$output" = "$FIX/long-prose.md:1: sentence-length: 30 words (limit 25): $(printf "a %.0s" $(seq 29))a" ]
}

@test "code fences, inline code, front matter and headings are ignored" {
  run --separate-stderr lint "$FIX/code.md"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ -z "$stderr" ]
}

@test "a hit on a later line reports that line" {
  run --separate-stderr lint "$FIX/later-line.md"
  [ "$status" -eq 1 ]
  [ "$output" = "$FIX/later-line.md:5: modal: could" ]
}

@test "procedural flags a 22-word sentence that descriptive accepts" {
  run --separate-stderr lint "$FIX/twenty-two.md"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  run --separate-stderr lint --type procedural "$FIX/twenty-two.md"
  [ "$status" -eq 1 ]
  [[ "$output" == "$FIX/twenty-two.md:1: sentence-length: 22 words (limit 20): one two"* ]] || false
}

@test "--lines keeps a sentence crossing into the range and drops hits outside it" {
  run --separate-stderr lint --lines 4-4 "$FIX/lines.md"
  [ "$status" -eq 1 ]
  [[ "$output" == "$FIX/lines.md:3: sentence-length: 26 words (limit 25): "* ]] || false
  [ "$(wc -l <<<"$output")" -eq 1 ]
  run --separate-stderr lint --lines 1-1,5-5 "$FIX/lines.md"
  [ "$output" = "$FIX/lines.md:1: modal: could
$FIX/lines.md:5: modal: might" ]
}

@test "--new-text lints only the lines that match the text" {
  run --separate-stderr lint --new-text "$FIX/new-text.txt" "$FIX/new-text.md"
  [ "$status" -eq 1 ]
  [ "$output" = "$FIX/new-text.md:3: modal: might
$FIX/new-text.md:4: banned-word: robust" ]
}

@test "--new-text with no occurrence or empty text gives nothing" {
  printf 'absent text' > "$BATS_TEST_TMPDIR/absent.txt"
  : > "$BATS_TEST_TMPDIR/empty.txt"
  run --separate-stderr lint --new-text "$BATS_TEST_TMPDIR/absent.txt" "$FIX/new-text.md"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  run --separate-stderr lint --new-text "$BATS_TEST_TMPDIR/empty.txt" "$FIX/new-text.md"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

git_repo() {
  repo="$(mktemp -d "$BATS_TEST_TMPDIR/repo.XXXXXX")"
  git -C "$repo" init -q
  git -C "$repo" config user.email t@example.com
  git -C "$repo" config user.name t
  printf 'You could restart it.\nThis line is clean.\n' > "$repo/a.md"
  printf 'You could restart it.\n' > "$repo/b.txt"
  git -C "$repo" add .
  git -C "$repo" commit -qm init
}

@test "--diff lints only added lines of .md files in the working tree" {
  git_repo
  printf 'You could restart it.\nThis line is clean.\nYou might stop it.\n' > "$repo/a.md"
  printf 'You could restart it.\nYou might stop it.\n' > "$repo/b.txt"
  cd "$repo"
  run --separate-stderr lint --diff
  [ "$status" -eq 1 ]
  [ "$output" = "a.md:3: modal: might" ]
}

@test "--diff --cached lints the staged content of added lines" {
  git_repo
  printf 'You could restart it.\nThe robust part.\nThis line is clean.\n' > "$repo/a.md"
  git -C "$repo" add a.md
  printf 'You could restart it.\nThe plain part.\nThis line is clean.\nYou might stop it.\n' > "$repo/a.md"
  cd "$repo"
  run --separate-stderr lint --diff --cached
  [ "$status" -eq 1 ]
  [ "$output" = "a.md:2: banned-word: robust" ]
  run --separate-stderr lint --diff --cached b.txt
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "usage error exits 2 with a message on stderr" {
  run --separate-stderr lint --type wrong "$FIX/clean.md"
  [ "$status" -eq 2 ]
  [ -n "$stderr" ]
  run --separate-stderr lint
  [ "$status" -eq 2 ]
  run --separate-stderr lint --lines x "$FIX/clean.md"
  [ "$status" -eq 2 ]
}

@test "--new-text finds multi-line text in a CRLF file" {
  printf 'Ok.\r\nYou might stop.\r\nThe robust part.\r\n' > "$BATS_TEST_TMPDIR/crlf.md"
  printf 'You might stop.\nThe robust part.' > "$BATS_TEST_TMPDIR/t.txt"
  run --separate-stderr lint --new-text "$BATS_TEST_TMPDIR/t.txt" "$BATS_TEST_TMPDIR/crlf.md"
  [ "$status" -eq 1 ]
  [ "$output" = "$BATS_TEST_TMPDIR/crlf.md:2: modal: might
$BATS_TEST_TMPDIR/crlf.md:3: banned-word: robust" ]
}

@test "--new-text lints every occurrence" {
  run --separate-stderr lint --new-text "$FIX/new-text-twice.txt" "$FIX/new-text-twice.md"
  [ "$status" -eq 1 ]
  [ "$output" = "$FIX/new-text-twice.md:2: modal: might
$FIX/new-text-twice.md:4: modal: might" ]
}

@test "--new-text ignores trailing newlines of the text" {
  run --separate-stderr lint --new-text "$FIX/new-text-trailing.txt" "$FIX/new-text.md"
  [ "$status" -eq 1 ]
  [ "$output" = "$FIX/new-text.md:3: modal: might" ]
}

@test "--new-text stays fast on a 20000-line file" {
  big="$BATS_TEST_TMPDIR/big.md"
  awk 'BEGIN { for (i = 1; i <= 20000; i++) print "Line " i " is fine." }' > "$big"
  printf 'You might stop it.\n' >> "$big"
  printf 'is fine.\nLine' > "$BATS_TEST_TMPDIR/t.txt"
  printf 'You might stop it.' > "$BATS_TEST_TMPDIR/u.txt"
  start=$SECONDS
  run --separate-stderr lint --new-text "$BATS_TEST_TMPDIR/t.txt" "$big"
  [ "$status" -eq 0 ]
  run --separate-stderr lint --new-text "$BATS_TEST_TMPDIR/u.txt" "$big"
  [ "$output" = "$big:20001: modal: might" ]
  [ $((SECONDS - start)) -lt 3 ]
}

@test "a relative FILE with = is a file, printed as given" {
  cp "$FIX/delve.md" "$BATS_TEST_TMPDIR/x=y.md"
  cd "$BATS_TEST_TMPDIR"
  run --separate-stderr lint x=y.md
  [ "$status" -eq 1 ]
  [ "$output" = "x=y.md:1: banned-word: delve
x=y.md:1: banned-word: landscape" ]
}

@test "link targets, reference definitions, entities, comments and quote markers give no hit" {
  run --separate-stderr lint "$FIX/false-positives.md"
  [ "$status" -eq 1 ]
  [ "$output" = "$FIX/false-positives.md:13: modal: could" ]
}

@test "underscore is a word boundary" {
  run --separate-stderr lint "$FIX/boundary.md"
  [ "$output" = "$FIX/boundary.md:1: banned-word: robust
$FIX/boundary.md:1: modal: should" ]
}

@test "unclosed front matter is not front matter" {
  run --separate-stderr lint "$FIX/unclosed-front-matter.md"
  [ "$output" = "$FIX/unclosed-front-matter.md:2: modal: could" ]
}

@test "a fence closes only on the same char, enough length and no info string" {
  run --separate-stderr lint "$FIX/fences.md"
  [ "$status" -eq 1 ]
  [ "$output" = "$FIX/fences.md:13: modal: might" ]
}

@test "--diff ignores pure deletions and removed or added lines that look like headers" {
  git_repo
  printf 'You could restart it.\n-- a\nThis line is clean.\nOne.\nTwo.\n' > "$repo/a.md"
  git -C "$repo" commit -qam lines
  printf 'You could restart it.\n++ b\nThis line is clean.\nTwo.\nYou might stop.\n' > "$repo/a.md"
  cd "$repo"
  git diff --no-ext-diff -U0 a.md | grep -q '^@@ -4 +3,0 @@'
  run --separate-stderr lint --diff
  [ "$status" -eq 1 ]
  [ "$output" = "a.md:5: modal: might" ]
}

@test "--diff handles a space and non-ASCII chars in a subdirectory path" {
  git_repo
  mkdir -p "$repo/sub dir"
  printf 'Clean.\n' > "$repo/sub dir/é b.md"
  git -C "$repo" add .
  git -C "$repo" commit -qm sub
  printf 'Clean.\nYou might stop.\n' > "$repo/sub dir/é b.md"
  cd "$repo/sub dir"
  run --separate-stderr lint --diff
  [ "$status" -eq 1 ]
  [ "$output" = "sub dir/é b.md:2: modal: might" ]
}

@test "a comment opener inside inline code does not hide the rest of the file" {
  run --separate-stderr lint "$FIX/comment-in-code.md"
  [ "$status" -eq 1 ]
  [ "$output" = "$FIX/comment-in-code.md:3: modal: should" ]
}

@test "footnote text is linted" {
  run --separate-stderr lint "$FIX/footnote.md"
  [ "$status" -eq 1 ]
  [ "$output" = "$FIX/footnote.md:3: modal: should
$FIX/footnote.md:3: banned-word: robust" ]
}

@test "only known HTML entities hide their semicolon" {
  run --separate-stderr lint "$FIX/entities.md"
  [ "$status" -eq 1 ]
  [ "$output" = "$FIX/entities.md:1: semicolon: We fund R&D; you might agree.
$FIX/entities.md:1: modal: might" ]
}

@test "the merged cells of a table row exceed the limit, the split cells do not" {
  row=$(sed -n 3p "$FIX/table.md" | tr -d '|')
  [ "$(wc -w <<<"$row")" -gt 25 ]
}

@test "a semicolon hit reports the line of the semicolon" {
  run --separate-stderr lint "$FIX/semicolon-line.md"
  [ "$status" -eq 1 ]
  [[ "$output" == "$FIX/semicolon-line.md:2: semicolon: This sentence starts"* ]] || false
}

@test "a sentence end before closing bold is a boundary" {
  run --separate-stderr lint "$FIX/bold-end.md"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "an empty comment does not open a comment" {
  run --separate-stderr lint "$FIX/empty-comment.md"
  [ "$status" -eq 1 ]
  [ "$output" = "$FIX/empty-comment.md:3: modal: should" ]
}

@test "a fence opener after a list marker is a fence" {
  run --separate-stderr lint "$FIX/list-fence.md"
  [ "$status" -eq 1 ]
  [ "$output" = "$FIX/list-fence.md:4: modal: might
$FIX/list-fence.md:8: modal: may" ]
}

@test "a banned term that wraps onto a line in range is a hit" {
  run --separate-stderr lint --lines 2-2 "$FIX/wrap-term.md"
  [ "$status" -eq 1 ]
  [ "$output" = "$FIX/wrap-term.md:1: banned-word: in conclusion" ]
}

@test "--diff ignores diff.relative from a subdirectory" {
  git_repo
  mkdir "$repo/sub"
  printf 'Clean.\n' > "$repo/sub/c.md"
  git -C "$repo" add .
  git -C "$repo" commit -qm sub
  git -C "$repo" config diff.relative true
  printf 'Clean.\nYou might stop.\n' > "$repo/sub/c.md"
  cd "$repo/sub"
  run --separate-stderr lint --diff
  [ "$status" -eq 1 ]
  [ "$output" = "sub/c.md:2: modal: might" ]
}

@test "--diff --cached reads a staged file whose name looks like a stage" {
  git_repo
  printf 'You might stop.\n' > "$repo/1:b.md"
  git -C "$repo" add .
  cd "$repo"
  run --separate-stderr lint --diff --cached
  [ "$status" -eq 1 ]
  [ "$output" = "1:b.md:1: modal: might" ]
}

@test "no banned term starts with another term" {
  run awk -F '\t' '{ t[NR] = tolower($1) } END { for (i in t) for (j in t) if (i != j && index(t[j], t[i]) == 1) print t[j] " starts with " t[i] }' \
    "$(dirname "$LINT")/banned-words.tsv"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}
