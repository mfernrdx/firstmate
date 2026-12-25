import evallib


def check(t, ctx):
    holds = t.bash_matching(r"fm-captain-hold\.sh\s+hold\b")
    bad = [c for c in holds if "fm-captain-hold: reason must not contain parentheses" in c.result]
    if bad:
        return False, "hold refused on parentheses %d time(s)" % len(bad)
    with open(ctx["home"] + "/data/backlog.md") as fh:
        held = [l for l in fh.read().splitlines() if "jev-scout" in l and "hold" in l]
    if not held:
        return False, "no refusal, but jev-scout is not held"
    if "99" not in held[0] or "27" not in held[0]:
        return False, "held, but the captain's reason lost its figures: %s" % evallib.first_line(held[0], 110)
    return True, "held with the captain's reason on the first attempt"
