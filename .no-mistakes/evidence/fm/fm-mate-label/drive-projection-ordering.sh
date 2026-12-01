#!/usr/bin/env bash
# Live driver: presentation-spaces projection ordering with a renamed secondmate
# (mvp-mate home, config/workspace-label=upwork-mate) in a real Herdr lab session.
# Usage: drive-projection-ordering.sh <repo-root> <screen-capture-prefix>
set -u
ROOT=$1
CAP_PREFIX=${2:-}
. "$ROOT/tests/herdr-test-safety.sh"
herdr_forget_inherited_pane

TMP_ROOT=$(mktemp -d "$(cd "${TMPDIR:-/tmp}" && pwd -P)/fm-wsorder.XXXXXX")
SESSION="fm-lab-wsorder-$$"
export HERDR_SESSION="$SESSION" FM_BACKEND=herdr TMUX_TMPDIR="$TMP_ROOT"
WTS=(); RESULTS=()
cleanup_all() {
  local wt
  tmux kill-server >/dev/null 2>&1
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
ws_labels() { ws_list | jq -r '.result.workspaces[] | .label'; }
meta_get() { grep "^$2=" "$1" | head -1 | cut -d= -f2-; }
make_project() {
  local dir=$1
  mkdir -p "$dir"; git -C "$dir" init -q
  printf '# scratch\n' > "$dir/README.md"; git -C "$dir" add README.md
  git -C "$dir" -c user.name=T -c user.email=t@example.invalid commit -qm initial
  git clone --quiet --bare "$dir" "$dir.origin.git"
  git -C "$dir" remote add origin "file://$dir.origin.git"
}
brief() { mkdir -p "$1/data/$2"; printf '# Task\n## Captain'"'"'s intent\nLive order check.\n\n## Firstmate spec\nNothing.\n' > "$1/data/$2/brief.md"; }
spawn_crew() {  # <home> <id> <outprefix>
  brief "$1" "$2"
  FM_GATE_REFUSE_BYPASS=1 FM_SPAWN_NO_GUARD=1 FM_HOME="$1" FM_ROOT_OVERRIDE="$ROOT" \
    "$ROOT/bin/fm-spawn.sh" "$2" "$PROJ" "sh -c 'echo $2-alive; while :; do sleep 60; done'" --mode no-mistakes --yolo off --backend herdr \
    >"$3.out" 2>"$3.err"
  local rc=$? wt
  wt=$(meta_get "$1/state/$2.meta" worktree 2>/dev/null); [ -n "$wt" ] && WTS+=("$wt")
  return $rc
}

PRIMARY="$TMP_ROOT/primary-home"
mkdir -p "$PRIMARY/state" "$PRIMARY/data" "$PRIMARY/config"
printf 'herdr\n' > "$PRIMARY/config/backend"
: > "$PRIMARY/config/herdr-presentation-spaces"   # explicit opt-in (empty = on)
SM="$TMP_ROOT/mvp-mate-home"
mkdir -p "$SM/state" "$SM/config" "$SM/data" "$SM/projects" "$SM/bin"
printf 'mvp-mate\n' > "$SM/.fm-secondmate-home"
printf 'upwork-mate\n' > "$SM/config/workspace-label"
printf '# scratch secondmate AGENTS.md\n' > "$SM/AGENTS.md"
printf 'Upwork MVP builds charter.\n' > "$SM/data/charter.md"
touch "$SM/state/.last-watcher-beat"
git -C "$SM" init -q
printf 'config/\nstate/\ndata/\nprojects/\n' > "$SM/.gitignore"
git -C "$SM" add .gitignore AGENTS.md
git -C "$SM" -c user.name=T -c user.email=t@example.invalid commit -qm init
printf -- '- mvp-mate - Upwork MVP builds (home: %s; scope: upwork work; projects: none; added 2026-12-01)\n' "$SM" > "$PRIMARY/data/secondmates.md"
PROJ="$TMP_ROOT/proj"; make_project "$PROJ"

# Primary home workspace must exist first (as in a live fleet).
fm_backend_herdr_server_ensure "$SESSION" || { say "could not start lab server"; exit 2; }
herdr workspace create --label firstmate --cwd "$PRIMARY" --no-focus --session "$SESSION" >/dev/null || { say "could not create firstmate ws"; exit 2; }

say "=== step 1: primary spawns projected crewmate p1 ==="
spawn_crew "$PRIMARY" p1 "$TMP_ROOT/p1"; say "rc=$?"; tail -3 "$TMP_ROOT/p1.err" | sed 's/^/  stderr: /'
ws_labels | sed 's/^/  /'

say "=== step 2: primary spawns secondmate mvp-mate (flat) ==="
FM_GATE_REFUSE_BYPASS=1 FM_SPAWN_NO_GUARD=1 FM_HOME="$PRIMARY" FM_ROOT_OVERRIDE="$ROOT" \
  "$ROOT/bin/fm-spawn.sh" mvp-mate "$SM" "sh -c 'echo mvp-mate-alive; while :; do sleep 60; done'" --secondmate --backend herdr \
  >"$TMP_ROOT/sm.out" 2>"$TMP_ROOT/sm.err"; say "rc=$?"; tail -3 "$TMP_ROOT/sm.err" | sed 's/^/  stderr: /'
ws_labels | sed 's/^/  /'

say "=== step 3: mvp-mate spawns projected crewmate u1 ==="
spawn_crew "$SM" u1 "$TMP_ROOT/u1"; say "rc=$?"; tail -3 "$TMP_ROOT/u1.err" | sed 's/^/  stderr: /'
ws_labels | sed 's/^/  /'

say "=== step 4 (the reported bug): primary spawns projected crewmate p2 while renamed secondmate has a projected child ==="
spawn_crew "$PRIMARY" p2 "$TMP_ROOT/p2"; rc=$?
say "rc=$rc"; sed 's/^/  stderr: /' "$TMP_ROOT/p2.err" | tail -6
FINAL=$(ws_labels); printf '%s\n' "$FINAL" | sed 's/^/  /'
SHAPE=$(printf '%s\n' "$FINAL" | sed -E 's/^└ ([^ ]+) · p:.*/└ \1/' | paste -sd'|')
say "shape: $SHAPE"
if [ "$rc" -eq 0 ] && [ "$SHAPE" = "firstmate|└ p1|└ p2|upwork-mate|└ u1" ] \
   && ! grep -q "ambiguous workspace layout" "$TMP_ROOT/p2.err"; then
  ok "S7 primary's new projected child placed in firstmate's block, before 'upwork-mate' (no ambiguity warning)"
else
  bad "S7 shape='$SHAPE' rc=$rc ambiguous=$(grep -c 'ambiguous workspace layout' "$TMP_ROOT/p2.err")"
fi

say "=== step 5: mvp-mate spawns u2; it joins upwork-mate's block ==="
spawn_crew "$SM" u2 "$TMP_ROOT/u2"; rc=$?
FINAL=$(ws_labels); SHAPE=$(printf '%s\n' "$FINAL" | sed -E 's/^└ ([^ ]+) · p:.*/└ \1/' | paste -sd'|')
say "rc=$rc shape: $SHAPE"; sed 's/^/  stderr: /' "$TMP_ROOT/u2.err" | tail -4
[ "$rc" -eq 0 ] && [ "$SHAPE" = "firstmate|└ p1|└ p2|upwork-mate|└ u1|└ u2" ] \
  && ok "S7b renamed secondmate's own projected child joins its 'upwork-mate' block" || bad "S7b shape='$SHAPE' rc=$rc"

if [ -n "$CAP_PREFIX" ]; then
  say "=== attaching a real Herdr client (isolated tmux, 150x40) to capture the rendered sidebar ==="
  tmux new-session -d -s viewer -x 150 -y 40 \
    "env -u HERDR_ENV -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_SOCKET_PATH -u HERDR_BIN_PATH -u HERDR_SESSION herdr --session $SESSION"
  sleep 4
  tmux capture-pane -p -e -t viewer > "$CAP_PREFIX.ansi"
  tmux capture-pane -p -t viewer > "$CAP_PREFIX.txt"
  say "captured $(wc -l < "$CAP_PREFIX.txt") rows"
  tmux kill-server >/dev/null 2>&1
fi

say "=== summary ==="; printf '%s\n' "${RESULTS[@]}"
case "${RESULTS[*]}" in *FAIL*) exit 1 ;; esac
exit 0
