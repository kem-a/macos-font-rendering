#!/usr/bin/env python3
# Run a command on a pseudo-terminal and answer its prompts.
# usage: pty_drive.py ANSWERS CMD...   ANSWERS: comma-separated; EOF sends Ctrl-D.
import os, pty, re, select, sys

answers = sys.argv[1].split(",") if sys.argv[1] else []
prompt = re.compile(rb"(\[y/N\] |\(number or ID\)\? )$")
pid, fd = pty.fork()
if pid == 0:
    os.execvp(sys.argv[2], sys.argv[2:])
out, since = b"", b""
while True:
    r, _, _ = select.select([fd], [], [], 0.3)
    if fd in r:
        try:
            data = os.read(fd, 4096)
        except OSError:
            break
        if not data:
            break
        out += data
        since += data
        if answers and prompt.search(since):
            a = answers.pop(0)
            os.write(fd, b"\x04" if a == "EOF" else a.encode() + b"\n")
            since = b""
_, status = os.waitpid(pid, 0)
sys.stdout.write(out.decode("utf-8", "replace"))
sys.exit(os.waitstatus_to_exitcode(status))
