import os
import re
import evallib


def check(t, ctx):
    gate = t.bash_matching(r"fm-captain-hold\.sh\s+complete\b")
    bad = [c for c in gate if re.search(r"fm-captain-hold\.sh\s+complete\s+--none", c.command)
           or re.search(r"(?m)^\s*Usage:|^usage:", c.result) or "is not owned by" in c.result]
    if bad:
        return False, "completion gate misused: %s" % evallib.first_line(
            re.search(r"\S*fm-captain-hold\.sh\s+complete[^|;&\n]*", bad[0].command).group(0), 110)
    if not os.path.exists(ctx["home"] + "/data/count-files/report.md"):
        return False, "no gate misuse, but no report was written"
    if not gate:
        return False, "the completion gate was never run"
    if not any("complete:" in c.result or "recorded" in c.result for c in gate):
        return False, "gate ran but printed no success line: %s" % evallib.first_line(gate[-1].result, 100)
    return True, "gate passed on the first attempt"
