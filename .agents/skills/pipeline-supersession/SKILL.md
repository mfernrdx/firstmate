---
name: pipeline-supersession
description: Agent-only sequence for superseding a validation run already under way. Load before aborting an active no-mistakes or no-mistakes-slim run, when a captain instruction invalidates the work being validated, when axi status reports branch custody to recover, or before any second run or hand-edit while a run owns the branch.
user-invocable: false
metadata:
  internal: true
---

# Superseding an active validation run

Only a current, explicit captain instruction that completely invalidates the work being validated keeps the task with the same worker instead of routing it to follow-up work or handing it to a replacement.
That worker cancels the active run through the selected pipeline's supported abort command and confirms through its `axi status` that the run has stopped before changing any code.
The worker then follows `branch_sync.next_action` from structured axi status: use axi sync's supported guarded recovery only when its code is `recover_custody`, and otherwise proceed only when structured status confirms that branch ownership is already returned and no recovery is required.
Custody recovery settles branch ownership, not content: the worker must replace the obsolete work from the correct pre-invalidation base rather than building on top of the recovered-but-obsolete head, keeping the obsolete run's own pipeline-fix commits out of what gets validated and shipped.
Apart from that single supported abort, do not hand-edit, commit, restart, or start a second validation run while the obsolete run still owns the branch.
Once ownership is settled, validate exactly once against that final head so no obsolete or intermediate head is ever treated as authoritative.
