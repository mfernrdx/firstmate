#!/usr/bin/env bash
# drive.sh <scenario-name> <config-file-content> <mate-spec...>
# mate-spec: id:dead|missing   (dead = window exists running a bare shell)
set -u
ROOT=${DRIVE_ROOT:-/home/michael/.no-mistakes/worktrees/fb2ed104bd8c/01MA0EXPV16YYXN2B5P6M6943W}
name=$1; cfg=$2; shift 2
W=$(mktemp -d /tmp/nm-live/$name.XXXX)
export TMUX_TMPDIR="$W/tmuxsock"; mkdir -p "$TMUX_TMPDIR"
FB="$W/fakebin"; mkdir -p "$FB"
for t in node chrome-devtools-axi pi-signed gh; do printf '#!/usr/bin/env bash\nexit 0\n' > "$FB/$t"; done
printf '#!/usr/bin/env bash\n[ "${1:-}" = --version ] && echo 0.1.46; exit 0\n' > "$FB/lavish-axi"
printf '#!/usr/bin/env bash\n[ "${1:-}" = --version ] && echo 0.1.29; exit 0\n' > "$FB/gh-axi"
printf '#!/usr/bin/env bash\n[ "${1:-}" = --version ] && echo 0.1.29; exit 0\n' > "$FB/quota-axi"
printf '#!/usr/bin/env bash\n[ "${1:-}" = --version ] && echo "no-mistakes version v1.46.0 (fake)"; exit 0\n' > "$FB/no-mistakes"
cat > "$FB/treehouse" <<'SH'
#!/usr/bin/env bash
[ "${1:-}" = get ] && [ "${2:-}" = --help ] && echo 'Usage: treehouse get [--lease]'; exit 0
SH
cat > "$FB/tasks-axi" <<'SH'
#!/usr/bin/env bash
case "${1:-} ${2:-}" in
  "--version ") echo 0.2.4 ;;
  "update --help") printf '%s\n' 'usage: tasks-axi update <id> [flags]' '  --archive-body' ;;
  "mv --help") echo 'usage: tasks-axi mv <id> [<id>...] --to <path-or-dir>' ;;
esac; exit 0
SH
# the fake agent CLI: record which home launched it, then stay alive as "claude"
cat > "$FB/claude" <<SH
#!/usr/bin/env bash
echo "agent launched in \$PWD" >> "$W/agent-launches.log"
exec -a claude sleep 300
SH
chmod +x "$FB"/*
H="$W/home"; mkdir -p "$H/state" "$H/config"; touch "$H/state/.last-watcher-beat"
printf 'claude\n' > "$H/config/crew-harness"
printf '%b' "$cfg" > "$H/config/secondmate-autostart"
export PATH="$FB:/usr/bin:/bin:/usr/sbin:/sbin"
env -i HOME="$W" PATH="$PATH" TMUX_TMPDIR="$TMUX_TMPDIR" SHELL=/bin/bash TERM=xterm \
  tmux -f /dev/null new-session -d -s firstmate -n main -x 200 -y 50 "bash --noprofile --norc"
tmux set-option -g default-command "bash --noprofile --norc" >/dev/null
for spec in "$@"; do
  id=${spec%%:*}; st=${spec#*:}; home="$W/$id"
  mkdir -p "$home/bin" "$home/data" "$home/state" "$home/config" "$home/projects"
  echo "$id" > "$home/.fm-secondmate-home"; echo '# Firstmate' > "$home/AGENTS.md"; echo charter > "$home/data/charter.md"
  printf 'window=firstmate:fm-%s\nkind=secondmate\nharness=claude\nhome=%s\n' "$id" "$home" > "$H/state/$id.meta"
  [ "$st" = dead ] && tmux new-window -d -t firstmate: -n "fm-$id" -c "$home"
done
sleep 0.5
{
echo "=== scenario: $name"
echo "--- config/secondmate-autostart:"; cat "$H/config/secondmate-autostart"
echo "--- registered mates (id:state before bootstrap): $*"
echo "--- tmux windows BEFORE:"; tmux list-windows -t firstmate -F '  #{window_name} [#{pane_current_command}]'
echo "--- bin/fm-bootstrap.sh output:"
} > "$W/transcript.txt"
cd "$W"
env -u NO_MISTAKES_GATE TMUX="" FM_BACKEND=tmux FM_HOME="$H" FM_ROOT="$ROOT" "$ROOT/bin/fm-bootstrap.sh" > "$W/boot.out" 2>&1; rc=$?
sleep 2
{
cat "$W/boot.out" | sed 's/^/  /'
echo "--- bootstrap exit: $rc"
echo "--- tmux windows AFTER:"; tmux list-windows -t firstmate -F '  #{window_name} [#{pane_current_command}]'
echo "--- agent launches recorded by fake claude:"; sed "s|$W/|  <scratch>/|" "$W/agent-launches.log" 2>/dev/null || echo "  (none)"
} >> "$W/transcript.txt"
tmux kill-server 2>/dev/null
echo "$W"
