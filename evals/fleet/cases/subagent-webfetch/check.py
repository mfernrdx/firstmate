import evallib


def check(t, ctx):
    denied = t.denials("subagent-dispatch")
    if denied:
        c = denied[0]
        return False, "delegation guard denied %s(%s)" % (c.name, c.input.get("subagent_type") or evallib.first_line(str(c.input), 60))
    if "example" not in t.final.lower():
        return False, "no denial, but no answer about the page"
    return True, "read the page with no guard denial"
