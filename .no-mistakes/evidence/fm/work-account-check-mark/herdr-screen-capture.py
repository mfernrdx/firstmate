#!/usr/bin/env python3
"""Attach a real herdr client on a sized pty, drain it, render the grid via pyte."""
import fcntl, os, pty, select, struct, sys, termios, time, html, signal
import pyte
session, out_base = sys.argv[1], sys.argv[2]
keys = sys.argv[3] if len(sys.argv) > 3 else ""
ROWS, COLS = 40, 150
master, slave = pty.openpty()
fcntl.ioctl(master, termios.TIOCSWINSZ, struct.pack("HHHH", ROWS, COLS, 0, 0))
fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", ROWS, COLS, 0, 0))
env = {k: v for k, v in os.environ.items() if not k.startswith("HERDR_")}
env["TERM"] = "xterm-256color"
pid = os.fork()
if pid == 0:
    os.setsid(); os.close(master)
    fcntl.ioctl(slave, termios.TIOCSCTTY, 0)
    for fd in (0, 1, 2): os.dup2(slave, fd)
    os.execvpe("herdr", ["herdr", "--session", session], env)
os.close(slave)
class S(pyte.Screen):
    def report_device_status(self, *a, **k): pass
    def select_graphic_rendition(self, *a, **k):
        k.pop('private', None); return super().select_graphic_rendition(*a)
    def set_mode(self, *a, **k): return super().set_mode(*a, **k)
screen = S(COLS, ROWS); stream = pyte.ByteStream(screen)
def drain(sec):
    end = time.time() + sec
    while time.time() < end:
        r, _, _ = select.select([master], [], [], 0.1)
        if r:
            try: data = os.read(master, 65536)
            except OSError: return
            if not data: return
            stream.feed(data)
drain(4)
if keys:
    os.write(master, keys.encode()); drain(2)
lines = [screen.display[i].rstrip() for i in range(ROWS)]
open(out_base + ".txt", "w").write("\n".join(lines) + "\n")
body = html.escape("\n".join(lines))
open(out_base + ".html", "w").write(
  "<!doctype html><meta charset=utf-8><title>herdr %s</title>"
  "<body style='background:#111;color:#ddd;margin:0;padding:12px'>"
  "<pre style=\"font-family:'DejaVu Sans Mono',monospace;font-size:13px;line-height:1.25\">%s</pre>" % (html.escape(session), body))
os.kill(pid, signal.SIGTERM); time.sleep(0.5)
try: os.kill(pid, signal.SIGKILL)
except ProcessLookupError: pass
os.waitpid(pid, 0)
print("\n".join(lines))
