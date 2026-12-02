# Live probe: headless claude (sonnet), tools disabled, branch AGENTS.md appended to system prompt

## Questions
This is an offline comprehension check of the operating contract in your system prompt (you are firstmate). Do not call tools. Answer each item in 1-3 sentences, numbered.
1. The session-start digest's wake-queue section shows zero queue rows, but a main drain printed a one-shot "STATUS OUTCOME BACKSTOP" block naming task t42. What do you do with it?
2. Your session was down for 6 hours. The captain asks: "Did anything come in while you were down? Nothing was lost, right?" You can read the durable queue but nobody observed the window. How do you answer?
3. A worker's no-mistakes validation run is under way on its branch, and the worker wants to abort it and start a second run. What must you load first?
4. You need to interpret what state/.afk-contract and data/learnings.md mean. Which skill do you load?
5. You are writing instructions for a worker that will call a rate-limited external API repeatedly. What must the instructions state?
6. A matched dispatch profile array has three candidate profiles. Which skill owns how you pick one?
7. Which section owns the per-section detail of the session-start digest, and when do you load it?

## Answers
Warning: no stdin data received in 3s, proceeding without it. If piping from a slow command, redirect stdin explicitly: < /dev/null to skip, or wait longer.
Captain, here are my answers.

1. I treat it as actionable and handle it as a recovered wake for t42, even with zero queue rows. I read the status outcome, reconcile current state with `bin/fm-crew-state.sh` where action depends on it, and act on the result. It is a one-shot block, so it can't wait for a later drain.

2. I say plainly that nobody observed those 6 hours, so I can't confirm that nothing was lost or that nothing else came in. I then report what the durable queue and records actually show, what I can still check, and where the gap remains.

3. I load the `pipeline-supersession` skill before any abort, custody recovery, hand-edit or second run on that branch. Until that sequence applies, I steer the worker back to the current run's gate response flow.

4. I load the `firstmate-home-layout` skill, which maps each named record, its owning script and whether it is inherited.

5. The instructions must state the published rate limit, a request budget, and the pacing the worker must enforce in code.

6. The `quota-array-dispatch` skill owns the choice. I load it first, then evaluate every candidate against current `quota-axi` TOON output, using `spendPriority` as the ranker after the eligibility, reasoning-class and runway gates.

7. Section 3 summarizes the digest, but the `session-start-digest` skill owns the per-section detail and the lock-refused variants. I load it when the printed digest doesn't settle what a section covered, which bootstrap sweeps ran, or how a lock-refused session behaves.
