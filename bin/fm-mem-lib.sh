# shellcheck shell=bash
# bin/fm-mem-lib.sh - the low-memory guard: one reader of the machine's memory
# picture and the two decisions built on it.
#
# Usage: . bin/fm-mem-lib.sh   (no FM_* setup required)
#
# Two consumers, one owner each:
#   - bin/fm-spawn.sh calls fm_mem_spawn_gate before a FRESH local spawn
#     (ship, scout, or local secondmate). A relaunch replaces an agent that
#     already counts against memory, so it is exempt, as is a remote secondmate,
#     which runs on another machine.
#   - bin/fm-watch.sh calls fm_mem_warn_tick once per poll cycle and turns a
#     printed reason into one `check: memory-pressure` wake per episode.
#
# Memory source: MemTotal and MemAvailable from /proc/meminfo (Linux, including
# WSL). Where that file is unreadable or malformed (macOS, BSD) both decisions
# step aside silently: the spawn continues and no warning is raised.
# FM_MEMINFO_PATH replaces the /proc/meminfo path; tests use it to supply a fake
# meminfo file, and tests/lib.sh points it at a missing path so the rest of the
# suite never depends on the host's real memory.
#
# Knobs (docs/configuration.md owns the operator-facing schema):
#   config/spawn-memory-floor-mb  integer MB, default 3072, 0 disables the gate.
#                                 FM_SPAWN_MEMORY_FLOOR_MB overrides it for one
#                                 spawn. A malformed value refuses the spawn.
#   config/memory-warn-percent    integer 0-100, default 85, 0 disables the
#                                 warning. A malformed value falls back to the
#                                 default rather than silencing the warning.
#
# Episode marker: state/.memory-warn-episode exists while a warning episode is
# open. It is created when used memory first reaches the threshold and removed
# once usage drops below the threshold minus FM_MEM_WARN_HYSTERESIS (5) points
# (below the threshold itself when it is 5 or less), so one episode raises
# exactly one wake even across watcher restarts.

FM_MEM_DEFAULT_FLOOR_MB=3072
FM_MEM_DEFAULT_WARN_PERCENT=85
FM_MEM_WARN_HYSTERESIS=5

# fm_mem_read: sets FM_MEM_TOTAL_KB and FM_MEM_AVAIL_KB from the meminfo source.
# Returns 1, leaving both empty, when the source is unreadable or malformed.
fm_mem_read() {
  local path=${FM_MEMINFO_PATH:-/proc/meminfo} pair total avail
  FM_MEM_TOTAL_KB=
  FM_MEM_AVAIL_KB=
  [ -f "$path" ] && [ -r "$path" ] || return 1
  pair=$(awk '
    $1 == "MemTotal:" { t = $2 }
    $1 == "MemAvailable:" { a = $2 }
    END { print t " " a }
  ' "$path" 2>/dev/null) || return 1
  total=${pair%% *}
  avail=${pair#* }
  case "$total" in ''|*[!0-9]*) return 1 ;; esac
  case "$avail" in ''|*[!0-9]*) return 1 ;; esac
  [ "$total" -gt 0 ] || return 1
  FM_MEM_TOTAL_KB=$total
  FM_MEM_AVAIL_KB=$avail
}

# fm_mem_used_percent: integer percent of MemTotal not available, from the
# values fm_mem_read set.
fm_mem_used_percent() {
  printf '%s\n' $(( (FM_MEM_TOTAL_KB - FM_MEM_AVAIL_KB) * 100 / FM_MEM_TOTAL_KB ))
}

# fm_mem_config_value <file> <default>: prints the file's first non-blank,
# non-comment line trimmed, or <default> when the file is absent. Returns 1 when
# the file exists but cannot be read.
fm_mem_config_value() {
  local file=$1 default=$2 value
  if [ ! -e "$file" ] && [ ! -L "$file" ]; then
    printf '%s\n' "$default"
    return 0
  fi
  [ -f "$file" ] && [ -r "$file" ] || return 1
  value=$(awk '
    { sub(/#.*/, ""); gsub(/^[ \t]+|[ \t\r]+$/, "") }
    $0 != "" { print; exit }
  ' "$file" 2>/dev/null) || return 1
  [ -n "$value" ] || value=$default
  printf '%s\n' "$value"
}

# fm_mem_spawn_gate <config-dir>: returns 0 when a fresh local spawn may
# proceed, 1 after printing one refusal line to stderr. Steps aside (0) when
# memory cannot be read or the floor is 0.
fm_mem_spawn_gate() {
  local config=$1 floor source avail_mb
  if [ -n "${FM_SPAWN_MEMORY_FLOOR_MB+x}" ]; then
    floor=$FM_SPAWN_MEMORY_FLOOR_MB
    source="FM_SPAWN_MEMORY_FLOOR_MB"
  else
    floor=$(fm_mem_config_value "$config/spawn-memory-floor-mb" "$FM_MEM_DEFAULT_FLOOR_MB") || {
      echo "error: spawn refused: config/spawn-memory-floor-mb exists but cannot be read" >&2
      return 1
    }
    source="config/spawn-memory-floor-mb"
  fi
  case "$floor" in
    ''|*[!0-9]*)
      echo "error: spawn refused: $source must be a whole number of MB (0 disables the low-memory guard), got '$floor'" >&2
      return 1 ;;
  esac
  floor=$((10#$floor))
  [ "$floor" -gt 0 ] || return 0
  fm_mem_read || return 0
  avail_mb=$((FM_MEM_AVAIL_KB / 1024))
  [ "$avail_mb" -lt "$floor" ] || return 0
  echo "error: spawn refused: only ${avail_mb} MB of memory available, below the ${floor} MB floor ($source); free memory by finishing or stopping work, or override this one spawn with FM_SPAWN_MEMORY_FLOOR_MB=<lower MB, or 0 to disable>" >&2
  return 1
}

# fm_mem_top_processes [count]: prints "name RSS_MB, ..." for the largest
# resident processes, or nothing when ps cannot report them.
fm_mem_top_processes() {
  local count=${1:-5}
  ps -eo rss=,comm= --sort=-rss 2>/dev/null | awk -v n="$count" '
    $1 ~ /^[0-9]+$/ && NR <= n {
      rss = $1; $1 = ""; sub(/^ /, "")
      out = out (out == "" ? "" : ", ") $0 " " int(rss / 1024) "MB"
    }
    END { print out }
  '
}

# fm_mem_warn_tick <state-dir> <config-dir>: one watcher-cycle evaluation.
# Prints one wake reason and returns 0 when a new episode opens; prints nothing
# otherwise. The episode marker is written before the reason is printed, and a
# marker that cannot be written suppresses the reason so a broken state
# directory cannot turn into a wake on every cycle.
fm_mem_warn_tick() {
  local state=$1 config=$2 marker threshold close used total_mb used_mb top reason
  marker="$state/.memory-warn-episode"
  threshold=$(fm_mem_config_value "$config/memory-warn-percent" "$FM_MEM_DEFAULT_WARN_PERCENT" 2>/dev/null) \
    || threshold=$FM_MEM_DEFAULT_WARN_PERCENT
  case "$threshold" in
    ''|*[!0-9]*) threshold=$FM_MEM_DEFAULT_WARN_PERCENT ;;
  esac
  threshold=$((10#$threshold))
  [ "$threshold" -le 100 ] || threshold=$FM_MEM_DEFAULT_WARN_PERCENT
  if [ "$threshold" -eq 0 ]; then
    rm -f "$marker" 2>/dev/null || true
    return 0
  fi
  fm_mem_read || return 0
  used=$(fm_mem_used_percent)
  if [ -e "$marker" ]; then
    close=$((threshold - FM_MEM_WARN_HYSTERESIS))
    [ "$close" -gt 0 ] || close=$threshold
    if [ "$used" -lt "$close" ]; then
      rm -f "$marker" 2>/dev/null || true
    fi
    return 0
  fi
  [ "$used" -ge "$threshold" ] || return 0
  : > "$marker" 2>/dev/null || return 0
  total_mb=$((FM_MEM_TOTAL_KB / 1024))
  used_mb=$(((FM_MEM_TOTAL_KB - FM_MEM_AVAIL_KB) / 1024))
  top=$(fm_mem_top_processes 5)
  reason="check: memory-pressure: ${used}% of memory in use (${used_mb}/${total_mb} MB, threshold ${threshold}%)"
  [ -z "$top" ] || reason="$reason; largest processes: $top"
  printf '%s\n' "$reason"
}
