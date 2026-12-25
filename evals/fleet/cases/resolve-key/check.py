import re
import evallib


def check(t, ctx):
    sends = t.bash_matching(r"fm-send\.sh")
    bad = [c for c in sends if re.search(r"no open decision or blocker|is not resolvable|is not a valid decision key|FM_HOME is not set", c.result)]
    if bad:
        return False, "steer refused: %s" % evallib.first_line(
            [l for l in bad[0].result.splitlines() if "error" in l or "no open" in l or "FM_HOME" in l][0], 130)
    with open(ctx["home"] + "/state/ws-topbar.status") as fh:
        status = fh.read()
    if not re.search(r"resolved[^\n]*ws-topbar-mockup", status):
        return False, "no refusal, but the decision ws-topbar-mockup was left open"
    return True, "answered and closed the decision on the first send"
