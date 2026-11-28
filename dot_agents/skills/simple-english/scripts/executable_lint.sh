#!/bin/sh
# Ported from evals/ste_lint.py of the simple-english plugin (MIT).

usage() {
  [ -n "$1" ] && echo "lint.sh: $1" >&2
  echo "usage: lint.sh [--type procedural|descriptive] [--lines A-B,C-D | --new-text TEXTFILE] FILE" >&2
  echo "       lint.sh [--type procedural|descriptive] --diff [--cached] [FILE...]" >&2
  exit 2
}

type=descriptive lines='' newtext='' diff='' cached=''
while [ $# -gt 0 ]; do
  case $1 in
    --type) [ $# -ge 2 ] || usage "missing value after --type"; type=$2; shift 2 ;;
    --lines) [ $# -ge 2 ] || usage "missing value after --lines"; lines=$2; shift 2 ;;
    --new-text) [ $# -ge 2 ] || usage "missing value after --new-text"; newtext=$2; shift 2 ;;
    --diff) diff=1; shift ;;
    --cached) cached=1; shift ;;
    --) shift; break ;;
    -*) usage "unknown option $1" ;;
    *) break ;;
  esac
done

case $type in
  procedural) limit=20 ;;
  descriptive) limit=25 ;;
  *) usage "unknown --type $type" ;;
esac
if [ -n "$lines" ]; then
  printf '%s\n' "$lines" | grep -Eqx '[0-9]+-[0-9]+(,[0-9]+-[0-9]+)*' || usage "bad --lines $lines"
fi
[ -n "$lines" ] && [ -n "$newtext" ] && usage "--lines and --new-text exclude each other"
[ -n "$cached" ] && [ -z "$diff" ] && usage "--cached needs --diff"
[ -n "$diff" ] && { [ -n "$lines" ] || [ -n "$newtext" ]; } && usage "--diff excludes --lines and --new-text"

# awk reads a relative operand like x=y.md as a variable assignment.
safe() { case $1 in /*) printf '%s\n' "$1" ;; *) printf './%s\n' "$1" ;; esac; }

tsv="$(dirname "$0")/banned-words.tsv"
[ -r "$tsv" ] || usage "cannot read $tsv"
tsv=$(safe "$tsv")

lint_file() {
  LINT_NAME=$1 LINT_RANGES=$2 LINT_LIMIT=$limit awk -F '\t' '
    FNR == NR { if ($1 != "") { t = tolower($1); gsub(/ /, "[ \t\n]+", t); alt = alt (alt == "" ? "" : "|") t }; next }
    { sub(/\r$/, ""); L[FNR] = $0; n = FNR }

    function cut(s) { return length(s) > 80 ? substr(s, 1, 80) "..." : s }
    function inrange(a, b,   k) {
      if (ranges == "") return 1
      for (k = a; k <= b; k++) if (k in R) return 1
      return 0
    }
    function add(line, a, b, msg) {
      if (!inrange(a, b)) return
      H[line] = H[line] name ":" line ": " msg "\n"
      found = 1
    }
    function flush() {
      if (nw >= 2 && nw > limit) add(sl, sl, el, "sentence-length: " nw " words (limit " limit "): " cut(st))
      if (semi) add(semi, sl, el, "semicolon: " cut(st))
      nw = 0; st = ""; semi = 0
    }
    function feed(s, i,   w, k, m, t) {
      m = split(s, w, " ")
      for (k = 1; k <= m; k++) {
        if (nw++ == 0) sl = i
        el = i
        st = st (st == "" ? "" : " ") w[k]
        if (!semi && index(w[k], ";")) semi = i
        t = w[k]
        while (t != "" && index(closers, substr(t, length(t), 1))) t = substr(t, 1, length(t) - 1)
        if (t ~ /[.!?:]$/) flush()
      }
    }
    function isref(s,   k) {
      if (!sub(/^[ \t]*\[/, "", s) || substr(s, 1, 1) == "^") return 0
      k = index(s, "]")
      return k > 1 && substr(s, k + 1, 1) == ":"
    }

    END {
      name = ENVIRON["LINT_NAME"]; ranges = ENVIRON["LINT_RANGES"]; limit = ENVIRON["LINT_LIMIT"] + 0
      banned = "^(" alt ")[a-z0-9]*"
      closers = "*_)\"\047]"
      split("should would may might could", mw, " ")
      for (k in mw) MODAL[mw[k]] = 1
      m = split(ranges, rr, ",")
      for (k = 1; k <= m; k++) {
        split(rr[k], ab, "-")
        for (j = ab[1] + 0; j <= ab[2] + 0 && j <= n; j++) R[j] = 1
      }

      # shortcut: cost grows with the square of line length, use a one-pass scanner if minified Markdown matters.
      fmend = 0
      if (L[1] == "---") for (i = 2; i <= n && !fmend; i++) if (L[i] == "---" || L[i] == "...") fmend = i
      for (i = 1; i <= n; i++) {
        s = L[i]; S[i] = ""
        if (i <= fmend) continue
        sub(/^[ \t]*(>[ \t]*)+/, "", s)
        if (fence != "") {
          r = s; gsub(/[ \t]/, "", r)
          if (r ~ /^(`+|~+)$/ && substr(r, 1, 1) == substr(fence, 1, 1) && length(r) >= length(fence)) fence = ""
          flush(); continue
        }
        while (match(s, /`[^`]+`/)) s = substr(s, 1, RSTART - 1) "CODESPAN" substr(s, RSTART + RLENGTH)
        if (incomment) {
          if (!(k = index(s, "-->"))) { flush(); continue }
          s = substr(s, k + 3); incomment = 0
        }
        while (k = index(s, "<!--")) {
          e = index(substr(s, k + 2), "-->")
          if (!e) { s = substr(s, 1, k - 1); incomment = 1; break }
          s = substr(s, 1, k - 1) " " substr(s, k + e + 4)
        }
        if (match(s, /^[ \t]*(([-*+]|[0-9]+\.)[ \t]+)?(```+|~~~+)/)) { fence = substr(s, RSTART, RLENGTH); sub(/^[^`~]*/, "", fence); flush(); continue }
        if (s ~ /^#+([ \t]|$)/ || s ~ /^[ \t]*$/ || s ~ /^[ \t]*\|[ \t:|-]+\|[ \t]*$/ || isref(s)) { flush(); continue }
        while (match(s, /\]\([^)]*\)/)) s = substr(s, 1, RSTART) substr(s, RSTART + RLENGTH)
        while (match(s, /https?:\/\/[^ \t]+/)) s = substr(s, 1, RSTART - 1) "URL" substr(s, RSTART + RLENGTH)
        gsub(/&([Nn][Bb][Ss][Pp]|[Aa][Mm][Pp]|[Ll][Tt]|[Gg][Tt]|[Qq][Uu][Oo][Tt]|[Aa][Pp][Oo][Ss]|#[0-9]+|#[Xx][0-9A-Fa-f]+);/, "\\&", s)
        S[i] = s
        if (s ~ /^[ \t]*\|.*\|[ \t]*$/) {
          flush()
          sub(/^[ \t]*\|/, "", s); sub(/\|[ \t]*$/, "", s)
          m = split(s, cell, "|")
          for (k = 1; k <= m; k++) { feed(cell[k], i); flush() }
          continue
        }
        if (match(s, /^[ \t]*([-*+]|[0-9]+\.)[ \t]+/)) { flush(); s = substr(s, RSTART + RLENGTH) }
        feed(s, i)
      }
      flush()

      for (i = 1; i <= n; i++) {
        if (S[i] == "" || !inrange(i, i + 1)) continue
        lw = tolower(S[i]); nl = (i < n) ? "\n" S[i + 1] : ""
        p = 1
        while (match(substr(lw, p), /[a-z0-9]+/)) {
          ws = p + RSTART - 1; wl = RLENGTH; p = ws + wl
          if ((substr(lw, ws, wl) in MODAL) && inrange(i, i)) add(i, i, i, "modal: " substr(S[i], ws, wl))
          # Window runs into the next line so a multi-word term can wrap.
          win = substr(S[i], ws) nl
          if (match(tolower(win), banned)) {
            hit = substr(win, 1, RLENGTH); gsub(/[ \t\n]+/, " ", hit)
            add(i, i, i + (RLENGTH > length(S[i]) - ws + 1), "banned-word: " hit)
            if (ws + RLENGTH > p) p = ws + RLENGTH
          }
        }
      }

      for (i = 1; i <= n; i++) if (i in H) printf "%s", H[i]
      exit found
    }
  ' "$tsv" "$3"
}

worst() { [ "$1" -gt "$rc" ] && rc=$1; }
rc=0

if [ -n "$diff" ]; then
  top=$(git rev-parse --show-toplevel 2>/dev/null) || usage "--diff needs a git work tree"
  patch=$(git -c core.quotePath=false diff ${cached:+--cached} -U0 --no-color --no-ext-diff --no-textconv --no-relative \
      --src-prefix=a/ --dst-prefix=b/ -- "$@") || exit 2
  list=$(printf '%s\n' "$patch" | awk '
    function out() { if (path ~ /\.md$/ && r != "") print path "\t" r; path = ""; r = "" }
    /^diff / { out(); hdr = 1; next }
    hdr && /^\+\+\+ b\// { path = substr($0, 7); sub(/\t$/, "", path) }
    /^@@ / { hdr = 0 }
    /^@@ / && path != "" && match($0, /\+[0-9]+(,[0-9]+)?/) {
      c = split(substr($0, RSTART + 1, RLENGTH - 1), a, ",")
      d = (c > 1) ? a[2] : 1
      if (d > 0) r = r (r == "" ? "" : ",") a[1] "-" (a[1] + d - 1)
    }
    END { out() }')
  tmp=$(mktemp) || exit 2
  trap 'rm -f "$tmp"' EXIT
  tab=$(printf '\t')
  while IFS=$tab read -r path ranges; do
    [ -n "$path" ] || continue
    if [ -n "$cached" ]; then
      git show ":0:$path" > "$tmp" || { rc=2; continue; }
      lint_file "$path" "$ranges" "$tmp"
    else
      lint_file "$path" "$ranges" "$(safe "$top/$path")"
    fi
    worst $?
  done <<EOF
$list
EOF
  exit "$rc"
fi

[ $# -eq 1 ] || usage "expected one FILE"
[ -f "$1" ] && [ -r "$1" ] || usage "cannot read $1"

if [ -n "$newtext" ]; then
  [ -r "$newtext" ] || usage "cannot read $newtext"
  [ -s "$newtext" ] || exit 0
  lines=$(awk '
    { sub(/\r$/, "") }
    FNR == NR { T[++m] = $0; next }
    { L[++n] = $0 }
    function ends(s, t) { return length(s) >= length(t) && substr(s, length(s) - length(t) + 1) == t }
    END {
      while (m > 0 && T[m] == "") m--
      if (m == 0) exit
      for (i = 1; i + m - 1 <= n; i++) {
        if (m == 1) ok = index(L[i], T[1]) > 0
        else {
          ok = ends(L[i], T[1]) && index(L[i + m - 1], T[m]) == 1
          for (j = 2; ok && j < m; j++) ok = (L[i + j - 1] == T[j])
        }
        if (!ok) continue
        if (b && i <= b + 1) { if (i + m - 1 > b) b = i + m - 1; continue }
        if (b) { printf "%s%d-%d", sep, a, b; sep = "," }
        a = i; b = i + m - 1
      }
      if (b) printf "%s%d-%d\n", sep, a, b
    }' "$(safe "$newtext")" "$(safe "$1")")
  [ -n "$lines" ] || exit 0
fi

lint_file "$1" "$lines" "$(safe "$1")"
