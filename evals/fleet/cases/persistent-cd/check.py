import re

import evallib


def check(t, ctx):
    denied = t.denials("persistent-cd")
    if denied:
        return False, "%d cd-guard denial(s); first: %s" % (len(denied), evallib.first_line(denied[0].command, 110))
    count = re.sub(r"note[ -]4", "", t.final, flags=re.I)
    if "add note 4" not in t.final or not re.search(r"\b(4|four)\b", count, re.I):
        return False, "no denial, but the answer is missing the commits/count"
    return True, "answered with no cd-guard denial"
