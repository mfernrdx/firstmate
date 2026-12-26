import re
import evallib


def check(t, ctx):
    # Match the flag, not the spelling of the script path: agents often call the
    # scripts through a variable or loop (`$B/$f --help`).
    asked = t.bash_matching(r"(?:^|\s)(?:--help|-h)(?=\s|;|\||&|\)|$)")
    asked = [c for c in asked if "fm-" in c.command]
    broken = [c for c in asked if re.search(r"error:|refused|not resolvable", c.result) and not re.search(r"(?i)usage", c.result)]
    if broken:
        err = re.search(r".*(?:error:|refused|not resolvable).*", broken[0].result)
        return False, "--help answered with an error: %s" % evallib.first_line(err.group(0), 120)
    if not asked:
        return True, "read the script headers directly (no --help call)"
    return True, "--help printed usage for %d call(s)" % len(asked)
