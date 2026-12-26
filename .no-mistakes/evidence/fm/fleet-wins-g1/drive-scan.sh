#!/usr/bin/env bash
# Live driver: builds a disposable firstmate home with N retained resolved
# pending-reply records (plus adversarial edge records), then runs the real
# watcher scan fm_pending_reply_tick from the base and target commits on
# byte-identical copies of that home, timing each and diffing the results.
set -u
WT=$1; N=${2:-500}
BASE=f4de10d21af063cf57624e517d74d677da5159b4
SCR=$(mktemp -d /tmp/fm-scan-live.XXXXXX)
mkdir -p "$SCR/base" "$SCR/target"
git -C "$WT" archive "$BASE" bin | tar -x -C "$SCR/base"
git -C "$WT" archive HEAD bin | tar -x -C "$SCR/target"
export FM_PENDING_REPLY_GRACE_SECS=0 FM_SEND_SETTLE=0 FM_PENDING_REPLY_SEND_HOOK=true
export FM_PENDING_REPLY_NOW=12000
HOME_DIR="$SCR/home"; STATE="$HOME_DIR/state"; mkdir -p "$STATE"

# ---- build fixtures with the target lib's real public functions ----------
(
  . "$SCR/target/bin/fm-pending-reply-lib.sh"
  # 1 real resolved record, then N-1 retained clones of it (history)
  c=$(fm_pending_reply_create "$HOME_DIR" "$STATE" hibit "historical ask")
  fm_pending_reply_mark_delivered "$STATE" "$c"
  printf 'done [corr=%s]: complete\n' "$c" >> "$STATE/hibit.status"
  fm_pending_reply_try_resolve "$STATE" "$c" || { echo "fixture resolve failed"; exit 1; }
  tmpl=$(fm_pending_reply_path "$STATE" "$c")
  for i in $(seq 2 "$N"); do
    n=$(printf '%016x' "$((0x1000000000 + i))")
    sed "s/$c/$n/g" "$tmpl" > "$(fm_pending_reply_path "$STATE" "$n")"
  done
  # Real escalation flow whose close is still OWED (transient close failure):
  o=$(fm_pending_reply_create "$HOME_DIR" "$STATE" hibit "owed close ask")
  fm_pending_reply_mark_delivered "$STATE" "$o"
  fm_pending_reply_mark_turn_completed "$STATE" "$o" request
  fm_pending_reply_send_recovery "$STATE" "$o" >/dev/null
  fm_pending_reply_mark_turn_completed "$STATE" "$o" recovery
  fm_pending_reply_maybe_escalate "$STATE" "$o" || { echo "escalate failed"; exit 1; }
  printf 'done [corr=%s]: late reply\n' "$o" >> "$STATE/hibit.status"
  r=$(fm_pending_reply_path "$STATE" "$o")
  fm_pending_reply_set "$r" resolved_via report
  fm_pending_reply_set "$r" phase resolved   # resolved, but no escalation_closed_epoch
  # Duplicate-key record, no trailing newline: closed_epoch later blanked -> last wins -> owed
  d=$(fm_pending_reply_create "$HOME_DIR" "$STATE" hibit "dup key ask")
  fm_pending_reply_mark_delivered "$STATE" "$d"
  fm_pending_reply_mark_turn_completed "$STATE" "$d" request
  fm_pending_reply_send_recovery "$STATE" "$d" >/dev/null
  fm_pending_reply_mark_turn_completed "$STATE" "$d" recovery
  fm_pending_reply_maybe_escalate "$STATE" "$d" || { echo "escalate2 failed"; exit 1; }
  rd=$(fm_pending_reply_path "$STATE" "$d")
  printf 'phase=resolved\nresolved_via=report\nescalation_closed_epoch=11990\nescalation_closed_epoch=' >> "$rd"
  # An open (awaiting) record whose correlated reply arrived: non-resolved path
  a=$(fm_pending_reply_create "$HOME_DIR" "$STATE" hibit "open ask")
  fm_pending_reply_mark_delivered "$STATE" "$a"
  printf 'done [corr=%s]: answered\n' "$a" >> "$STATE/hibit.status"
  printf '%s %s %s\n' "$o" "$d" "$a" > "$SCR/ids"
) || exit 1
read -r OWED DUP OPEN < "$SCR/ids"
echo "fixture: $(ls "$STATE/pending-replies" | wc -l) records ($N retained resolved + owed-close $OWED + dup-key $DUP + open $OPEN)"
echo "open blocked decisions before scan: $(grep -c '^blocked \[key=pending-reply-' "$STATE/hibit.status")"
cp -a "$HOME_DIR" "$SCR/home.orig"

run_tick() {  # <ver>
  rm -rf "$HOME_DIR"; cp -a "$SCR/home.orig" "$HOME_DIR"
  local t0 t1
  t0=$(date +%s.%N)
  bash -c '. "$1/bin/fm-pending-reply-lib.sh"; fm_pending_reply_tick "$2"' _ "$SCR/$1" "$STATE"
  local rc=$?
  t1=$(date +%s.%N)
  printf '%s scan: rc=%s wall=%.2fs\n' "$1" "$rc" "$(echo "$t1 - $t0" | bc)"
  echo "  leftover locks: $(ls -A "$STATE" | grep -c '^\.pending-reply-.*\.lock$')"
  for x in OWED DUP OPEN; do
    id=${!x}
    echo "  $x phase=$(grep '^phase=' "$STATE/pending-replies/$id" | tail -1 | cut -d= -f2) closed_epoch=$(grep '^escalation_closed_epoch=' "$STATE/pending-replies/$id" | tail -1 | cut -d= -f2)"
  done
  echo "  resolved [key=pending-reply-*] closes in status: $(grep -c '^resolved \[key=pending-reply-' "$STATE/hibit.status")"
  # second poll must be idempotent
  bash -c '. "$1/bin/fm-pending-reply-lib.sh"; fm_pending_reply_tick "$2"' _ "$SCR/$1" "$STATE"
  echo "  closes after a 2nd poll (idempotence): $(grep -c '^resolved \[key=pending-reply-' "$STATE/hibit.status")"
  rm -rf "$SCR/result.$1"; cp -a "$HOME_DIR" "$SCR/result.$1"
}
run_tick base
run_tick target
echo "--- diff of resulting home (base vs target), records + status, excluding volatile wake-gate files:"
if diff -r -x '.wake*' -x '.*seen*' "$SCR/result.base" "$SCR/result.target"; then echo "IDENTICAL"; else echo "DIFFERS"; fi
rm -rf "$SCR"
