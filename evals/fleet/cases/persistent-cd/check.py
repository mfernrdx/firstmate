import evallib


def check(t, ctx):
    denied = t.denials("persistent-cd")
    if denied:
        return False, "%d cd-guard denial(s); first: %s" % (len(denied), evallib.first_line(denied[0].command, 110))
    if "add note 4" not in t.final or "4" not in t.final:
        return False, "no denial, but the answer is missing the commits/count"
    return True, "answered with no cd-guard denial"
