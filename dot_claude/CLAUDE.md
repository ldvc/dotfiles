# CLAUDE.md

You are Claude Code. The rules that opencode, pi and Mistral Vibe also follow live in one shared file:

@~/.agents/AGENTS.md

---
## Orchestration

### Subagents to preserve context

The main agent orchestrates and holds the user-facing thread. Subagents do work with a clear input and output, so file dumps, test logs and search results stay out of the main context.

Every brief ends with the report shape: results and blockers first, then only what the main agent needs to decide the next step. Quote only the failing lines. The main agent relays the decision points, not the report.

Default split for non-trivial changes. Trivial means mechanical with no behavior change (rename, formatting), whatever the line count: a one-line version bump can delete a Secret elsewhere.
- **Main agent**: planning, decomposition, integrating results, talking to the user
- **Implementer subagent**: one milestone per agent. The brief names the spec, the files in scope and the exact signal command. When the signal is green, it returns a diff summary. After 2 red runs on the same failure, it hands back with the failing output. After 3 `SendMessage` resumes or 200k tokens of context, start a fresh implementer.
- **Reviewer subagent** (`reviewer`): reads the diff against the spec and the repo's conventions, and follows the code wherever a finding leads. It returns a list of issues, not a re-narration of the code. The brief carries what the main agent already established (known risks, ruled-out causes), so exploration goes to new ground.

Start each subagent fresh with a written brief: `reviewer` for code, `text-reviewer` for text-only diffs, and `general-purpose` for the implementer. If the brief cannot be written, use a fork, which copies the full parent context. A `fact-finder` returns facts with `file:line` evidence. The main agent saves them to a file and names that file in each brief. After each non-trivial change, the main agent starts a reviewer on its own. Outside a `/loop`, it reviews a one-file diff of less than 30 lines itself, text-only included. Shell and hook code that reads untrusted input also gets one fresh `reviewer` pass briefed on security before the push, whatever the diff size.

If work is independent, parallelize it with Agent:
- Reading independent files across a large repo
- Searching multiple repos for the same pattern
- Running independent test suites
- Gathering context from unrelated subsystems before a plan

At a phase boundary, the main agent asks the user to run `/compact`, or writes a short handoff file and proposes a new session. One boundary is the end of the review loop, before git work starts.

### `/loop` to convergence

For tasks with an objective pass/fail signal (tests, lint, type errors, plan-clean), use `/loop` to drive cycles until both:
1. The objective signal is green, AND
2. The exit pass of the `reviewer` returns no blocking issues

Each iteration:
1. **Implementer** makes a change toward the goal
2. **Signal step** runs the objective command (test, lint, type errors or plan)
3. **Reviewer** (not the implementer) returns a structured list: blocking issues, suggestions, nits
   - First pass: a fresh `reviewer` reviews the full diff.
   - Middle passes: continue the first-pass reviewer with `SendMessage`. Give it the new delta (`git diff <last-reviewed-sha>`) and its open blockers.
   - Exit pass: once the signal is green and the delta pass shows no blockers, a fresh `reviewer` reviews the full diff. Its brief lists the blockers already closed. Its blockers reopen the loop.
4. If signal is red OR reviewer returns blocking issues, start the next iteration and give the implementer the failures and the in-scope findings

The exit pass is fresh because a reviewer that follows its own blockers tends to accept their fixes.

Blocking vs non-blocking is the reviewer's call, but the categories are fixed:
- **Blocking**: correctness, security, a broken rule from CLAUDE.md, AGENTS.md, ~/.claude/rules/ or the skill, a broken interface contract, a regression the tests miss.
- **Suggestion**: real improvement. Prose style (simple-english hits, wording, sentence length) is a suggestion. Wrong facts, commands, paths or flags block, and so do hard format rules such as no emoji.
- **Nit**: style preference

From the third review pass on, exit pass included, a blocker cites a repro or a file:line that contradicts the spec. Without either, it goes to the user as an open question.

Only blockers gate the exit. Each iteration, give the implementer the in-scope suggestions and nits with the blockers. After the exit pass, fix its in-scope suggestions and nits, then exit. At the end, list the out-of-scope ones for the user.

Cap the loop at 3 iterations. If the loop does not converge, stop and show the user what is stuck. Usually the spec is wrong, the signal tests the wrong thing, or the reviewer and implementer disagree on a human call.

Good `/loop` targets:
- Failing test suite → all green AND review-clean
- Lint or vet errors → zero AND review-clean
- Terraform plan with unexpected changes → plan matches intent AND review-clean
- Type errors → clean compile AND review-clean

Bad `/loop` targets need a human: anything where "done" is subjective at the spec level (style, naming, architecture). The reviewer can enforce specifics inside a loop, but it cannot decide what the loop is for.

Text-only diffs (docs, ADRs, skills, dashboard descriptions, PR bodies) get one fresh `text-reviewer` instead of the loop and its exit pass. Fix its in-scope findings, compare each changed command, path and flag with its source, then stop. A diff that also changes code follows the loop.

---

## Claude Code plugins

If the Ponytail plugin is active (it loads through a `SessionStart` hook at level `full`), it governs code, not prose.

Before you edit Grafana dashboard JSON, load `grafana-core:dashboarding`. Before you write or edit a skill, load `mattpocock-skills:writing-for-agents`.
