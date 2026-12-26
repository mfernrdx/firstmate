#!/usr/bin/env bash
# Runs the real bin/fm-watch.sh against a disposable parent state holding
# delivered+escalated pending-reply records, lets it poll unchanged, then appends
# a correlated parent report and checks the watcher resolved the record.
set -u
W=$1 SCRATCH=$2
. "$W/tests/wake-helpers.sh"
TMP_ROOT=$SCRATCH; mkdir -p "$TMP_ROOT"
. "$W/bin/fm-marker-lib.sh"; . "$W/bin/fm-pending-reply-lib.sh"
dir=$(make_case watch-escalated); state="$dir/state"; fakebin="$dir/fakebin"; mate="$dir/mate"
home=$dir; mkdir -p "$mate/state"
export FM_HOME=$home
cat > "$state/hibit.meta" <<M
window=sess:fm-hibit
endpoint_task_id=hibit
worktree=$mate
project=$mate
home=$mate
harness=echo
kind=secondmate
mode=secondmate
M
printf 'working: unrelated progress\n' > "$state/hibit.status"
printf 'working: child progress\n' > "$mate/state/child.status"
corrs=()
for i in 1 2 3 4 5 6; do
  c=$(fm_pending_reply_create "$home" "$state" hibit "request $i")
  fm_pending_reply_mark_delivered "$state" "$c"
  fm_pending_reply_set "$(fm_pending_reply_path "$state" "$c")" phase escalated
  corrs+=("$c")
done
prime_status_seen "$state" "$state/hibit.status"
g() { fm_pending_reply_get "$(fm_pending_reply_path "$state" "$1")" "$2"; }
out="$dir/watch.out"
PATH="$fakebin:$PATH" FM_STATE_OVERRIDE="$state" FM_CREW_STATE_BIN="$fakebin/fm-crew-state.sh" \
  FM_POLL=1 FM_SIGNAL_GRACE=1 FM_CHECK_INTERVAL=999999 FM_HEARTBEAT=999999 FM_HOME="$home" "$W/bin/fm-watch.sh" > "$out" 2> "$dir/watch.err" &
pid=$!
sleep 4
echo "watcher alive after 4s of unchanged polls: $(kill -0 $pid 2>/dev/null && echo yes || echo no)"
echo "beat file present: $([ -f "$state/.last-watcher-beat" ] && echo yes || echo no)"
echo "records after unchanged polls: $(for c in "${corrs[@]}"; do printf '%s ' "$(g "$c" phase)"; done)"
printf 'done [corr=%s]: late parent report\n' "${corrs[0]}" >> "$state/hibit.status"
printf 'done [corr=%s]: wrong home\n' "${corrs[1]}" >> "$mate/state/child.status"
for i in $(seq 1 60); do
  [ "$(g "${corrs[0]}" phase)" = resolved ] && [ "$(g "${corrs[1]}" wrong_home_hits)" = 1 ] && break
  sleep 0.2
done
echo "after parent report: ${corrs[0]} phase=$(g "${corrs[0]}" phase)"
echo "after wrong-home line: ${corrs[1]} phase=$(g "${corrs[1]}" phase) wrong_home_hits=$(g "${corrs[1]}" wrong_home_hits)"
echo "untouched: ${corrs[2]} phase=$(g "${corrs[2]}" phase)"
kill $pid 2>/dev/null; wait $pid 2>/dev/null
echo "watcher stdout: $(cat "$out")"; echo "watcher stderr tail: $(tail -3 "$dir/watch.err")"
