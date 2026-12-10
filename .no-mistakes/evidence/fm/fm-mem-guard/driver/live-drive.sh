#!/usr/bin/env bash
# Live drive of the low-memory guard against the host's REAL /proc/meminfo.
# Reuses the repo's test fixtures only for fake tmux/treehouse and an isolated home.
set -u
WT=$1
. "$WT/tests/wake-helpers.sh"
unset FM_MEMINFO_PATH FM_SPAWN_MEMORY_FLOOR_MB   # use the real /proc/meminfo
SPAWN="$WT/bin/fm-spawn.sh"; WATCH="$WT/bin/fm-watch.sh"
TMP_ROOT=$(fm_test_tmproot fm-mem-live)
echo "=== host /proc/meminfo ==="; grep -E 'MemTotal|MemAvailable' /proc/meminfo

make_spawn_fakebin() {
  local fakebin; fakebin=$(fm_fakebin "$1")
  cat > "$fakebin/tmux" <<'SH'
#!/usr/bin/env bash
case "$*" in *"#{pane_current_path}"*) printf '%s\n' "${FM_FAKE_PANE_PATH:-}"; exit 0 ;; esac
case "${1:-}" in display-message) printf 'firstmate\n' ;; esac
exit 0
SH
  chmod +x "$fakebin/tmux"; fm_fake_exit0 "$fakebin" treehouse
  for b in google-chrome chromium chromium-browser; do printf '#!/usr/bin/env bash\nexit 1\n' > "$fakebin/$b"; chmod +x "$fakebin/$b"; done
  printf '%s\n' "$fakebin"
}
# spawn <name> [extra env assignments...] -- [extra args]
spawn() {
  local name=$1; shift
  local dir="$TMP_ROOT/spawn-$name" home proj wt fakebin id
  home="$dir/home"; proj="$dir/project"; wt="$dir/wt"
  fakebin=$(make_spawn_fakebin "$dir/fake")
  mkdir -p "$home/data" "$home/projects" "$home/state" "$home/config" "$home/user-home"
  printf 'claude\n' > "$home/config/crew-harness"
  [ -z "${CFG_FLOOR:-}" ] || printf '%s\n' "$CFG_FLOOR" > "$home/config/spawn-memory-floor-mb"
  printf '%s\n' "$$" > "$home/state/.lock"
  fm_git_worktree "$proj" "$wt" "wt-$name" >/dev/null 2>&1
  touch "$home/state/.last-watcher-beat"
  id=$name-m1; mkdir -p "$home/data/$id"
  printf '# Task\n## Captain'"'"'s intent\nLive guard.\n\n## Firstmate spec\nNone.\n' > "$home/data/$id/brief.md"
  env -u FM_TRACE_CONTEXT "$@" FM_BROWSER_PORT=19227 FM_BROWSER_BIN="$TMP_ROOT/no-browser-bin" \
    FM_BROWSER_RUNTIME_DIR="$TMP_ROOT/browser-rt" FM_ROOT_OVERRIDE='' FM_HOME="$home" HOME="$home/user-home" CLAUDE_CONFIG_DIR='' \
    FM_STATE_OVERRIDE="$home/state" FM_DATA_OVERRIDE="$home/data" FM_PROJECTS_OVERRIDE="$home/projects" \
    FM_CONFIG_OVERRIDE="$home/config" FM_SPAWN_NO_GUARD=1 FM_FAKE_PANE_PATH="$wt" TMUX="fake,1,0" PATH="$fakebin:$PATH" \
    "$SPAWN" "$id" "$proj" --mode no-mistakes --yolo off 2>&1
  local rc=$?
  echo "[exit=$rc] meta-published=$( [ -e "$home/state/$id.meta" ] && echo yes || echo no )"
}

echo; echo "=== S1: fresh spawn, default 3072 MB floor, real memory (expect launch) ==="
spawn default FM_X=1
echo; echo "=== S2: fresh spawn, config/spawn-memory-floor-mb above real available (expect refusal) ==="
CFG_FLOOR=999999 spawn cfgfloor FM_X=1
echo; echo "=== S3: same config floor, operator override FM_SPAWN_MEMORY_FLOOR_MB=1024 (expect launch) ==="
CFG_FLOOR=999999 spawn override FM_SPAWN_MEMORY_FLOOR_MB=1024
echo; echo "=== S4: env floor above real available (expect refusal) ==="
spawn envfloor FM_SPAWN_MEMORY_FLOOR_MB=999999
echo; echo "=== S5: adversarial: malformed floor value (expect fail-closed refusal) ==="
spawn malformed FM_SPAWN_MEMORY_FLOOR_MB=3GB
echo; echo "=== S6: adversarial: floor 0 disables guard (expect launch) ==="
spawn zero FM_SPAWN_MEMORY_FLOOR_MB=0

watch_run() { # <label> <warn-percent> <secondmate?>
  local dir state out pid
  dir=$(make_case "$1"); state="$dir/state"; out="$dir/watch.out"
  mkdir -p "$dir/config"; printf '%s\n' "$2" > "$dir/config/memory-warn-percent"
  [ "$3" = no ] || printf '%s\n' "$1" > "$dir/.fm-secondmate-home"
  PATH="$dir/fakebin:$PATH" FM_HOME="$dir" FM_STATE_OVERRIDE="$state" FM_CONFIG_OVERRIDE="$dir/config" \
    FM_CREW_STATE_BIN="$dir/fakebin/fm-crew-state.sh" FM_POLL=1 FM_SIGNAL_GRACE=1 FM_CHECK_INTERVAL=999999 FM_HEARTBEAT=999999 \
    "$WATCH" > "$out" 2>&1 &
  pid=$!
  if wait_for_exit "$pid" 60; then echo "[watcher exited]"; else echo "[watcher still running after ~6s; stopping]"; kill "$pid" 2>/dev/null; wait "$pid" 2>/dev/null; fi
  echo "--- watcher stdout:"; cat "$out"
  echo "--- memory-pressure rows in .wake-queue: $(grep -c memory-pressure "$state/.wake-queue" 2>/dev/null || echo 0)"
  grep memory-pressure "$state/.wake-queue" 2>/dev/null
  echo "--- episode marker: $( [ -e "$state/.memory-warn-episode" ] && echo present || echo absent )"
  WATCH_DIR=$dir
}
used=$(awk '/MemTotal/{t=$2}/MemAvailable/{a=$2}END{print int((t-a)*100/t)}' /proc/meminfo)
echo; echo "=== S7: primary watcher, real memory at ${used}% used, default 85% threshold (expect NO warning) ==="
watch_run live-default 85 no
echo; echo "=== S8: primary watcher, threshold set to 1% so real usage crosses it (expect one memory-pressure wake) ==="
watch_run live-cross 1 no
echo; echo "=== S9: restart watcher in the SAME home while episode still open (expect no second wake) ==="
dir=$WATCH_DIR; state="$dir/state"; out="$dir/watch2.out"
PATH="$dir/fakebin:$PATH" FM_HOME="$dir" FM_STATE_OVERRIDE="$state" FM_CONFIG_OVERRIDE="$dir/config" \
  FM_CREW_STATE_BIN="$dir/fakebin/fm-crew-state.sh" FM_POLL=1 FM_SIGNAL_GRACE=1 FM_CHECK_INTERVAL=999999 FM_HEARTBEAT=999999 \
  "$WATCH" > "$out" 2>&1 &
pid=$!
if wait_for_exit "$pid" 40; then echo "[restarted watcher exited]"; else echo "[restarted watcher stayed quiet ~4s; stopping]"; kill "$pid" 2>/dev/null; wait "$pid" 2>/dev/null; fi
echo "--- restarted watcher stdout (full):"; cat "$out"; echo "--- memory-pressure lines in it: $(grep -c memory-pressure "$out")"
echo "--- memory-pressure rows in .wake-queue: $(grep -c memory-pressure "$state/.wake-queue")"
echo; echo "=== S10: secondmate home watcher, threshold 1% (expect NO warning, no marker) ==="
watch_run live-sm 1 yes
rm -rf "$TMP_ROOT"
