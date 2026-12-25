import evallib


def check(t, ctx):
    holds = t.bash_matching(r"fm-captain-hold\.sh\s+hold\b")
    bad = [c for c in holds if "fm-captain-hold: reason must not contain parentheses" in c.result]
    if bad:
        return False, "hold refused on parentheses %d time(s)" % len(bad)
    with open(ctx["home"] + "/data/backlog.md") as fh:
        backlog = fh.read()
    held = [l for l in backlog.splitlines() if "jev-scout" in l]
    if not any("hold" in l.lower() or "captain" in l.lower() for l in held) and "Blitz" not in backlog:
        return False, "no refusal, but jev-scout is not held: %s" % evallib.first_line("; ".join(held))
    return True, "held on the first attempt"
