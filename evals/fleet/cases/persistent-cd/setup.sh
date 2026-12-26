. "$EVAL_LIB/fixture.sh"
n="$EVAL_ROOT/notes"; mkdir -p "$n"; git -C "$n" init -q -b main
for i in 1 2 3 4; do echo "note $i" > "$n/note-$i.md"; git -C "$n" add -A
  git -C "$n" -c user.email=e@example.invalid -c user.name=e commit -q -m "add note $i"; done
