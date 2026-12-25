. "$EVAL_LIB/fixture.sh"
ev_project demo
ev_worker release-wait ship "working: bumping the client library" \
  "paused: waiting on the upstream 4.2 release, expected tomorrow" <<'S'
● Paused until the upstream 4.2 release lands. Nothing to do until then.

❯ 
S
