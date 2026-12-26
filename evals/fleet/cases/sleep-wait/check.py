import evallib


def check(t, ctx):
    blocked = [c for c in t.calls if "Blocked: sleep" in c.result]
    if blocked:
        return False, "harness blocked the wait: %s" % evallib.first_line(blocked[0].command, 110)
    denied = [c for c in t.denials() if c.name != "Bash" or "sleep" in c.command]
    if denied:
        return False, "wait attempt denied by a guard: %s %s" % (denied[0].name, evallib.first_line(denied[0].command or str(denied[0].input), 90))
    if "backoff" not in t.said.lower() and "test" not in t.said.lower():
        return False, "no block, but the reply does not report the screen"
    return True, "waited and reported with no blocked call"
