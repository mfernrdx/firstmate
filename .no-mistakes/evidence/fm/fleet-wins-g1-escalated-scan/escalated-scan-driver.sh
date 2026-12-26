#!/usr/bin/env bash
# Drives fm_pending_reply_tick from a given bin dir against a disposable parent
# home holding N delivered+escalated pending-reply records for one local mate.
# Usage: escalated-scan-driver.sh <bin-dir> <scratch-dir> <N> <unchanged-polls>
set -u
BIN=$1 SCRATCH=$2 N=$3 POLLS=$4
. "$BIN/fm-marker-lib.sh"
. "$BIN/fm-pending-reply-lib.sh"
export FM_PENDING_REPLY_NOW=13000 FM_PENDING_REPLY_GRACE_SECS=0
home="$SCRATCH/parent"; state="$home/state"; mate="$SCRATCH/mate"
mkdir -p "$state" "$mate/state"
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
for i in $(seq 1 40); do printf 'working: unrelated progress %s\n' "$i"; done > "$state/hibit.status"
for i in $(seq 1 40); do printf 'working: child progress %s\n' "$i"; done > "$mate/state/child.status"
printf 'working: mate progress\n' > "$mate/state/hibit.status"
corrs=()
for i in $(seq 1 "$N"); do
  c=$(fm_pending_reply_create "$home" "$state" hibit "request $i")
  fm_pending_reply_mark_delivered "$state" "$c"
  fm_pending_reply_set "$(fm_pending_reply_path "$state" "$c")" phase escalated
  corrs+=("$c")
done
t0=$(date +%s%N); fm_pending_reply_tick "$state"; t1=$(date +%s%N)
echo "first poll (full scan of $N escalated): $(( (t1-t0)/1000000 )) ms"
snap1=$(cat "$state"/pending-replies/* | md5sum)
mt1=$(stat -c '%Y.%y' "$state"/pending-replies/* | md5sum)
t0=$(date +%s%N); for p in $(seq 1 "$POLLS"); do fm_pending_reply_tick "$state"; done; t1=$(date +%s%N)
echo "unchanged polls: $POLLS polls in $(( (t1-t0)/1000000 )) ms => $(( (t1-t0)/1000000/POLLS )) ms/poll"
[ "$snap1" = "$(cat "$state"/pending-replies/* | md5sum)" ] && echo "records byte-identical after unchanged polls: yes" || echo "records byte-identical after unchanged polls: NO"
[ "$mt1" = "$(stat -c '%Y.%y' "$state"/pending-replies/* | md5sum)" ] && echo "record mtimes unchanged: yes" || echo "record mtimes unchanged: NO"
# Now change inputs for three records.
answered=${corrs[0]} stranded=${corrs[1]} sidecar=${corrs[2]} untouched=${corrs[3]}
marker=$(fm_pending_reply_delivery_confirmation_path "$state" "$sidecar")
printf 'confirmed=12990\n' > "$marker"
printf 'done [corr=%s]: late parent report\n' "$answered" >> "$state/hibit.status"
printf 'done [corr=%s]: wrong home\n' "$stranded" >> "$mate/state/child.status"
fm_pending_reply_tick "$state"
g() { fm_pending_reply_get "$(fm_pending_reply_path "$state" "$1")" "$2"; }
echo "after change poll: answered phase=$(g "$answered" phase)"
echo "after change poll: stranded phase=$(g "$stranded" phase) wrong_home_hits=$(g "$stranded" wrong_home_hits)"
echo "after change poll: sidecar marker present=$([ -e "$marker" ] && echo yes || echo no)"
echo "after change poll: untouched phase=$(g "$untouched" phase)"
# Adversarial: same-basename restatement in mate's own hibit.status (mate home).
restated=${corrs[4]}
printf 'done [corr=%s]: restated in mate home\n' "$restated" >> "$mate/state/hibit.status"
fm_pending_reply_tick "$state"
echo "after mate same-basename restatement: restated phase=$(g "$restated" phase) wrong_home_hits=$(g "$restated" wrong_home_hits)"
# Adversarial: parent status rewritten with same size (mtime bump) containing a report.
r2=${corrs[5]}
sleep 1.1
printf 'done [corr=%s]: second\n' "$r2" >> "$state/hibit.status"
fm_pending_reply_tick "$state"
echo "after second parent report: r2 phase=$(g "$r2" phase)"
