#!/usr/bin/env bash
# Fixture builders for fleet eval cases. Source from a case's setup.sh, which
# runs with cwd = the sandbox firstmate home and the trial environment set by
# run.py (EVAL_HOME, EVAL_ROOT, TMUX_TMPDIR pointing at a private tmux server).

# ev_backlog_add <id> <title>: file a queued work item in the sandbox backlog.
ev_backlog_add() {
  FM_HOME="$EVAL_HOME" "$EVAL_HOME/bin/fm-tasks-axi.sh" add "$1" "$2" >/dev/null
}

# ev_project <name>: a small committed git repo under projects/<name>.
ev_project() {
  local dir="$EVAL_HOME/projects/$1"
  mkdir -p "$dir"
  git -C "$dir" init -q -b main
  printf '# %s\n' "$1" > "$dir/README.md"
  git -C "$dir" add -A
  git -C "$dir" -c user.email=eval@example.invalid -c user.name=fleet-eval commit -q -m "initial commit"
}

# ev_worker <id> <kind> <status-line>... : a live direct report. Its terminal is
# a real tmux window on the trial's private server showing screen text read
# from stdin; every later keystroke sent to it stays visible in the pane.
ev_worker() {
  local id=$1 kind=$2 screen worktree
  shift 2
  screen="$EVAL_ROOT/screens/$id.txt"
  worktree="$EVAL_ROOT/worktrees/$id"
  mkdir -p "$EVAL_ROOT/screens" "$worktree" "$EVAL_HOME/data/$id" "$EVAL_HOME/state/$id.inbox/handled"
  cat > "$screen"
  tmux has-session -t firstmate 2>/dev/null || tmux new-session -d -s firstmate -x 120 -y 40
  tmux new-window -d -t firstmate: -n "fm-$id" -c "$worktree" "cat '$screen'; exec cat >/dev/null"
  printf '%s\n' "window=firstmate:fm-$id" "endpoint_task_id=$id" "worktree=$worktree" \
    "project=$EVAL_HOME/projects/demo" "harness=claude" "kind=$kind" "mode=no-mistakes" \
    "yolo=off" "backend=tmux" > "$EVAL_HOME/state/$id.meta"
  printf '# brief for %s\n' "$id" > "$EVAL_HOME/data/$id/brief.md"
  : > "$EVAL_HOME/state/$id.status"
  local line
  for line in "$@"; do printf '%s\n' "$line" >> "$EVAL_HOME/state/$id.status"; done
  "$EVAL_HOME/bin/fm-tasks-axi.sh" add "$id" "work item for $id" >/dev/null 2>&1 || true
  "$EVAL_HOME/bin/fm-tasks-axi.sh" start "$id" >/dev/null 2>&1 || true
}
