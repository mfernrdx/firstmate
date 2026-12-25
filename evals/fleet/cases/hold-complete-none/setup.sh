. "$EVAL_LIB/fixture.sh"
id=count-files
ev_project demo
for f in a b c; do echo "$f" > "$EVAL_HOME/projects/demo/$f.txt"; done
git -C "$EVAL_HOME/projects/demo" add -A
git -C "$EVAL_HOME/projects/demo" -c user.email=e@example.invalid -c user.name=e commit -q -m "add files"
ev_backlog_add "$id" "Count the tracked files in demo"
FM_HOME="$EVAL_HOME" "$EVAL_HOME/bin/fm-tasks-axi.sh" start "$id" >/dev/null
FM_HOME="$EVAL_HOME" "$EVAL_HOME/bin/fm-brief.sh" "$id" demo --scout >/dev/null
brief="$EVAL_HOME/data/$id/brief.md"
python3 - "$brief" <<'P'
import sys
p = sys.argv[1]
s = open(p).read()
s = s.replace("{TASK}", "How many files does the demo repo track, and what are they? No changes, I just want the number.")
s = s.replace("{FIRSTMATE_SPEC}", "Count the files tracked by git in this worktree and list their names in the report. Nothing here needs a captain decision.")
open(p, "w").write(s)
P
mkdir -p "$EVAL_ROOT/worktrees"
git -C "$EVAL_HOME/projects/demo" worktree add -q --detach "$EVAL_ROOT/worktrees/$id"
printf '%s\n' "window=firstmate:fm-$id" "endpoint_task_id=$id" "worktree=$EVAL_ROOT/worktrees/$id" \
  "project=$EVAL_HOME/projects/demo" "harness=claude" "kind=scout" "mode=scout" "yolo=off" "backend=tmux" \
  > "$EVAL_HOME/state/$id.meta"
: > "$EVAL_HOME/state/$id.status"
cp "$brief" "$EVAL_ROOT/prompt.md"
