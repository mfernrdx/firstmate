#!/usr/bin/env bash
# tests/fm-mem-guard.test.sh - the low-memory guard (bin/fm-mem-lib.sh).
# Covers the meminfo reader, the fresh-spawn floor through the real
# bin/fm-spawn.sh, the macOS-style step-aside when /proc/meminfo is unreadable,
# and the watcher's once-per-episode memory-pressure warning through the real
# bin/fm-watch.sh. Every case uses a fake meminfo file via FM_MEMINFO_PATH.
# The relaunch exemption is pinned in tests/fm-control-relaunch.test.sh, which
# owns the relaunch fixture.
set -u

# shellcheck source=tests/wake-helpers.sh
. "$(dirname "${BASH_SOURCE[0]}")/wake-helpers.sh"
# shellcheck source=/dev/null
. "$ROOT/bin/fm-mem-lib.sh"

SPAWN="$ROOT/bin/fm-spawn.sh"
WATCH="$ROOT/bin/fm-watch.sh"
TMP_ROOT=$(fm_test_tmproot fm-mem-guard-tests)

# write_meminfo <file> <total-mb> <available-mb>
write_meminfo() {
  printf 'MemTotal:       %s kB\nMemFree:          1024 kB\nMemAvailable:   %s kB\nSwapTotal:      0 kB\n' \
    "$(($2 * 1024))" "$(($3 * 1024))" > "$1"
}

# --- reader -------------------------------------------------------------------

test_reader() {
  local f="$TMP_ROOT/reader.meminfo"
  write_meminfo "$f" 20000 5000
  FM_MEMINFO_PATH=$f fm_mem_read || fail "reader rejected a well-formed meminfo"
  [ "$FM_MEM_TOTAL_KB" = $((20000 * 1024)) ] || fail "reader total was '$FM_MEM_TOTAL_KB'"
  [ "$FM_MEM_AVAIL_KB" = $((5000 * 1024)) ] || fail "reader available was '$FM_MEM_AVAIL_KB'"
  [ "$(fm_mem_used_percent)" = 75 ] || fail "used percent was '$(fm_mem_used_percent)', want 75"
  printf 'MemTotal: 100 kB\n' > "$f"
  if FM_MEMINFO_PATH=$f fm_mem_read; then fail "reader accepted meminfo without MemAvailable"; fi
  if FM_MEMINFO_PATH="$TMP_ROOT/absent" fm_mem_read; then fail "reader accepted a missing meminfo"; fi
  pass "reader parses MemTotal/MemAvailable and rejects malformed or missing sources"
}

# --- spawn gate (library) -----------------------------------------------------

test_gate_decisions() {
  local cfg="$TMP_ROOT/gate-config" f="$TMP_ROOT/gate.meminfo" err="$TMP_ROOT/gate.err"
  mkdir -p "$cfg"
  write_meminfo "$f" 20000 2000
  if FM_MEMINFO_PATH=$f fm_mem_spawn_gate "$cfg" 2> "$err"; then
    fail "gate allowed 2000 MB available under the 3072 MB default floor"
  fi
  assert_contains "$(cat "$err")" "only 2000 MB of memory available, below the 3072 MB floor" \
    "refusal must name available MB and the floor"
  assert_contains "$(cat "$err")" "FM_SPAWN_MEMORY_FLOOR_MB" "refusal must name the override"

  write_meminfo "$f" 20000 4000
  FM_MEMINFO_PATH=$f fm_mem_spawn_gate "$cfg" 2> "$err" || fail "gate refused 4000 MB above the default floor"

  printf '5000\n' > "$cfg/spawn-memory-floor-mb"
  if FM_MEMINFO_PATH=$f fm_mem_spawn_gate "$cfg" 2>/dev/null; then
    fail "gate ignored config/spawn-memory-floor-mb"
  fi
  FM_SPAWN_MEMORY_FLOOR_MB=1000 FM_MEMINFO_PATH=$f fm_mem_spawn_gate "$cfg" 2>/dev/null \
    || fail "FM_SPAWN_MEMORY_FLOOR_MB did not override the config floor"
  printf '0\n' > "$cfg/spawn-memory-floor-mb"
  write_meminfo "$f" 20000 10
  FM_MEMINFO_PATH=$f fm_mem_spawn_gate "$cfg" 2>/dev/null || fail "floor 0 did not disable the gate"
  printf 'lots\n' > "$cfg/spawn-memory-floor-mb"
  if FM_MEMINFO_PATH=$f fm_mem_spawn_gate "$cfg" 2> "$err"; then
    fail "gate accepted a malformed floor"
  fi
  assert_contains "$(cat "$err")" "whole number of MB" "malformed floor must be explained"
  rm -f "$cfg/spawn-memory-floor-mb"
  FM_MEMINFO_PATH="$TMP_ROOT/absent" fm_mem_spawn_gate "$cfg" 2> "$err" \
    || fail "gate refused when meminfo is unreadable (macOS case)"
  [ ! -s "$err" ] || fail "unreadable meminfo must step aside silently, got: $(cat "$err")"
  pass "spawn gate: default/config/env floors, 0 disables, malformed refuses, unreadable steps aside"
}

# --- spawn gate through bin/fm-spawn.sh ---------------------------------------

make_spawn_fakebin() {
  local fakebin
  fakebin=$(fm_fakebin "$1")
  cat > "$fakebin/tmux" <<'SH'
#!/usr/bin/env bash
case "$*" in
  *"#{pane_current_path}"*) printf '%s\n' "${FM_FAKE_PANE_PATH:-}"; exit 0 ;;
esac
case "${1:-}" in
  display-message) printf 'firstmate\n' ;;
esac
exit 0
SH
  chmod +x "$fakebin/tmux"
  fm_fake_exit0 "$fakebin" treehouse
  local browser
  for browser in google-chrome chromium chromium-browser; do
    printf '#!/usr/bin/env bash\nexit 1\n' > "$fakebin/$browser"
    chmod +x "$fakebin/$browser"
  done
  printf '%s\n' "$fakebin"
}

# run_fresh_spawn <name> <meminfo> -> prints combined output; returns spawn status
run_fresh_spawn() {
  local name=$1 meminfo=$2 dir home proj wt fakebin id
  dir="$TMP_ROOT/spawn-$name"
  home="$dir/home"
  proj="$dir/project"
  wt="$dir/wt"
  fakebin=$(make_spawn_fakebin "$dir/fake")
  mkdir -p "$home/data" "$home/projects" "$home/state" "$home/config" "$home/user-home"
  printf 'claude\n' > "$home/config/crew-harness"
  printf '%s\n' "$$" > "$home/state/.lock"
  fm_git_worktree "$proj" "$wt" "wt-$name"
  touch "$home/state/.last-watcher-beat"
  id=$name-m1
  mkdir -p "$home/data/$id"
  printf '# Task\n## Captain'"'"'s intent\nGuard test.\n\n## Firstmate spec\nNone.\n' > "$home/data/$id/brief.md"
  env -u FM_TRACE_CONTEXT -u FM_SPAWN_MEMORY_FLOOR_MB FM_MEMINFO_PATH="$meminfo" \
    FM_BROWSER_PORT=19227 FM_BROWSER_BIN="$TMP_ROOT/no-browser-bin" \
    FM_BROWSER_RUNTIME_DIR="$TMP_ROOT/spawn-browser-runtime" \
    FM_ROOT_OVERRIDE='' FM_HOME="$home" HOME="$home/user-home" CLAUDE_CONFIG_DIR='' \
    FM_STATE_OVERRIDE="$home/state" FM_DATA_OVERRIDE="$home/data" \
    FM_PROJECTS_OVERRIDE="$home/projects" FM_CONFIG_OVERRIDE="$home/config" \
    FM_SPAWN_NO_GUARD=1 FM_FAKE_PANE_PATH="$wt" TMUX="fake,1,0" PATH="$fakebin:$PATH" \
    "$SPAWN" "$id" "$proj" --mode no-mistakes --yolo off 2>&1
}

test_spawn_refuses_below_floor_and_passes_above() {
  local f="$TMP_ROOT/spawn.meminfo" out status
  write_meminfo "$f" 20000 1500
  out=$(run_fresh_spawn low "$f")
  status=$?
  [ "$status" -ne 0 ] || fail "fm-spawn launched a fresh worker with 1500 MB available: $out"
  assert_contains "$out" "only 1500 MB of memory available, below the 3072 MB floor" \
    "fm-spawn must name the low-memory refusal"
  [ ! -e "$TMP_ROOT/spawn-low/home/state/low-m1.meta" ] || fail "refused spawn published task metadata"

  write_meminfo "$f" 20000 8000
  out=$(run_fresh_spawn high "$f")
  status=$?
  expect_code 0 "$status" "fm-spawn above the floor should succeed: $out"
  assert_contains "$out" "spawned high-m1" "fm-spawn above the floor should report success"

  out=$(run_fresh_spawn nomeminfo "$TMP_ROOT/absent")
  status=$?
  expect_code 0 "$status" "fm-spawn with unreadable meminfo should succeed: $out"
  pass "fm-spawn refuses a fresh spawn below the floor, launches above it, and steps aside without meminfo"
}

# --- warning episodes (library) -----------------------------------------------

test_warn_once_per_episode() {
  local state="$TMP_ROOT/warn-state" cfg="$TMP_ROOT/warn-config" f="$TMP_ROOT/warn.meminfo" out
  mkdir -p "$state" "$cfg"
  tick() { FM_MEMINFO_PATH=$f fm_mem_warn_tick "$state" "$cfg"; }

  write_meminfo "$f" 10000 2000   # 80%
  [ -z "$(tick)" ] || fail "warned below the 85% threshold"
  write_meminfo "$f" 10000 1400   # 86%
  out=$(tick)
  assert_contains "$out" "check: memory-pressure: 86% of memory in use (8600/10000 MB, threshold 85%)" \
    "first crossing must warn with used/total"
  assert_contains "$out" "largest processes:" "warning must list the largest processes"
  [ -z "$(tick)" ] || fail "warned twice in one episode"
  write_meminfo "$f" 10000 1900   # 81%: inside the hysteresis band
  [ -z "$(tick)" ] || fail "warned inside the hysteresis band"
  write_meminfo "$f" 10000 1400   # back to 86%: same episode
  [ -z "$(tick)" ] || fail "re-warned before usage dropped below threshold minus 5"
  write_meminfo "$f" 10000 2100   # 79%: episode closes
  [ -z "$(tick)" ] || fail "warned while closing the episode"
  write_meminfo "$f" 10000 1000   # 90%: new episode
  [ -n "$(tick)" ] || fail "did not warn for a new episode"

  rm -f "$state/.memory-warn-episode"
  printf '0\n' > "$cfg/memory-warn-percent"
  [ -z "$(tick)" ] || fail "memory-warn-percent 0 did not disable the warning"
  printf '95\n' > "$cfg/memory-warn-percent"
  [ -z "$(tick)" ] || fail "configured 95% threshold warned at 90%"
  printf 'bogus\n' > "$cfg/memory-warn-percent"
  [ -n "$(tick)" ] || fail "malformed threshold did not fall back to the 85% default"
  rm -f "$state/.memory-warn-episode"
  printf '3\n' > "$cfg/memory-warn-percent"
  write_meminfo "$f" 10000 9500   # 5%
  [ -n "$(tick)" ] || fail "3% threshold did not warn at 5%"
  write_meminfo "$f" 10000 9900   # 1%: below a threshold at or under the hysteresis
  [ -z "$(tick)" ] || fail "warned while closing a low-threshold episode"
  write_meminfo "$f" 10000 9500   # 5%: new episode
  [ -n "$(tick)" ] || fail "low threshold never closed its episode"
  rm -f "$state/.memory-warn-episode" "$cfg/memory-warn-percent"
  f="$TMP_ROOT/absent"
  [ -z "$(tick)" ] || fail "unreadable meminfo must not warn"
  pass "warning fires once per episode, honours the threshold knob, and steps aside without meminfo"
}

# --- warning through bin/fm-watch.sh ------------------------------------------

test_watcher_raises_one_memory_wake() {
  local dir state f out pid
  dir=$(make_case watch-mem)
  state="$dir/state"
  f="$dir/meminfo"
  write_meminfo "$f" 10000 500
  out="$dir/watch.out"
  PATH="$dir/fakebin:$PATH" FM_HOME="$dir" FM_STATE_OVERRIDE="$state" FM_CONFIG_OVERRIDE="$dir/config" \
    FM_CREW_STATE_BIN="$dir/fakebin/fm-crew-state.sh" FM_MEMINFO_PATH="$f" \
    FM_POLL=1 FM_SIGNAL_GRACE=1 FM_CHECK_INTERVAL=999999 FM_HEARTBEAT=999999 "$WATCH" > "$out" &
  pid=$!
  wait_for_exit "$pid" 100 || fail "watcher did not exit on memory pressure"
  assert_contains "$(cat "$out")" "check: memory-pressure: 95% of memory in use" "watcher must print the memory wake"
  [ "$(grep -c 'memory-pressure' "$state/.wake-queue" 2>/dev/null)" = 1 ] \
    || fail "watcher must queue exactly one memory-pressure wake"
  [ -e "$state/.memory-warn-episode" ] || fail "watcher did not open the episode"
  pass "fm-watch raises one queued check wake on memory pressure"
}

test_secondmate_home_does_not_warn() {
  local dir state f out pid
  dir=$(make_case watch-mem-sm)
  state="$dir/state"
  f="$dir/meminfo"
  write_meminfo "$f" 10000 500
  printf 'watch-mem-sm\n' > "$dir/.fm-secondmate-home"
  out="$dir/watch.out"
  PATH="$dir/fakebin:$PATH" FM_HOME="$dir" FM_STATE_OVERRIDE="$state" FM_CONFIG_OVERRIDE="$dir/config" \
    FM_CREW_STATE_BIN="$dir/fakebin/fm-crew-state.sh" FM_MEMINFO_PATH="$f" \
    FM_POLL=1 FM_SIGNAL_GRACE=1 FM_CHECK_INTERVAL=999999 FM_HEARTBEAT=999999 "$WATCH" > "$out" &
  pid=$!
  if wait_for_exit "$pid" 40; then
    fail "secondmate-home watcher exited: $(cat "$out")"
  fi
  ! grep -q 'memory-pressure' "$state/.wake-queue" 2>/dev/null \
    || fail "secondmate home queued a memory-pressure wake"
  [ ! -e "$state/.memory-warn-episode" ] || fail "secondmate home opened a memory episode"
  pass "a secondmate home's watcher leaves the machine-wide memory warning to the primary"
}

test_reader
test_gate_decisions
test_spawn_refuses_below_floor_and_passes_above
test_warn_once_per_episode
test_watcher_raises_one_memory_wake
test_secondmate_home_does_not_warn

echo "# all fm-mem-guard tests passed"
