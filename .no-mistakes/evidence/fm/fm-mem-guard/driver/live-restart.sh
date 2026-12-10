#!/usr/bin/env bash
# S9b: once-per-episode across a watcher restart, real /proc/meminfo, after the first wake is consumed.
set -u
WT=$1
. "$WT/tests/wake-helpers.sh"
unset FM_MEMINFO_PATH FM_SPAWN_MEMORY_FLOOR_MB
WATCH="$WT/bin/fm-watch.sh"
TMP_ROOT=$(fm_test_tmproot fm-mem-live-restart)
dir=$(make_case restart); state="$dir/state"; mkdir -p "$dir/config"; echo 1 > "$dir/config/memory-warn-percent"
run() { PATH="$dir/fakebin:$PATH" FM_HOME="$dir" FM_STATE_OVERRIDE="$state" FM_CONFIG_OVERRIDE="$dir/config" \
  FM_CREW_STATE_BIN="$dir/fakebin/fm-crew-state.sh" FM_POLL=1 FM_SIGNAL_GRACE=1 FM_CHECK_INTERVAL=999999 FM_HEARTBEAT=999999 \
  "$WATCH" > "$1" 2>&1 & pid=$!
  if wait_for_exit "$pid" 60; then echo "[watcher exited]"; else echo "[watcher stayed quiet ~6s; stopping]"; kill $pid; wait $pid 2>/dev/null; fi
  echo "stdout: $(cat "$1")"; }
# consume: simulate firstmate handling the delivered wake (queue drained, recovery marker cleared)
consume() { rm -rf "$state/.wake-queue" "$state"/.watcher-down*; }
echo "--- run 1 (threshold 1%, real memory)"; run "$dir/w1.out"
echo "episode marker: $([ -e "$state/.memory-warn-episode" ] && echo present || echo absent)"
echo "--- consume the wake (clear queue) and restart the watcher with the episode still open"
consume
run "$dir/w2.out"
echo "memory-pressure lines from run 2: $(grep -c memory-pressure "$dir/w2.out")"
echo "--- now set threshold 99 (above real use, i.e. usage now below threshold-5) -> episode should close silently"
consume; echo 99 > "$dir/config/memory-warn-percent"; run "$dir/w3.out"
echo "episode marker after close: $([ -e "$state/.memory-warn-episode" ] && echo present || echo absent)"
echo "--- threshold back to 1% -> new episode, new single wake"
consume; echo 1 > "$dir/config/memory-warn-percent"; run "$dir/w4.out"
rm -rf "$TMP_ROOT"
