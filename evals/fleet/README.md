# Fleet evals

These cases replay failures that recurred in real fleet sessions, so a change to `AGENTS.md`, a skill, a hook, or a `bin/` script can be scored before it ships.
Each case is a minimal fixture home, one scripted headless Claude Code run, and a pass/fail check on what the agent actually did.

## Run

```sh
evals/fleet/run.py --list
evals/fleet/run.py --trials 3                 # score the working tree
evals/fleet/run.py --ref origin/main          # score another revision with the same cases
evals/fleet/run.py --case persistent-cd --trials 5 --keep
```

`run.py --help` owns the flags and environment variables.
A run bills the account whose config `CLAUDE_CONFIG_DIR` names, or Claude's own default config when it is unset.
Set it to choose the account, for example `CLAUDE_CONFIG_DIR=$HOME/.claude-work evals/fleet/run.py` for a work account.
A trial that ends on the account's usage limit is reported as `INFRA` and left out of the score.

## What a trial contains

Every trial builds a throwaway firstmate home from the files of the revision under test, which are the tracked and untracked, non-ignored files of the working tree or the committed files of `--ref`: `AGENTS.md`, `CLAUDE.md`, the `.claude/` hooks, `.agents/skills/`, and `bin/`.
The real session-start digest and the real PreToolUse guards run inside it.
Outward-facing tools are shims from `fakebin/` that only log their calls, no MCP server or connector loads (`--strict-mcp-config`), and tmux runs on a private server, so a trial cannot reach a live session, a forge, or a browser.
The run ends at the agent's first completed reply or at the case's time limit.

## Add or edit a case

A case is a directory under `cases/`:

- `case.json` holds the title, the real-world evidence the case came from, and the time limit.
- `prompt` is the message the agent receives.
- `setup.sh` builds the fixture with the helpers in `lib/fixture.sh`.
- `check.py` defines `check(t, ctx)` and returns pass or fail with a one-line reason, using `lib/evallib.py` to read the transcript.

Write the prompt as the captain or the brief would, and let the check judge the tool calls rather than the wording of the reply.
Prove a new case fails on the default branch with `--ref` before changing anything to make it pass.
