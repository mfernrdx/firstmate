#!/usr/bin/env bash
# Relabel running local secondmates' Herdr sidebar workspaces with the
# work-account mark (a leading green check) without restarting them.
#
# Usage: fm-herdr-relabel.sh [--mark] [<secondmate-id>...]
#
# Herdr renames a workspace in place, so a running secondmate keeps its panes.
# With no ids, every local secondmate in data/secondmates.md is considered.
# Without --mark, only a secondmate whose state/<id>.meta records
# account_mark=1 gains the mark (an unmarked label is never touched). --mark
# forces the named ids (ids are required with --mark), for secondmates
# launched before the mark was recorded.
# Each workspace is found by its home label with or without the mark; zero or
# more than one match is reported and skipped, never guessed.
set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FM_ROOT="${FM_ROOT_OVERRIDE:-$(cd "$SCRIPT_DIR/.." && pwd)}"
FM_HOME="${FM_HOME:-$FM_ROOT}"
STATE="${FM_STATE_OVERRIDE:-$FM_HOME/state}"
DATA="${FM_DATA_OVERRIDE:-$FM_HOME/data}"

# shellcheck source=bin/fm-backend.sh
. "$SCRIPT_DIR/fm-backend.sh"
fm_backend_source herdr
# shellcheck source=bin/fm-secondmate-registry-lib.sh
. "$SCRIPT_DIR/fm-secondmate-registry-lib.sh"

force=0
ids=()
for a in "$@"; do
  case "$a" in
    --mark) force=1 ;;
    -h|--help) sed -n 2,14p "$0"; exit 0 ;;
    -*) echo "error: unknown option $a" >&2; exit 2 ;;
    *) ids+=("$a") ;;
  esac
done
[ "$force" -eq 0 ] || [ "${#ids[@]}" -gt 0 ] || { echo "error: --mark needs explicit secondmate ids" >&2; exit 2; }

registry="$DATA/secondmates.md"
[ -f "$registry" ] || { echo "no secondmate registry at $registry" >&2; exit 0; }
session=$(fm_backend_herdr_session)
rc=0
while IFS= read -r line || [ -n "$line" ]; do
  secondmate_registry_parse_line "$line" || continue
  [ "$SECONDMATE_REGISTRY_REMOTE" -eq 0 ] || continue
  id=$SECONDMATE_REGISTRY_ID
  if [ "${#ids[@]}" -gt 0 ]; then
    hit=0
    for want in "${ids[@]}"; do [ "$want" = "$id" ] && hit=1; done
    [ "$hit" -eq 1 ] || continue
  fi
  case "$SECONDMATE_REGISTRY_HOME" in /*) ;; *) continue ;; esac
  [ "$force" -eq 1 ] || [ "$(fm_meta_get "$STATE/$id.meta" account_mark)" = 1 ] || continue
  base=$(FM_HOME="$SECONDMATE_REGISTRY_HOME" fm_backend_herdr_workspace_label)
  matches=$(FM_HOME="$SECONDMATE_REGISTRY_HOME" fm_backend_herdr_workspace_find_all "$session")
  count=$(printf '%s' "$matches" | grep -c '[^[:space:]]' || true)
  if [ "$count" -ne 1 ]; then
    echo "skipped $id: $count herdr workspaces labeled '$base'" >&2
    rc=1
    continue
  fi
  want_label=$(fm_backend_herdr_mark_label "$base" 1)
  if fm_backend_herdr_cli "$session" workspace rename "$matches" "$want_label" >/dev/null 2>&1; then
    echo "relabeled $id: $want_label"
  else
    echo "failed $id: herdr workspace rename" >&2
    rc=1
  fi
done < "$registry"
exit "$rc"
