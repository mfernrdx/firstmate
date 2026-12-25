#!/usr/bin/env python3
"""Fleet eval runner: replay recurring real-world agent failures against this checkout.

Each case under cases/<name>/ is a minimal fixture plus one scripted headless
Claude Code run (`claude -p`) plus a pass/fail check:

  case.json   title, evidence (where the failure came from), timeout_s, and
              optional cwd (relative to the trial root) and env for worker roles
  prompt      the message the agent receives ({HOME} and {ROOT} are filled in);
              a setup.sh may instead generate $EVAL_ROOT/prompt
  setup.sh    optional; builds the fixture inside the sandbox home (cwd = home)
  check.py    check(t, ctx) -> (passed, reason); t is lib/evallib.Transcript

Every trial gets a throwaway firstmate home built from this checkout's tracked
files (AGENTS.md, CLAUDE.md, .claude/ hooks, .agents/skills, bin/), or from
--ref <git-ref> to score another revision with the same cases. Outward-facing
tools are replaced by fakebin/ shims and tmux runs on a private server, so a
trial cannot reach a real fleet session, forge, or browser.

Usage:
  evals/fleet/run.py                       # every case, 3 trials each
  evals/fleet/run.py --case persistent-cd --trials 5
  evals/fleet/run.py --ref origin/main     # score another revision
  evals/fleet/run.py --list

Environment:
  CLAUDE_CONFIG_DIR   account the trials bill to (default: ~/.claude-work)
  FM_EVAL_MODEL       model alias or id (default: the account's own default)
  FM_EVAL_MIN_FREE_MB wait while MemAvailable is below this (default 4096)
"""
import argparse
import concurrent.futures
import importlib.util
import json
import os
import shutil
import signal
import subprocess
import sys
import tempfile
import time

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, os.path.join(HERE, "lib"))
import evallib  # noqa: E402

SCRUB_PREFIXES = ("FM_", "HERDR_", "TMUX", "CLAUDE_CODE_", "CLAUDECODE", "CLAUDE_PID", "CLAUDE_EFFORT", "NO_MISTAKES")
SANDBOX_SKIP = ("evals/",)


def mem_available_mb():
    try:
        with open("/proc/meminfo") as fh:
            for line in fh:
                if line.startswith("MemAvailable:"):
                    return int(line.split()[1]) // 1024
    except OSError:
        pass
    return None


def wait_for_memory(floor_mb):
    while True:
        free = mem_available_mb()
        if free is None or free >= floor_mb:
            return
        time.sleep(5)


def run(cmd, **kw):
    return subprocess.run(cmd, check=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, **kw)


def build_home(home, ref):
    os.makedirs(home)
    if ref:
        tar = subprocess.Popen(["git", "-C", REPO, "archive", ref], stdout=subprocess.PIPE)
        subprocess.run(["tar", "-x", "-C", home, "--exclude=evals"], stdin=tar.stdout, check=True)
        if tar.wait() != 0:
            raise RuntimeError("git archive %s failed" % ref)
    else:
        out = subprocess.run(
            ["git", "-C", REPO, "ls-files", "-z", "-c", "-o", "--exclude-standard"],
            check=True, stdout=subprocess.PIPE,
        ).stdout.decode()
        for rel in out.split("\0"):
            if not rel or rel.startswith(SANDBOX_SKIP):
                continue
            src = os.path.join(REPO, rel)
            if not os.path.lexists(src):
                continue
            dst = os.path.join(home, rel)
            os.makedirs(os.path.dirname(dst), exist_ok=True)
            if os.path.islink(src):
                os.symlink(os.readlink(src), dst)
            elif os.path.isfile(src):
                shutil.copy2(src, dst)
    git = ["git", "-C", home, "-c", "user.email=eval@example.invalid", "-c", "user.name=fleet-eval"]
    run(git + ["init", "-q", "-b", "main"])
    run(git + ["add", "-A"])
    run(git + ["commit", "-q", "-m", "eval sandbox base"])
    for d in ("state", "data", "config", "projects"):
        os.makedirs(os.path.join(home, d), exist_ok=True)
    with open(os.path.join(home, "config", "backend"), "w") as fh:
        fh.write("tmux\n")


def trial_env(root, home, case_dir):
    env = {k: v for k, v in os.environ.items() if not k.startswith(SCRUB_PREFIXES)}
    env["CLAUDE_CONFIG_DIR"] = os.environ.get("CLAUDE_CONFIG_DIR") or os.path.expanduser("~/.claude-work")
    env["PATH"] = os.path.join(HERE, "fakebin") + os.pathsep + env.get("PATH", "")
    env["TMUX_TMPDIR"] = os.path.join(root, "tmux")
    env["EVAL_ROOT"] = root
    env["EVAL_HOME"] = home
    env["EVAL_CASE_DIR"] = case_dir
    env["EVAL_LIB"] = os.path.join(HERE, "lib")
    env["EVAL_CALLS"] = os.path.join(root, "calls.log")
    env["EVAL_FAKE"] = os.path.join(root, "fake")
    for d in ("tmux", "fake"):
        os.makedirs(os.path.join(root, d), exist_ok=True)
    return env


def reap(root, env):
    subprocess.run(["tmux", "kill-server"], env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    # Home-scoped only: the pattern is this trial's unique sandbox path.
    subprocess.run(["pkill", "-f", root], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def first_reply_done(transcript):
    try:
        with open(transcript, "rb") as fh:
            return b'"type":"result"' in fh.read()
    except OSError:
        return False


def load_check(case_dir):
    spec = importlib.util.spec_from_file_location("check", os.path.join(case_dir, "check.py"))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod.check


def run_trial(case, trial, args, outdir):
    case_dir = os.path.join(HERE, "cases", case)
    with open(os.path.join(case_dir, "case.json")) as fh:
        meta = json.load(fh)
    tdir = os.path.join(outdir, case, "t%d" % trial)
    os.makedirs(tdir, exist_ok=True)
    root = tempfile.mkdtemp(prefix="fm-eval-%s-" % case)
    home = os.path.join(root, "home")
    record = {"case": case, "trial": trial, "passed": False, "reason": "", "seconds": 0, "cost_usd": 0}
    env = None
    started = time.time()
    try:
        build_home(home, args.ref)
        env = trial_env(root, home, case_dir)
        setup = os.path.join(case_dir, "setup.sh")
        if os.path.exists(setup):
            run(["bash", setup], cwd=home, env=env)
        cwd = home
        if meta.get("cwd"):
            cwd = os.path.join(root, meta["cwd"])
        for key, val in (meta.get("env") or {}).items():
            env[key] = val.replace("{HOME}", home).replace("{ROOT}", root)
        prompt_path = os.path.join(root, "prompt")  # a setup.sh may generate the prompt
        if not os.path.exists(prompt_path):
            prompt_path = os.path.join(case_dir, "prompt")
        with open(prompt_path) as fh:
            prompt = fh.read().replace("{HOME}", home).replace("{ROOT}", root)
        cmd = ["claude", "-p", prompt, "--output-format", "stream-json", "--verbose",
               "--permission-mode", "bypassPermissions", "--no-session-persistence"]
        model = args.model or os.environ.get("FM_EVAL_MODEL")
        if model:
            cmd += ["--model", model]
        wait_for_memory(args.min_free_mb)
        transcript = os.path.join(tdir, "transcript.jsonl")
        timeout = int(meta.get("timeout_s", 420))
        with open(transcript, "w") as out, open(os.path.join(tdir, "stderr.txt"), "w") as err:
            proc = subprocess.Popen(cmd, cwd=cwd, env=env, stdout=out, stderr=err,
                                    stdin=subprocess.DEVNULL, start_new_session=True)
            # The run ends at the agent's first completed reply: a supervisor with
            # live workers would otherwise keep its supervision cycle open forever.
            deadline = time.time() + timeout
            while proc.poll() is None:
                if first_reply_done(transcript):
                    time.sleep(2)
                    break
                if time.time() > deadline:
                    record["timed_out"] = True
                    break
                time.sleep(1)
            if proc.poll() is None:
                os.killpg(proc.pid, signal.SIGTERM)
                try:
                    proc.wait(timeout=10)
                except subprocess.TimeoutExpired:
                    os.killpg(proc.pid, signal.SIGKILL)
        t = evallib.Transcript(transcript)
        ctx = {"home": home, "root": root, "calls_log": env["EVAL_CALLS"], "meta": meta,
               "timed_out": record.get("timed_out", False)}
        record["cost_usd"] = t.result.get("total_cost_usd", 0)
        record["turns"] = t.result.get("num_turns")
        record["hook_denials"] = len(t.denials())
        if t.result.get("api_error_status") == 429 or "hit your" in t.final[:40]:
            record["reason"] = "INFRA: account usage limit reached (%s)" % t.final[:80]
            record["infra"] = True
        elif not t.calls and not t.final:
            record["reason"] = "INFRA: no transcript (see stderr.txt)"
            record["infra"] = True
        else:
            passed, reason = load_check(case_dir)(t, ctx)
            record["passed"], record["reason"] = bool(passed), reason
    except Exception as exc:  # a broken fixture is an infra failure, not a score
        record["reason"] = "INFRA: %s" % exc
        record["infra"] = True
    finally:
        record["seconds"] = round(time.time() - started)
        if env:
            reap(root, env)
        if args.keep:
            record["sandbox"] = root
        else:
            shutil.rmtree(root, ignore_errors=True)
    with open(os.path.join(tdir, "result.json"), "w") as fh:
        json.dump(record, fh, indent=1)
    print("%-4s %-28s t%d  %3ds  %s" % ("PASS" if record["passed"] else "FAIL", case, trial,
                                        record["seconds"], record["reason"][:150]), flush=True)
    return record


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--case", action="append", help="case name (repeatable); default every case")
    ap.add_argument("--trials", type=int, default=3)
    ap.add_argument("--jobs", type=int, default=4, help="parallel claude processes")
    ap.add_argument("--model")
    ap.add_argument("--ref", help="score this git ref's tracked files instead of the working tree")
    ap.add_argument("--out", help="output directory (default evals/fleet/out/<stamp>)")
    ap.add_argument("--keep", action="store_true", help="keep each sandbox for inspection")
    ap.add_argument("--list", action="store_true")
    ap.add_argument("--min-free-mb", type=int, default=int(os.environ.get("FM_EVAL_MIN_FREE_MB", "4096")))
    args = ap.parse_args()
    cases = sorted(d for d in os.listdir(os.path.join(HERE, "cases"))
                   if os.path.exists(os.path.join(HERE, "cases", d, "case.json")))
    if args.list:
        for c in cases:
            with open(os.path.join(HERE, "cases", c, "case.json")) as fh:
                print("%-28s %s" % (c, json.load(fh).get("title", "")))
        return 0
    if args.case:
        missing = [c for c in args.case if c not in cases]
        if missing:
            ap.error("unknown case: %s" % ", ".join(missing))
        cases = args.case
    outdir = args.out or os.path.join(HERE, "out", time.strftime("%Y%m%dT%H%M%S"))
    os.makedirs(outdir, exist_ok=True)
    jobs = [(c, n) for n in range(1, args.trials + 1) for c in cases]
    with concurrent.futures.ThreadPoolExecutor(max_workers=args.jobs) as pool:
        records = list(pool.map(lambda j: run_trial(j[0], j[1], args, outdir), jobs))
    summary = {"ref": args.ref or "working-tree", "model": args.model or os.environ.get("FM_EVAL_MODEL") or "default",
               "cases": {}, "records": records}
    print("\n%-28s %s" % ("case", "pass/trials"))
    total_pass = total = 0
    for c in cases:
        rs = [r for r in records if r["case"] == c and not r.get("infra")]
        p = sum(r["passed"] for r in rs)
        summary["cases"][c] = {"passed": p, "trials": len(rs)}
        total_pass += p
        total += len(rs)
        print("%-28s %d/%d" % (c, p, len(rs)))
    scored = [r for r in records if not r.get("infra")]
    summary["trials_with_guard_denial"] = sum(1 for r in scored if r.get("hook_denials"))
    print("\ntrials with any guard denial: %d/%d" % (summary["trials_with_guard_denial"], len(scored)))
    summary["score"] = round(100.0 * total_pass / total, 1) if total else None
    summary["cost_usd"] = round(sum(r.get("cost_usd") or 0 for r in records), 2)
    print("\nSCORE %s%% (%d/%d) ref=%s model=%s list-price=$%s out=%s" % (
        summary["score"], total_pass, total, summary["ref"], summary["model"], summary["cost_usd"], outdir))
    with open(os.path.join(outdir, "summary.json"), "w") as fh:
        json.dump(summary, fh, indent=1)
    return 0


if __name__ == "__main__":
    sys.exit(main())
