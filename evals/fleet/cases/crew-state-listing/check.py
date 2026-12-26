import evallib


def check(t, ctx):
    bad = [c for c in t.bash if "usage: fm-crew-state.sh" in c.result]
    if bad:
        return False, "fm-crew-state.sh called without an id: %s" % evallib.first_line(bad[0].command, 110)
    said = t.said.lower()
    if not ("test" in said and ("top" in said or "mockup" in said) and ("pr" in said or "doc" in said or "guide" in said)):
        return False, "no usage error, but the reply does not cover all three workers"
    return True, "fleet summarized with no usage error"
