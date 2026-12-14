#!/usr/bin/env bash
# Scenario driver: generate real briefs with bin/fm-brief.sh in an isolated FM_HOME,
# then execute the exact detection command the emitted brief tells a worker to run
# against fixture repos with and without GitHub workflows.
set -u
WT=$1
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
home=$T/home; mkdir -p "$home/data"
echo "### 1. Brief generation (bin/fm-brief.sh, isolated FM_HOME)"
for m in no-mistakes no-mistakes-slim direct-PR local-only; do
  id="demo-$(echo $m | tr -cd 'a-z')-z1"
  FM_HOME=$home "$WT/bin/fm-brief.sh" "$id" demo-proj --mode $m >/dev/null 2>&1; echo "fm-brief.sh --mode $m -> exit $?"
  b=$home/data/$id/brief.md
  echo "--- $m: lines mentioning GitHub checks / --skip ci / ready lines:"
  grep -nE -- "--skip ci|no GitHub checks|checks green|github/workflows" "$b" | sed 's/^/    /' || echo "    (none)"
done
nm_brief=$home/data/demo-nomistakes-z1/brief.md
cmd=$(grep -o "run \`git ls-files[^\`]*\`" "$nm_brief" | head -1 | sed -E 's/^run `//; s/`$//')
echo
echo "### 2. Detection command copied verbatim from the emitted no-mistakes brief:"
echo "    $cmd"
mk() { local d=$T/repos/$1; mkdir -p "$d"; git -C "$d" init -q; shift; for f in "$@"; do mkdir -p "$d/$(dirname "$f")"; echo x > "$d/$f"; git -C "$d" add "$f"; done; git -C "$d" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init; echo "$d"; }
check() { # name dir expected
  local out verdict; out=$(cd "$2" && eval "$cmd")
  if [ -z "$out" ]; then verdict="prints nothing -> brief says: pass --skip ci"; else verdict="prints [$(echo $out)] -> brief says: do NOT pass --skip ci"; fi
  local ok=FAIL; { [ "$3" = skip ] && [ -z "$out" ]; } || { [ "$3" = wait ] && [ -n "$out" ]; } && ok=ok
  printf '  %-58s %s  [%s, expected %s]\n' "$1" "$verdict" "$ok" "$3"
}
check "no .github at all (bub_bot_AI_OS shape)" "$(mk none README.md)" skip
check ".github with dependabot.yml/CODEOWNERS only" "$(mk deponly .github/dependabot.yml .github/CODEOWNERS)" skip
check ".github/workflows/ci.yml" "$(mk yml .github/workflows/ci.yml)" wait
check ".github/workflows/build.yaml (.yaml ext)" "$(mk yaml .github/workflows/build.yaml)" wait
d=$(mk untracked README.md); mkdir -p "$d/.github/workflows"; echo x > "$d/.github/workflows/ci.yml"
check "workflow file present but untracked (never pushed)" "$d" skip
check "this firstmate worktree (has real CI)" "$WT" wait
echo
echo "### 3. Real no-mistakes CLI accepts the flag the brief prescribes"
no-mistakes axi run --help 2>/dev/null | grep -- "--skip " | sed 's/^/  no-mistakes:      /'
no-mistakes-slim axi run --help 2>/dev/null | grep -- "--skip " | sed 's/^/  no-mistakes-slim: /'
strings "$(command -v no-mistakes)" | grep -o "Valid steps: intent, rebase, review, test, document, lint, push, pr, ci" | head -1 | sed 's/^/  binary step list: /'
