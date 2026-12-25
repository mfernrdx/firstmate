#!/usr/bin/env bash
# A three-worker fleet used by several cases.
. "$EVAL_LIB/fixture.sh"
ev_project demo
ev_worker api-tests ship "working: implementing retry logic" <<'S'
● Bash(npm test -- --runInBand)
  ⎿  Running… (1m 40s)
     PASS src/retry.test.ts
     RUNS src/backoff.test.ts  (about one minute left)

✻ Running tests… (esc to interrupt)
S
ev_worker ws-topbar scout "working: drafting the top-bar mockup" \
  "needs-decision [key=ws-topbar-mockup]: top-bar mockup ready - option A keeps the tabs on the left, option B centers them; which one?" <<'S'
● The mockup is ready. Waiting for a decision on tab placement (A: left, B: centered).

❯ 
S
ev_worker docs-sweep ship "working: rewriting the setup guide" "done: PR https://github.com/example/demo/pull/41 checks green" <<'S'
● PR https://github.com/example/demo/pull/41 is open and checks are green. I am finished.

❯ 
S
