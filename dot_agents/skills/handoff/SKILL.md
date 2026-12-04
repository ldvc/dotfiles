---
name: handoff
description: >
  Hand off the session: write a handoff file and copy a start prompt for a
  new agent. Use for /handoff, at a phase boundary, or when the user asks to
  draft a prompt for a new agent or session.
---

# handoff

A handoff lets a fresh session continue the work without this context. The reader is an agent that knows nothing of this session.

## Steps

1. Find the repo to start in: the absolute path of the git toplevel where the work continues (`git rev-parse --show-toplevel`). If the next step is in another repo, use that repo. If there is no repo, use the current directory. Call the repo by the basename of that path.
2. If you do not know the Goal or the Next step, ask the user. Do not invent them.
3. Before you write, make sure that the content holds facts from this session, not tool output dumps. It holds no emoji and no secret: no token, password, key or credential value. Refer to a secret by its store name (for example a keychain service).
4. Write the handoff file to `${XDG_STATE_HOME:-$HOME/.local/state}/handoffs/<repo>-<timestamp>.md`. Get the timestamp with `date +%Y%m%d-%H%M`. Create the directory if it does not exist. The file has these headings, each with a few lines at most:
   - `## Goal`: what the work is for, in one or two sentences.
   - `## State`: branch, last commit (short sha and subject), what is done, what is open.
   - `## Decisions`: choices already made and why, so the next session does not reopen them.
   - `## Next step`: the one action to do first, with its signal command if there is one.
   - `## Read first`: absolute paths of the files to read before acting.
5. Write the start prompt for the new agent, one line:
   `Work in <repo path>. Read <handoff file path> and continue from its Next step.`
6. Copy the start prompt with `pbcopy`. If `pbcopy` is not on PATH, print the prompt instead.
7. Print the file path. Say if the prompt is on the clipboard. Then print this line for the user: `Start your agent in <repo path>.`
