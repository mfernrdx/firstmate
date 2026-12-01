#!/usr/bin/env bash
# Live driver: real Herdr lab session + real bin/fm-spawn.sh / fm-teardown.sh.
# Exercises the secondmate config/workspace-label override (mvp-mate -> upwork-mate).
# Usage: drive-workspace-label-override.sh <repo-root>
set -u
ROOT=$1
EVID=$(cd "$(dirname "$0")" && pwd)
. "$ROOT/tests/herdr-test-safety.sh"
herdr_forget_inherited_pane

TMP_ROOT=$(mktemp -d "$(cd "${TMPDIR:-/tmp}" && pwd -P)/fm-wslabel.XXXXXX")
SESSION="fm-lab-wslabel-$$"
export HERDR_SESSION="$SESSION"
export FM_BACKEND=herdr
export TMUX_TMPDIR="$TMP_ROOT"  # any accidental tmux use stays isolated
WTS=()
RESULTS=()
cleanup_all() {
  local wt
  for wt in "${WTS[@]}"; do treehouse return --force "$wt" >/dev/null 2>&1; done
  herdr_safe_stop_and_delete "$SESSION"
  rm -rf "$TMP_ROOT"
}
trap cleanup_all EXIT
say() { printf '%s\n' "$*"; }
ok() { say "PASS - $*"; RESULTS+=("PASS - $*"); }
bad() { say "FAIL - $*"; RESULTS+=("FAIL - $*"); }

fm_herdr_lab_prepare "$SESSION" || { say "could not prepare lab"; exit 2; }
. "$ROOT/bin/fm-backend.sh"
fm_backend_source herdr || exit 2

ws_list() { herdr workspace list --session "$SESSION" 2>/dev/null; }
ws_labels() { ws_list | jq -r '.result.workspaces[] | "\(.workspace_id)\t\(.label)"'; }
pane_ws_label() {  # <pane>
  local wsid
  wsid=$(herdr pane get "$1" --session "$SESSION" 2>/dev/null | jq -r '.result.pane.workspace_id // empty')
  ws_list | jq -r --arg id "$wsid" '.result.workspaces[]? | select(.workspace_id == $id) | .label'
}
meta_get() { grep "^$2=" "$1" | head -1 | cut -d= -f2-; }
make_project() {
  local dir=$1
  mkdir -p "$dir"; git -C "$dir" init -q
  printf '# scratch\n' > "$dir/README.md"; git -C "$dir" add README.md
  git -C "$dir" -c user.name=T -c user.email=t@example.invalid commit -qm initial
  git clone --quiet --bare "$dir" "$dir.origin.git"
  git -C "$dir" remote add origin "file://$dir.origin.git"
}
brief() { mkdir -p "$1/data/$2"; printf '# Task\n## Captain'"'"'s intent\nLive label check.\n\n## Firstmate spec\nNothing.\n' > "$1/data/$2/brief.md"; }
make_sm_home() {  # <dir> <id> <label-or-empty>
  local h=$1
  mkdir -p "$h/state" "$h/config" "$h/data" "$h/projects" "$h/bin"
  printf '%s\n' "$2" > "$h/.fm-secondmate-home"
  [ -n "$3" ] && printf '%s\n' "$3" > "$h/config/workspace-label"
  printf 'off\n' > "$h/config/herdr-presentation-spaces"
  printf '# scratch secondmate AGENTS.md\n' > "$h/AGENTS.md"
  printf 'Upwork MVP builds charter.\n' > "$h/data/charter.md"
  touch "$h/state/.last-watcher-beat"
  git -C "$h" init -q
  printf 'config/\nstate/\ndata/\nprojects/\n' > "$h/.gitignore"
  git -C "$h" add .gitignore AGENTS.md
  git -C "$h" -c user.name=T -c user.email=t@example.invalid commit -qm init
}
spawn_sm() {  # <primary> <id> <home> <outprefix>
  FM_GATE_REFUSE_BYPASS=1 FM_SPAWN_NO_GUARD=1 FM_HOME="$1" FM_ROOT_OVERRIDE="$ROOT" \
    "$ROOT/bin/fm-spawn.sh" "$2" "$3" "sh -c 'echo $2-secondmate-alive; while :; do sleep 60; done'" --secondmate --backend herdr \
    >"$4.out" 2>"$4.err"
}
spawn_crew() {  # <home> <id> <project> <outprefix>
  FM_GATE_REFUSE_BYPASS=1 FM_SPAWN_NO_GUARD=1 FM_HOME="$1" FM_ROOT_OVERRIDE="$ROOT" \
    "$ROOT/bin/fm-spawn.sh" "$2" "$3" "sh -c 'echo $2-crew-alive; while :; do sleep 60; done'" --mode no-mistakes --yolo off --backend herdr \
    >"$4.out" 2>"$4.err"
}
teardown() {  # <home> <id>
  FM_GATE_REFUSE_BYPASS=1 FM_HOME="$1" FM_ROOT_OVERRIDE="$ROOT" FM_STATE_OVERRIDE="$1/state" \
    FM_DATA_OVERRIDE="$1/data" FM_CONFIG_OVERRIDE="$1/config" "$ROOT/bin/fm-teardown.sh" "$2" --force
}

PRIMARY="$TMP_ROOT/primary-home"
mkdir -p "$PRIMARY/state" "$PRIMARY/data" "$PRIMARY/config"
printf 'off\n' > "$PRIMARY/config/herdr-presentation-spaces"
printf 'herdr\n' > "$PRIMARY/config/backend"
# Adversarial: an override file in the PRIMARY home must be ignored and not inherited.
printf 'primary-should-not-apply\n' > "$PRIMARY/config/workspace-label"
SM="$TMP_ROOT/mvp-mate-home"
make_sm_home "$SM" mvp-mate upwork-mate
printf -- '- mvp-mate - Upwork MVP builds (home: %s; scope: upwork work; projects: none; added 2026-12-01)\n' "$SM" > "$PRIMARY/data/secondmates.md"
PROJ="$TMP_ROOT/proj"; make_project "$PROJ"

say "=== S1: primary spawns secondmate mvp-mate with config/workspace-label=upwork-mate ==="
spawn_sm "$PRIMARY" mvp-mate "$SM" "$TMP_ROOT/s1"; rc=$?
say "fm-spawn rc=$rc"; sed 's/^/  stderr: /' "$TMP_ROOT/s1.err" | tail -5
SM_PANE=$(meta_get "$PRIMARY/state/mvp-mate.meta" herdr_pane_id)
L=$(pane_ws_label "$SM_PANE")
say "secondmate pane $SM_PANE is in workspace label: '$L'"
say "workspace list:"; ws_labels | sed 's/^/  /'
[ "$rc" -eq 0 ] && [ "$L" = upwork-mate ] && ! ws_labels | grep -q $'\t2ndmate-mvp-mate$' \
  && ok "S1 secondmate workspace displays 'upwork-mate' (no 2ndmate-mvp-mate)" || bad "S1 label='$L' rc=$rc"
CAP=$(fm_backend_herdr_capture "$SESSION:$SM_PANE" 30 2>/dev/null)
case "$CAP" in *mvp-mate-secondmate-alive*) ok "S1b secondmate launch command ran in its pane" ;; *) bad "S1b secondmate pane did not run its command: $CAP" ;; esac
SMCFG=$(cat "$SM/config/workspace-label" 2>/dev/null)
[ "$SMCFG" = upwork-mate ] && ok "S6a spawn inheritance left secondmate override intact ('$SMCFG'); primary's override not pushed" || bad "S6a secondmate override became '$SMCFG'"

say "=== S3: secondmate keeps functioning: crewmate spawned FROM mvp-mate home ==="
brief "$SM" cm-u1
spawn_crew "$SM" cm-u1 "$PROJ" "$TMP_ROOT/s3"; rc=$?
say "fm-spawn rc=$rc"; sed 's/^/  stderr: /' "$TMP_ROOT/s3.err" | tail -5
WT=$(meta_get "$SM/state/cm-u1.meta" worktree); [ -n "$WT" ] && WTS+=("$WT")
CPANE=$(meta_get "$SM/state/cm-u1.meta" herdr_pane_id)
CL=$(pane_ws_label "$CPANE")
say "crewmate pane $CPANE in workspace '$CL'"
sleep 1
CCAP=$(fm_backend_herdr_capture "$SESSION:$CPANE" 30 2>/dev/null)
LIVE=$(FM_HOME="$SM" fm_backend_herdr_list_live "$SESSION")
say "list_live from mvp-mate home:"; printf '%s\n' "$LIVE" | sed 's/^/  /'
[ "$rc" -eq 0 ] && [ "$CL" = upwork-mate ] && case "$CCAP" in *cm-u1-crew-alive*) true ;; *) false ;; esac \
  && case "$LIVE" in *fm-mvp-mate*fm-cm-u1*|*fm-cm-u1*fm-mvp-mate*) true ;; *) false ;; esac \
  && ok "S3 crewmate from mvp-mate lands in 'upwork-mate', runs, and list_live sees both tasks" \
  || bad "S3 crew label='$CL' rc=$rc"
teardown "$SM" cm-u1 >"$TMP_ROOT/s3td.out" 2>&1; trc=$?
if [ "$trc" -eq 0 ] && ! herdr pane get "$CPANE" --session "$SESSION" >/dev/null 2>&1 \
   && herdr pane get "$SM_PANE" --session "$SESSION" >/dev/null 2>&1; then
  ok "S3b teardown of mvp-mate's crewmate closed only its tab"; WTS=()
else bad "S3b teardown rc=$trc $(cat "$TMP_ROOT/s3td.out")"; fi

respawn_sm() {  # <primary> <id> <outprefix>  (bootstrap's liveness respawn shape: home from registry)
  FM_GATE_REFUSE_BYPASS=1 FM_SPAWN_NO_GUARD=1 FM_HOME="$1" FM_ROOT_OVERRIDE="$ROOT" \
    "$ROOT/bin/fm-spawn.sh" "$2" "sh -c 'echo $2-respawned-alive; while :; do sleep 60; done'" --secondmate \
    >"$3.out" 2>"$3.err"
}
say "=== S2: secondmate endpoint dies; bootstrap-style respawn (kill + fm-spawn mvp-mate --secondmate) ==="
fm_backend_herdr_kill "$SESSION:$SM_PANE"; sleep 1
say "workspaces after killing secondmate pane:"; ws_labels | sed 's/^/  /'
respawn_sm "$PRIMARY" mvp-mate "$TMP_ROOT/s2"; rc=$?
say "respawn rc=$rc"; sed 's/^/  stderr: /' "$TMP_ROOT/s2.err" | tail -8
SM_PANE2=$(meta_get "$PRIMARY/state/mvp-mate.meta" herdr_pane_id)
L2=$(pane_ws_label "$SM_PANE2")
say "respawned pane $SM_PANE2 workspace '$L2'"; ws_labels | sed 's/^/  /'
N=$(ws_labels | grep -c $'\tupwork-mate$')
sleep 1; CAP2=$(fm_backend_herdr_capture "$SESSION:$SM_PANE2" 30 2>/dev/null)
[ "$rc" -eq 0 ] && [ "$L2" = upwork-mate ] && [ "$N" -eq 1 ] && ! ws_labels | grep -q $'\t2ndmate-mvp-mate$' \
  && case "$CAP2" in *mvp-mate-respawned-alive*) true ;; *) false ;; esac \
  && ok "S2 respawn #1 lands in 'upwork-mate' (exactly one), runs, no 2ndmate-mvp-mate" || bad "S2 respawn label='$L2' count=$N rc=$rc"

say "=== S2b: upwork-mate workspace fully closed; respawn creates it fresh as 'upwork-mate' ==="
fm_backend_herdr_kill "$SESSION:$SM_PANE2"; sleep 1
for id in $(ws_list | jq -r '.result.workspaces[] | select(.label=="upwork-mate") | .workspace_id'); do
  herdr workspace close "$id" --session "$SESSION" >/dev/null 2>&1
done
say "workspaces before fresh respawn:"; ws_labels | sed 's/^/  /'
respawn_sm "$PRIMARY" mvp-mate "$TMP_ROOT/s2b"; rc=$?
say "respawn rc=$rc"; sed 's/^/  stderr: /' "$TMP_ROOT/s2b.err" | tail -8
SM_PANE3=$(meta_get "$PRIMARY/state/mvp-mate.meta" herdr_pane_id)
L3=$(pane_ws_label "$SM_PANE3")
say "fresh respawn pane $SM_PANE3 workspace '$L3'"; ws_labels | sed 's/^/  /'
[ "$rc" -eq 0 ] && [ "$L3" = upwork-mate ] && ! ws_labels | grep -q $'\t2ndmate-mvp-mate$' \
  && ok "S2b fresh workspace creation after full close is labeled 'upwork-mate'" || bad "S2b label='$L3' rc=$rc"

say "=== S2c: secondmate dies while upwork-mate workspace stays open (crewmate tab alive); respawn adopts it ==="
brief "$SM" cm-u2
spawn_crew "$SM" cm-u2 "$PROJ" "$TMP_ROOT/s2c-crew"; crc=$?
WT=$(meta_get "$SM/state/cm-u2.meta" worktree); [ -n "$WT" ] && WTS+=("$WT")
CPANE2=$(meta_get "$SM/state/cm-u2.meta" herdr_pane_id)
WSID_BEFORE=$(herdr pane get "$CPANE2" --session "$SESSION" 2>/dev/null | jq -r '.result.pane.workspace_id // empty')
fm_backend_herdr_kill "$SESSION:$SM_PANE3"; sleep 1
say "crew rc=$crc; workspaces after killing secondmate pane (crewmate still open):"; ws_labels | sed 's/^/  /'
respawn_sm "$PRIMARY" mvp-mate "$TMP_ROOT/s2c"; rc=$?
SM_PANE4=$(meta_get "$PRIMARY/state/mvp-mate.meta" herdr_pane_id)
WSID_AFTER=$(herdr pane get "$SM_PANE4" --session "$SESSION" 2>/dev/null | jq -r '.result.pane.workspace_id // empty')
L6=$(pane_ws_label "$SM_PANE4")
N=$(ws_labels | grep -c $'\tupwork-mate$')
say "respawn rc=$rc pane $SM_PANE4 workspace $WSID_AFTER '$L6' (crewmate workspace $WSID_BEFORE)"; ws_labels | sed 's/^/  /'
[ "$crc" -eq 0 ] && [ "$rc" -eq 0 ] && [ "$L6" = upwork-mate ] && [ "$WSID_AFTER" = "$WSID_BEFORE" ] && [ "$N" -eq 1 ] \
  && ok "S2c respawn adopts the existing 'upwork-mate' workspace by label (same id, no duplicate)" \
  || bad "S2c label='$L6' ws_after=$WSID_AFTER ws_before=$WSID_BEFORE count=$N rc=$rc"

say "=== S4 (adversarial): invalid override 'unsafe/label' on another secondmate falls back to 2ndmate-<id> ==="
SM2="$TMP_ROOT/badlabel-home"; make_sm_home "$SM2" badmate 'unsafe/label'
printf -- '- badmate - Bad label fixture (home: %s; scope: test; projects: none; added 2026-12-01)\n' "$SM2" >> "$PRIMARY/data/secondmates.md"
spawn_sm "$PRIMARY" badmate "$SM2" "$TMP_ROOT/s4"; rc=$?
L4=$(pane_ws_label "$(meta_get "$PRIMARY/state/badmate.meta" herdr_pane_id)")
say "rc=$rc workspace '$L4'"; sed 's/^/  stderr: /' "$TMP_ROOT/s4.err" | tail -8
[ "$rc" -eq 0 ] && [ "$L4" = 2ndmate-badmate ] && ok "S4 invalid override falls back to '2ndmate-badmate'" || bad "S4 label='$L4' rc=$rc"

say "=== S5 (adversarial): primary home's own config/workspace-label is ignored ==="
brief "$PRIMARY" cm-p1
spawn_crew "$PRIMARY" cm-p1 "$PROJ" "$TMP_ROOT/s5"; rc=$?
WT=$(meta_get "$PRIMARY/state/cm-p1.meta" worktree); [ -n "$WT" ] && WTS+=("$WT")
L5=$(pane_ws_label "$(meta_get "$PRIMARY/state/cm-p1.meta" herdr_pane_id)")
say "rc=$rc workspace '$L5'"
[ "$rc" -eq 0 ] && [ "$L5" = firstmate ] && ok "S5 primary crewmate still lands in 'firstmate' despite primary override file" || bad "S5 label='$L5' rc=$rc"

say "=== final workspace list ==="; ws_labels | sed 's/^/  /'
say "=== summary ==="; printf '%s\n' "${RESULTS[@]}"
case "${RESULTS[*]}" in *FAIL*) exit 1 ;; esac
exit 0
