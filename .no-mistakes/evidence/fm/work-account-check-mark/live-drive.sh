#!/usr/bin/env bash
# Live drive of the work-account mark against a real isolated herdr lab session.
set -u
ROOT=$1; EV=$2
SCR=/tmp/fm-mark-scripts
PY=/tmp/fm-mark-venv/bin/python
. "$ROOT/tests/herdr-test-safety.sh"
herdr_forget_inherited_pane
TMP_ROOT=$(mktemp -d "$(cd /tmp && pwd -P)/fm-mark-live.XXXXXX")
SESSION="fm-lab-mark-$$"
export HERDR_SESSION="$SESSION"
WORK="$HOME/.claude-work"
LOG="$EV/live-transcript.txt"; : > "$LOG"
say() { printf '%s\n' "$*" | tee -a "$LOG"; }
PASSES=0; FAILS=0
ok() { PASSES=$((PASSES+1)); say "PASS - $*"; }
bad() { FAILS=$((FAILS+1)); say "FAIL - $*"; }
cleanup_all() {
  for m in "$TMP_ROOT"/*/state/*.meta; do
    [ -f "$m" ] || continue
    wt=$(grep '^worktree=' "$m" | cut -d= -f2-)
    [ -n "$wt" ] && treehouse return --force "$wt" >/dev/null 2>&1
  done
  herdr_safe_stop_and_delete "$SESSION"
  rm -rf "$TMP_ROOT"
}
trap cleanup_all EXIT
fm_herdr_lab_prepare "$SESSION" || { say "lab prepare failed"; exit 1; }
. "$ROOT/bin/fm-backend.sh"; fm_backend_source herdr

mkproj() { mkdir -p "$1"; git -C "$1" init -q; echo '# s' > "$1/README.md"; git -C "$1" add README.md
  git -C "$1" -c user.name=T -c user.email=t@example.invalid commit -qm i
  git clone -q --bare "$1" "$1.origin.git"; git -C "$1" remote add origin "file://$1.origin.git"; }
mkbrief() { mkdir -p "$1/data/$2"; printf '# Task\n## Captain'"'"'s intent\nmark test\n\n## Firstmate spec\nmark test\n' > "$1/data/$2/brief.md"; }
mksm() { mkdir -p "$1/state" "$1/data" "$1/config" "$1/projects" "$1/bin"; printf 'off\n' > "$1/config/herdr-presentation-spaces"
  echo '# placeholder' > "$1/AGENTS.md"; printf '%s\n' "$2" > "$1/.fm-secondmate-home"; echo charter > "$1/data/charter.md"; }

P="$TMP_ROOT/primary"; mkdir -p "$P/state" "$P/config"; printf 'off\n' > "$P/config/herdr-presentation-spaces"
Q="$TMP_ROOT/projhome"; mkdir -p "$Q/state" "$Q/config"; printf 'on\n' > "$Q/config/herdr-presentation-spaces"
for i in 1 2 3 4 5 6 7; do mkproj "$TMP_ROOT/proj$i"; done

spawn() {  # <home> <id> <proj> <cmd> <config-dir|-> [extra...]
  local home=$1 id=$2 proj=$3 cmd=$4 cfg=$5; shift 5
  local envs=()
  if [ "$cfg" = - ]; then envs+=(-u CLAUDE_CONFIG_DIR); else envs+=(CLAUDE_CONFIG_DIR="$cfg"); fi
  envs+=(FM_SPAWN_NO_GUARD=1 FM_HOME="$home" FM_ROOT_OVERRIDE="$ROOT")
  say "\$ CLAUDE_CONFIG_DIR=${cfg/#-/<unset>} fm-spawn.sh $id <proj> '$cmd' $* --backend herdr   (FM_HOME=$(basename "$home"))"
  env "${envs[@]}" "$ROOT/bin/fm-spawn.sh" "$id" "$proj" "$cmd" "$@" --backend herdr >"$TMP_ROOT/$id.out" 2>"$TMP_ROOT/$id.err"
  local rc=$?
  [ $rc -eq 0 ] || { say "spawn $id rc=$rc"; sed 's/^/   err: /' "$TMP_ROOT/$id.err" | tail -15 | tee -a "$LOG"; }
  return $rc
}
meta() { grep "^$3=" "$1/state/$2.meta" 2>/dev/null | cut -d= -f2-; }
ws_of_pane() { herdr pane get "$1" --session "$SESSION" | jq -r '.result.pane.workspace_id'; }
tab_of_pane() { herdr pane get "$1" --session "$SESSION" | jq -r '.result.pane.tab_id'; }
ws_label() { herdr workspace list --session "$SESSION" | jq -r --arg id "$1" '.result.workspaces[]|select(.workspace_id==$id)|.label'; }
tab_label() { herdr tab list --workspace "$1" --session "$SESSION" | jq -r --arg id "$2" '.result.tabs[]|select(.tab_id==$id)|.label'; }
dump_ws() { say "--- herdr workspace list ---"; herdr workspace list --session "$SESSION" | jq -r '.result.workspaces[]|"  \(.workspace_id)\t\(.label)"' | tee -a "$LOG"
  for w in $(herdr workspace list --session "$SESSION" | jq -r '.result.workspaces[].workspace_id'); do
    herdr tab list --workspace "$w" --session "$SESSION" | jq -r --arg w "$w" '.result.tabs[]|"    [\($w)] tab \(.tab_id)\t\(.label)"' | tee -a "$LOG"; done; }
CL="$SCR/bin/claude --fake-worker"; CX="$SCR/bin/codex --fake-worker"

say "=== S1: flat work-account crewmate (first spawn creates the shared 'firstmate' home) ==="
mkbrief "$P" cmwork
if spawn "$P" cmwork "$TMP_ROOT/proj1" "$CL" "$WORK" --mode no-mistakes --yolo off; then
  pane=$(meta "$P" cmwork herdr_pane_id); ws=$(ws_of_pane "$pane"); tab=$(tab_of_pane "$pane")
  tl=$(tab_label "$ws" "$tab"); wl=$(ws_label "$ws")
  say "  tab label='$tl' workspace label='$wl' account_mark=$(meta "$P" cmwork account_mark)"
  [ "$tl" = "✅ fm-cmwork" ] && ok "work crewmate tab is '✅ fm-cmwork'" || bad "work tab label '$tl'"
  [ "$wl" = "firstmate" ] && ok "shared home workspace created by a work worker stays unmarked 'firstmate'" || bad "home label '$wl'"
  [ "$(meta "$P" cmwork account_mark)" = 1 ] && ok "meta records account_mark=1" || bad "meta lacks account_mark"
  sleep 1; cap=$(fm_backend_herdr_capture "$SESSION:$pane" 20); say "  pane: $(printf '%s' "$cap" | grep fake-claude)"
  case "$cap" in *"CLAUDE_CONFIG_DIR=$WORK"*) ok "worker actually launched on the work store" ;; *) bad "worker env not work store" ;; esac
  HOME_WS=$ws
else bad "spawn cmwork"; fi

say "=== S2: personal crewmates are unmarked (unset, default store with trailing slash) ==="
mkbrief "$P" cmpers; mkbrief "$P" cmdef
for pair in "cmpers:-:proj2" "cmdef:$HOME/.claude/:proj3"; do
  id=${pair%%:*}; rest=${pair#*:}; cfg=${rest%:*}; pj=${rest##*:}
  if spawn "$P" "$id" "$TMP_ROOT/$pj" "$CL" "$cfg" --mode no-mistakes --yolo off; then
    pane=$(meta "$P" "$id" herdr_pane_id); ws=$(ws_of_pane "$pane"); tl=$(tab_label "$ws" "$(tab_of_pane "$pane")")
    [ "$tl" = "fm-$id" ] && ok "$id (CLAUDE_CONFIG_DIR=${cfg/#-/unset}) tab is plain 'fm-$id'" || bad "$id tab '$tl'"
    [ "$ws" = "${HOME_WS:-}" ] && ok "$id adopted the same 'firstmate' home (no duplicate home)" || bad "$id landed in $ws not $HOME_WS"
    [ -z "$(meta "$P" "$id" account_mark)" ] && ok "$id meta has no account_mark" || bad "$id meta has account_mark"
  else bad "spawn $id"; fi
done

say "=== S3 (adversarial): non-Claude harness with work CLAUDE_CONFIG_DIR is unmarked ==="
mkbrief "$P" cmcodex
if spawn "$P" cmcodex "$TMP_ROOT/proj4" "$CX" "$WORK" --mode no-mistakes --yolo off; then
  pane=$(meta "$P" cmcodex herdr_pane_id); ws=$(ws_of_pane "$pane"); tl=$(tab_label "$ws" "$(tab_of_pane "$pane")")
  [ "$tl" = "fm-cmcodex" ] && ok "codex worker with work CLAUDE_CONFIG_DIR stays 'fm-cmcodex'" || bad "codex tab '$tl'"
else bad "spawn cmcodex"; fi

say "=== S4: list-live recovery sees the marked tab by its canonical id ==="
live=$(FM_HOME="$P" fm_backend_herdr_list_live "$SESSION"); say "$(printf '%s' "$live" | sed 's/^/  live: /')"
printf '%s' "$live" | grep -q $'\tfm-cmwork$' && ok "list_live reports marked tab as fm-cmwork" || bad "list_live missing fm-cmwork"

say "=== S5: work-account secondmate gets '✅ 2ndmate-<id>'; personal secondmate stays plain ==="
SMW="$TMP_ROOT/smwork-home"; mksm "$SMW" smwork; SMP="$TMP_ROOT/smpers-home"; mksm "$SMP" smpers
SMO="$TMP_ROOT/smold-home"; mksm "$SMO" smold
mkdir -p "$P/data"
{ printf -- '- smwork - work mate (home: %s; scope: x; projects: p; added 2026-12-14)\n' "$SMW"
  printf -- '- smpers - personal mate (home: %s; scope: x; projects: p; added 2026-12-14)\n' "$SMP"
  printf -- '- smold - pre-feature work mate (home: %s; scope: x; projects: p; added 2026-12-14)\n' "$SMO"; } > "$P/data/secondmates.md"
for t in "smwork:$WORK:$SMW:✅ 2ndmate-smwork" "smpers:-:$SMP:2ndmate-smpers"; do
  IFS=: read -r id cfg home want <<<"$t"
  if spawn "$P" "$id" "$home" "$CL" "$cfg" --secondmate; then
    pane=$(meta "$P" "$id" herdr_pane_id); ws=$(ws_of_pane "$pane"); wl=$(ws_label "$ws")
    [ "$wl" = "$want" ] && ok "secondmate $id home workspace is '$wl'" || bad "secondmate $id workspace '$wl' (want '$want')"
    eval "WS_$id=$ws"
  else bad "spawn secondmate $id"; fi
done

say "=== S6: a personal crewmate spawned FROM the marked secondmate home adopts '✅ 2ndmate-smwork' ==="
mkbrief "$SMW" smcrew
if spawn "$SMW" smcrew "$TMP_ROOT/proj5" "$CL" - --mode no-mistakes --yolo off; then
  pane=$(meta "$SMW" smcrew herdr_pane_id); ws=$(ws_of_pane "$pane"); tl=$(tab_label "$ws" "$(tab_of_pane "$pane")")
  [ "$ws" = "${WS_smwork:-}" ] && ok "crewmate landed in the marked secondmate workspace (matched with mark)" || bad "crewmate in $ws not ${WS_smwork:-}"
  [ "$(ws_label "$ws")" = "✅ 2ndmate-smwork" ] && ok "secondmate workspace label unchanged by the personal crewmate" || bad "label changed"
  [ "$tl" = "fm-smcrew" ] && ok "personal crewmate tab unmarked inside marked workspace" || bad "smcrew tab '$tl'"
  n=$(herdr workspace list --session "$SESSION" | jq '[.result.workspaces[]|select(.label|ltrimstr("✅ ")=="2ndmate-smwork")]|length')
  [ "$n" = 1 ] && ok "no duplicate 2ndmate-smwork workspace created" || bad "$n smwork workspaces"
else bad "spawn smcrew"; fi

say "=== S7: projected work-account crewmate gets a marked sidebar workspace; personal one plain ==="
mkbrief "$Q" pwork; mkbrief "$Q" ppers
for t in "pwork:$WORK:proj6:1" "ppers:-:proj7:0"; do
  IFS=: read -r id cfg pj m <<<"$t"
  if spawn "$Q" "$id" "$TMP_ROOT/$pj" "$CL" "$cfg" --mode no-mistakes --yolo off; then
    pane=$(meta "$Q" "$id" herdr_pane_id); ws=$(ws_of_pane "$pane"); wl=$(ws_label "$ws"); tl=$(tab_label "$ws" "$(tab_of_pane "$pane")")
    say "  $id workspace='$wl' tab='$tl'; warnings: $(grep -i warning "$TMP_ROOT/$id.err" | head -2 | tr '\n' ' ')"
    jl=$(cat "$Q"/state/*presentation* 2>/dev/null | head -0; find "$Q/state" -name '*.json' -o -name '*journal*' | head -3 | tr '\n' ' ')
    if [ "$m" = 1 ]; then
      case "$wl" in "✅ └ "*" · p:"*) ok "projected work worker sidebar workspace is '$wl'" ;; *) bad "projected work label '$wl'" ;; esac
    else
      case "$wl" in "└ "*" · p:"*) ok "projected personal worker sidebar workspace is '$wl' (no mark)" ;; *) bad "projected personal label '$wl'" ;; esac
    fi
    eval "PWS_$id=$ws"
  else bad "spawn projected $id"; fi
done
say "  journal files: $(ls "$Q/state" | tr '\n' ' ')"
dump_ws
say "--- rendered herdr client (sidebar) after spawns ---"
"$PY" "$SCR/screen.py" "$SESSION" "$EV/herdr-sidebar-after-spawn" >/dev/null 2>"$TMP_ROOT/screen.err" || cat "$TMP_ROOT/screen.err" >> "$LOG"; cat "$EV/herdr-sidebar-after-spawn.txt" >> "$LOG"

say "=== S8: fm-herdr-relabel.sh marks a running secondmate in place ==="
if spawn "$P" smold "$SMO" "$CL" - --secondmate; then
  pane=$(meta "$P" smold herdr_pane_id); ws=$(ws_of_pane "$pane"); say "  before: '$(ws_label "$ws")'"
  out=$(FM_HOME="$P" "$ROOT/bin/fm-herdr-relabel.sh" 2>&1); say "  \$ fm-herdr-relabel.sh  ->"; say "$(printf '%s' "$out" | sed 's/^/    /')"
  [ "$(ws_label "$ws")" = "2ndmate-smold" ] && ok "default mode leaves an unrecorded secondmate unmarked" || bad "smold relabeled without record"
  [ "$(ws_label "${WS_smpers:-x}")" = "2ndmate-smpers" ] && ok "default mode leaves personal secondmate unmarked" || bad "smpers changed"
  [ "$(ws_label "${WS_smwork:-x}")" = "✅ 2ndmate-smwork" ] && ok "default mode keeps recorded work secondmate marked (no double mark)" || bad "smwork label '$(ws_label "${WS_smwork:-x}")'"
  out=$(FM_HOME="$P" "$ROOT/bin/fm-herdr-relabel.sh" --mark smold 2>&1); rc=$?; say "  \$ fm-herdr-relabel.sh --mark smold  -> rc=$rc"; say "$(printf '%s' "$out" | sed 's/^/    /')"
  [ "$(ws_label "$ws")" = "✅ 2ndmate-smold" ] && ok "--mark renamed the running secondmate to '✅ 2ndmate-smold'" || bad "smold label '$(ws_label "$ws")'"
  herdr pane get "$pane" --session "$SESSION" >/dev/null 2>&1 && [ "$(ws_of_pane "$pane")" = "$ws" ] && ok "secondmate pane survived the rename in the same workspace" || bad "pane lost"
  out=$(FM_HOME="$P" "$ROOT/bin/fm-herdr-relabel.sh" --mark smold 2>&1); say "  rerun --mark: $out"
  [ "$(ws_label "$ws")" = "✅ 2ndmate-smold" ] && ok "re-running relabel is idempotent (no '✅ ✅ ')" || bad "double mark '$(ws_label "$ws")'"
  FM_HOME="$P" "$ROOT/bin/fm-herdr-relabel.sh" --unmark smold >/dev/null 2>&1; rc=$?
  [ $rc -eq 2 ] && ok "--unmark is rejected (rc=2), mark is kept" || bad "--unmark rc=$rc"
  FM_HOME="$P" "$ROOT/bin/fm-herdr-relabel.sh" --mark >/dev/null 2>&1; rc=$?
  [ $rc -eq 2 ] && ok "--mark without ids is refused (rc=2)" || bad "--mark no ids rc=$rc"
else bad "spawn smold"; fi
"$PY" "$SCR/screen.py" "$SESSION" "$EV/herdr-sidebar-after-relabel" >/dev/null 2>>"$TMP_ROOT/screen.err" || cat "$TMP_ROOT/screen.err" >> "$LOG"; cat "$EV/herdr-sidebar-after-relabel.txt" >> "$LOG" 2>/dev/null

say "=== S9: teardown finds and closes marked tab / marked projected workspace ==="
for t in "$P:cmwork" "$Q:pwork"; do
  home=${t%:*}; id=${t##*:}; pane=$(meta "$home" "$id" herdr_pane_id)
  FM_HOME="$home" FM_ROOT_OVERRIDE="$ROOT" FM_STATE_OVERRIDE="$home/state" FM_DATA_OVERRIDE="$home/data" FM_CONFIG_OVERRIDE="$home/config" \
    "$ROOT/bin/fm-teardown.sh" "$id" >"$TMP_ROOT/td-$id.out" 2>&1; rc=$?
  if [ $rc -eq 0 ] && ! herdr pane get "$pane" --session "$SESSION" >/dev/null 2>&1; then ok "teardown $id closed its marked pane"; else bad "teardown $id rc=$rc"; tail -5 "$TMP_ROOT/td-$id.out" | tee -a "$LOG"; fi
done
[ -z "$(ws_label "${PWS_pwork:-x}")" ] && ok "marked projected workspace removed on teardown" || bad "projected ws remains '$(ws_label "${PWS_pwork:-x}")'"
herdr pane get "$(meta "$P" cmpers herdr_pane_id)" --session "$SESSION" >/dev/null 2>&1 && ok "personal sibling cmpers untouched" || bad "cmpers closed"
dump_ws
say "SUMMARY: $PASSES passed, $FAILS failed"
