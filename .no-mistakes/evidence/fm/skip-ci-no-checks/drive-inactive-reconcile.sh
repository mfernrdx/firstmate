#!/usr/bin/env bash
# Drives the real bin/fm-inactive-reconcile.sh (secondmate ledger delivery) with a child whose
# meta has no recorded pr=, so the PR must come from the child's terminal ready line.
set -u
WT=$1; cd "$WT"
helpers=$WT/tests/.drive-recon-helpers.$$.sh
sed -n '1,/^test_main_direct_terminal_presentation_receipt()/p' tests/fm-inactive-reconcile.test.sh | sed '$d' > "$helpers"
. "$helpers"; rm -f "$helpers"
drive() { # label line
  local n=$((++N)); make_world w$n; bind_secondmate local
  write_child "$MATE" child "$2"; sed -i '/^pr=/d' "$MATE/state/child.meta"
  FM_FAKE_CREW_STATE='unknown' run_reconcile "$MATE" >/dev/null 2>&1
  echo "== $1"; echo "   child terminal line: $2"
  echo "   parent mate.status: $(tail -1 "$MAIN/state/mate.status" 2>/dev/null)"
  if grep -q "pr=" "$MAIN/state/mate.status" 2>/dev/null; then echo "   => PR claimed: $(grep -o 'pr=[^ ]*' "$MAIN/state/mate.status" | tail -1)"; else echo "   => no PR claimed"; fi
}
N=0
drive "S-C: no-checks ready line delivers its PR" 'done: PR https://github.com/o/r/pull/13 (no GitHub checks in this repo)'
drive "Regression: checks-green ready line still delivers its PR" 'done: PR https://github.com/o/r/pull/14 checks green'
drive "ADV-3: phrase plus trailing prose is not a ready-signal shape" 'done: PR https://github.com/o/r/pull/15 (no GitHub checks in this repo) but reviewer wants changes'
drive "ADV-4: unparenthesised variant is not accepted" 'done: PR https://github.com/o/r/pull/16 no GitHub checks in this repo'
