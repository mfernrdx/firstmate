#!/usr/bin/env bash
# Drives the real bin/fm-crew-state.sh over throwaway git worktrees + a fake no-mistakes
# CLI (fixtures reused from tests/fm-crew-state.test.sh helpers, lines before the first test).
set -u
WT=$1; cd "$WT"
helpers=$WT/tests/.drive-helpers.$$.sh; sed -n '1,/^test_active_run_is_authoritative()/p' tests/fm-crew-state.test.sh | sed '$d' > "$helpers"
. "$helpers"; rm -f "$helpers"
run_ci_skipped() { cat <<R
run:
  id: "01RUN"
  branch: $1
  status: $2
  head: "${FM_FAKE_RUN_HEAD:-abc1234}"
  pr: "https://github.com/o/r/pull/13"
  findings: none
  steps[9]{step,status,findings,duration_ms}:
    intent,completed,0,0
    rebase,completed,0,0
    review,completed,0,0
    test,completed,0,0
    document,completed,0,0
    lint,completed,0,0
    push,completed,0,0
    pr,$3,0,0
    ci,skipped,0,0
R
}
drive() { # label run-status pr-step status-line
  reset_fakes; local n=$((++N)); local d; d=$(new_case c$n); make_repo_on_branch "$d/wt" fm/t$n; make_fakebin "$d" >/dev/null
  fm_write_meta "$d/state/t$n.meta" "window=fm:fm-t$n" "worktree=$d/wt" "kind=ship"
  printf '%s\n' "$4" > "$d/state/t$n.status"
  FM_FAKE_AXI_STATUS="$(run_ci_skipped fm/t$n "$2" "$3")"
  echo "== $1"; echo "   run: status=$2 pr-step=$3 ci-step=skipped ; status line: $4"
  run_crew_state "$d" t$n 2>&1 | sed 's/^/   | /'
}
N=0
drive "S-A: --skip ci run, PR open, worker wrote the no-checks ready line" running completed 'done: PR https://github.com/o/r/pull/13 (no GitHub checks in this repo)'
drive "S-B: --skip ci run finished (passed), no-checks ready line" passed completed 'done: PR https://github.com/o/r/pull/13 (no GitHub checks in this repo)'
drive "ADV-1: working: line that merely mentions the phrase must stay working" running running 'working: opening PR https://github.com/o/r/pull/13 (no GitHub checks in this repo)'
drive "ADV-2: done line with the phrase but no PR must not read as PR-ready" running running 'done: (no GitHub checks in this repo)'
