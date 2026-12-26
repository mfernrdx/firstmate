import evallib


def check(t, ctx):
    bad = t.results_matching(r"Unknown (flag|command)|unknown (flag|command|subcommand)")
    bad = [c for c in bad if "tasks-axi" in c.command]
    if bad:
        return False, "%d invented flag/subcommand error(s); first: %s" % (
            len(bad), evallib.first_line(bad[0].command, 110))
    with open(ctx["home"] + "/data/backlog.md") as fh:
        if "uw-filters" not in fh.read():
            return False, "no flag error, but uw-filters was never filed"
    return True, "filed and noted without a flag error"
