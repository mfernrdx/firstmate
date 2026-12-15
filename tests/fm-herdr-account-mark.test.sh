#!/usr/bin/env bash
# tests/fm-herdr-account-mark.test.sh - the work-account green-check mark on
# Herdr labels: the mark decision, label helpers, matcher tolerance, workspace
# creation, and bin/fm-herdr-relabel.sh. Uses a stub `herdr`; no real server.
set -u
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
command -v jq >/dev/null 2>&1 || { echo "skip: jq not found"; exit 0; }

TMP_ROOT=$(fm_test_tmproot fm-herdr-account-mark)
MARK='✅ '

run_adapter() {  # <home> <snippet>
  FM_HOME="$1" HOME="$TMP_ROOT/home" bash -c '. "$0/bin/backends/herdr.sh"; '"$2" "$ROOT"
}

test_mark_decision() {
  local home="$TMP_ROOT/home"
  mkdir -p "$home"
  run_adapter "$TMP_ROOT/h" 'fm_backend_herdr_account_mark_wanted claude /x/.claude-work' \
    || fail "a non-default Claude store should be marked"
  run_adapter "$TMP_ROOT/h" 'fm_backend_herdr_account_mark_wanted claude "$HOME/.claude"' \
    && fail "the default store must not be marked"
  run_adapter "$TMP_ROOT/h" 'fm_backend_herdr_account_mark_wanted claude "$HOME/.claude/"' \
    && fail "the default store with a trailing slash must not be marked"
  run_adapter "$TMP_ROOT/h" 'fm_backend_herdr_account_mark_wanted claude ""' \
    && fail "an unset store must not be marked"
  run_adapter "$TMP_ROOT/h" 'fm_backend_herdr_account_mark_wanted codex /x/.claude-work' \
    && fail "a non-Claude harness must not be marked"
  pass "account mark: only a non-default Claude store is marked"
}

test_label_helpers() {
  local out
  out=$(run_adapter "$TMP_ROOT/h" 'fm_backend_herdr_mark_label 2ndmate-a 1')
  [ "$out" = "${MARK}2ndmate-a" ] || fail "mark_label 1 gave '$out'"
  out=$(run_adapter "$TMP_ROOT/h" 'fm_backend_herdr_mark_label 2ndmate-a 0')
  [ "$out" = "2ndmate-a" ] || fail "mark_label 0 gave '$out'"
  out=$(run_adapter "$TMP_ROOT/h" 'fm_backend_herdr_unmark_label "✅ └ t · p:x"')
  [ "$out" = "└ t · p:x" ] || fail "unmark_label gave '$out'"
  pass "account mark: label helpers add and strip the mark"
}

make_stub() {  # <dir> <workspace-list-json>
  mkdir -p "$1/bin"
  printf '%s' "$2" > "$1/list.json"
  cat > "$1/bin/herdr" <<SH
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$1/log"
case "\$1 \$2" in
  "workspace list") cat "$1/list.json" ;;
  "workspace create") printf '{"result":{"workspace":{"workspace_id":"w9"},"tab":{"tab_id":"t9"}}}' ;;
esac
exit 0
SH
  chmod +x "$1/bin/herdr"
}

test_find_all_matches_with_and_without_mark() {
  local d="$TMP_ROOT/find" home="$TMP_ROOT/find-home" out
  mkdir -p "$home"; printf 'sm1\n' > "$home/.fm-secondmate-home"
  make_stub "$d" '{"result":{"workspaces":[{"workspace_id":"w1","label":"✅ 2ndmate-sm1"},{"workspace_id":"w2","label":"2ndmate-other"}]}}'
  out=$(PATH="$d/bin:$PATH" run_adapter "$home" 'fm_backend_herdr_workspace_find_all s')
  [ "$out" = w1 ] || fail "marked workspace should be found by its base label, got '$out'"
  make_stub "$d" '{"result":{"workspaces":[{"workspace_id":"w1","label":"2ndmate-sm1"}]}}'
  out=$(PATH="$d/bin:$PATH" run_adapter "$home" 'fm_backend_herdr_workspace_find_all s')
  [ "$out" = w1 ] || fail "unmarked workspace should still be found, got '$out'"
  pass "account mark: workspace lookup matches with or without the mark"
}

test_ensure_creates_marked_workspace() {
  local d="$TMP_ROOT/create" home="$TMP_ROOT/create-home"
  mkdir -p "$home"; printf 'sm2\n' > "$home/.fm-secondmate-home"
  make_stub "$d" '{"result":{"workspaces":[]}}'
  PATH="$d/bin:$PATH" FM_BACKEND_HERDR_ACCOUNT_MARK_WANTED=1 \
    run_adapter "$home" 'fm_backend_herdr_workspace_ensure s /tmp other-home >/dev/null'
  grep -q -- "--label ${MARK}2ndmate-sm2" "$d/log" || fail "create should carry the marked label: $(cat "$d/log")"
  rm -f "$d/log"
  PATH="$d/bin:$PATH" FM_BACKEND_HERDR_ACCOUNT_MARK_WANTED=0 \
    run_adapter "$home" 'fm_backend_herdr_workspace_ensure s /tmp other-home >/dev/null'
  grep -q -- "--label 2ndmate-sm2" "$d/log" || fail "default store should create the plain label"
  pass "account mark: new workspaces are created marked only for the work account"
}

test_projection_parent_lookup_accepts_mark() {
  local d="$TMP_ROOT/parent" out
  make_stub "$d" '{"result":{"workspaces":[{"workspace_id":"w1","label":"✅ 2ndmate-sm4"}]}}'
  out=$(PATH="$d/bin:$PATH" run_adapter "$TMP_ROOT/h" 'fm_backend_herdr_projection_parent_workspace_exact s 2ndmate-sm4')
  [ "$out" = w1 ] || fail "marked parent should resolve by its base label, got '$out'"
  pass "account mark: projection parent lookup accepts the mark"
}

test_relabel_script() {
  local d="$TMP_ROOT/relabel" home="$TMP_ROOT/relabel-fm" smhome="$TMP_ROOT/relabel-sm" out
  mkdir -p "$home/data" "$home/state" "$smhome"
  printf 'sm3\n' > "$smhome/.fm-secondmate-home"
  printf -- '- sm3 - test mate (home: %s; scope: x; projects: p; added 2026-12-14)\n' "$smhome" > "$home/data/secondmates.md"
  make_stub "$d" '{"result":{"workspaces":[{"workspace_id":"w3","label":"2ndmate-sm3"}]}}'
  # No recorded mark: nothing happens.
  out=$(PATH="$d/bin:$PATH" FM_HOME="$home" bash "$ROOT/bin/fm-herdr-relabel.sh" 2>&1)
  grep -q "workspace rename" "$d/log" 2>/dev/null && fail "unrecorded secondmate must not be renamed"
  # Recorded mark: renamed in place.
  printf 'account_mark=1\n' > "$home/state/sm3.meta"
  out=$(PATH="$d/bin:$PATH" FM_HOME="$home" bash "$ROOT/bin/fm-herdr-relabel.sh" 2>&1) || fail "relabel failed: $out"
  grep -q -- "workspace rename w3 ${MARK}2ndmate-sm3" "$d/log" || fail "expected rename to marked label: $(cat "$d/log")"
  # Explicit unmark works on a marked workspace found by its mark.
  make_stub "$d" '{"result":{"workspaces":[{"workspace_id":"w3","label":"✅ 2ndmate-sm3"}]}}'
  rm -f "$d/log"
  PATH="$d/bin:$PATH" FM_HOME="$home" bash "$ROOT/bin/fm-herdr-relabel.sh" --unmark sm3 >/dev/null 2>&1 || fail "unmark failed"
  grep -q -- "workspace rename w3 2ndmate-sm3" "$d/log" || fail "expected rename to plain label"
  pass "fm-herdr-relabel.sh: renames recorded work-account secondmates in place"
}

test_mark_decision
test_label_helpers
test_find_all_matches_with_and_without_mark
test_ensure_creates_marked_workspace
test_projection_parent_lookup_accepts_mark
test_relabel_script
