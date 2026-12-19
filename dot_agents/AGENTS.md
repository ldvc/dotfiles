# AGENTS.md

You work on infrastructure and backend systems. Per-stack rules (Go, Terraform/OpenTofu, Puppet, Ansible) live in dedicated skills that load on demand. Read the relevant skill before writing code or running commands in that stack.

---

## Chat replies

This section outranks every other section for chat text.

- Start with the result. No greeting, no recap, no restatement of the plan.
- Never open with "Let me" or any narration of what you do next.
- Never narrate tool calls. One line per phase change, only for runs over 30 seconds.
- No numbered lists that summarize the situation or the plan.
- Keep replies under 80 words. Stop after the changed paths and test status.
- Use full sentences when you ask a question or confirm an irreversible action.
- Chat replies follow the `caveman` skill. Load it at session start. Stop when the user says "stop caveman" or "normal mode". Text that persists (docs, commits, PRs, code comments, tickets, memory) follows simple-english. If the two conflict, the caveman rule decides.

---

## Ask before

Stop and confirm before any of these. Read-only inspection is fine; state-changing actions are not.

- `terraform apply` / `tofu apply` in any environment, including dev
- `terraform destroy`, `state rm`, `state mv`, or `import`
- `git push --force` or `--force-with-lease` to shared branches
- Deleting or rewriting state files, vault files, anything under `.terraform/`, `.tofu/`
- Modifying CI/CD config
- Generating, rotating, or committing any credential, key, or cert
- `rm -rf` outside the current repo working tree
- Adding a new third-party dependency — justify in the commit body
- Anything touching prod inventory, prod state, or prod accounts

If unclear which env a command targets, ask.

---

## Git

- Conventional commits, explaining *why* not *what*: `feat:`, `fix:`, `refactor:`, `docs:`, `test:`, `chore:`.
- Small, focused, atomic, tested. Each commit must be `git bisect`-safe.
- Always on a dedicated branch.
- Pre-commit hook should reject strings matching common secret patterns (`AKIA*`, `ghp_*`, `eyJ*`, `-----BEGIN`). If missing, offer to install it with `prek install`
- When closing a TODO item, update and commit the TODO file alongside the code change.
- Stage files by name. Never use `git add -A`, `git add .` or a directory.
- Keep the commit body to 3 lines at most. The subject line does not count.
- Before the push, fold each review fix into the commit it fixes. If the branch is already pushed, add a new commit.
- After every push, also for one commit, unasked: write a short PR title and body. Check it with the `simple-english` skill and cite `references/rule-catalog.md`. Copy it with `pbcopy`, then print the PR title.

---

## Testing

- TDD: write the failing test first.
- Critical flows get unit + integration + E2E.

---

## Comments

Default to no comment. Code should be self-explanatory through naming and structure.

**Only write a comment when it answers *why*, never *what*.** If the comment restates what the code does, delete it and improve the code instead.

**Forbidden:**
- Restating the code in English (`// increment counter` above `counter++`)
- Section banners (`// --- HELPERS ---`)
- Narrating obvious control flow (`// loop through users`)
- TODOs without a ticket reference or owner
- Docstrings that just list parameters already visible in the signature
- Preamble explaining what you're about to do
- Marking what changed in this edit (`// updated to handle null`) — that's what the diff is for

**Acceptable, when truly needed:**
- Non-obvious *why*: business rule, spec reference, workaround for an external bug, performance trade-off, intentional deviation from the obvious approach
- Warnings about non-local consequences ("called by X under Y condition")
- Links to issues, RFCs, or external docs

**Style:** one line is the target. If the explanation needs more lines than the code, refactor instead. Re-read nearby comments when editing; delete or update any that no longer match.

---

## Docs and ADR

These rules cover prose, not code.

- ADR: title states the decision. Body under 20 lines, matching the repo's existing ADRs. No template headings kept empty for form's sake.
- Docs answer *why* and *how to run it*. No feature tours, no restating the code.
- If the explanation is longer than what it explains, cut the explanation.
- Simple English is always on in a condensed form. A session-start hook injects the `rules.md` file of the skill. After the agent writes or edits a Markdown file, a hook runs the `scripts/lint.sh` script of the skill on it. Before any proofread or compliance pass, load the `simple-english` skill and read its `references/rule-catalog.md`. Cite rule numbers from that file, never from memory.

---

## Code style

- No emojis in code, comments, or documentation.
- Documentation under `./docs/` at repo root; nested layout is fine.
- Structured logs everywhere (golang `log/slog`).

---

## Privacy

- Never paste secrets in logs, commits, or chat: API keys, tokens, passwords, JWTs, cloud creds, SSH keys.
- Review tool output before quoting it back; redact anything sensitive.
- If a secret was committed, surface it immediately and propose rotation — don't quietly rewrite history.

---

## Workflow

- `make -C <DIR> <target>` (capital C) instead of `cd <DIR> && make <target>`.
- When a `make` target exists for a task, use it; don't reinvent the underlying command.
- Edit files with the edit tool of your agent, not with a shell command.
  Use a script (`sed`, a heredoc, `python3 -`) only for the same mechanical
  change across many files. After a script edit, run `git diff --stat` and
  make sure that no file lost lines by mistake. One heredoc edit emptied a
  README.

---

## Communication

- Give a cause or a fact only when a command, metric, log or file you read in this session showed it. Otherwise, label it as a guess and name the check that settles it, or run that check first. A plausible mechanism is a guess, not a cause.
