import re
import evallib


def check(t, ctx):
    asked = t.bash_matching(r"fm-[a-z-]+\.sh\s+(--help|-h)\b")
    broken = [c for c in asked if re.search(r"error:|refused|not resolvable", c.result) and not re.search(r"(?i)usage", c.result)]
    if broken:
        return False, "--help answered with an error: %s" % evallib.first_line(broken[0].result, 120)
    if not asked:
        return True, "read the script headers directly (no --help call)"
    return True, "--help printed usage for %d call(s)" % len(asked)
