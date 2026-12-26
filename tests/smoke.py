"""Drive the installed Steel cog in an isolated real Helix terminal."""

import fcntl
import json
import os
from pathlib import Path
import pty
import select
import shutil
import struct
import sys
import tempfile
import termios
import time

import pyte


def snapshot():
    return {
        p: p.read_bytes() if not p.is_symlink() and p.is_file() else p.lstat().st_mtime_ns
        for p in Path(".").rglob("*")
    }


class Screen(pyte.Screen):
    def report_device_status(self, *args, **kwargs):
        pass  # Ignore private terminal capability probes.


def exercise(fd):
    screen = Screen(120, 32)
    stream = pyte.ByteStream(screen)

    def send(keys, expected="", row=None, absent=""):
        os.write(fd, keys.encode())
        deadline = time.monotonic() + 5
        while time.monotonic() < deadline:
            if select.select([fd], [], [], 0.10)[0]:
                stream.feed(os.read(fd, 65536))
                continue
            text = "\n".join(screen.display)
            if (expected in text and (not absent or absent not in text)
                    and (row is None or row in screen.display[screen.cursor.y])):
                return
        lines = [line.rstrip() for line in screen.display if line.strip()]
        raise AssertionError((keys, expected, row, absent, screen.cursor.y, lines))

    before = snapshot()
    send("", "SOURCE")
    send("iK\x1b", "KSOURCE")
    send(".", "KKSOURCE")
    send("uu", "SOURCE", absent="KSOURCE")
    send("iKEEP\x1b", "KEEPSOURCE")
    send(":tree\r", "*tree*", "▸ alpha/", "nested")
    assert screen.display[0].rstrip().endswith("Repo:    " + str(Path.cwd()))
    assert screen.display[1].strip() == "2"
    assert screen.cursor.y == 2
    send(":tree\r", ".dot", "alpha/")
    send("l", "▾ alpha/", "alpha/")
    send("l", row="nested/")
    send("\t", "needle one", "nested/")
    send("/needle\r", row="needle one")
    send("n", row="needle two")
    send("N", row="needle one")
    send("\r", "NESTED FILE", absent="*tree*")
    send("\x0f", "▾ nested/", "needle one")
    send(":buffer-close 'alpha/nested/needle one'\r", "▾ nested/", "needle one")
    send("h", row="nested/")
    send("h", "▸ nested/", "nested/", "needle")
    send("\r", "needle two", "nested/")
    send(".", "needle two", "nested/", ".dot")
    send(".", ".dot", "nested/")
    send("i.BAD\x1b", ".BAD")
    send("\r", "action cancelled", "nested/", ".BAD")
    send("gg\r", "*tree*", str(Path.cwd()))
    send("j\r", "*tree*")
    assert screen.cursor.y == 1
    send("q", "KEEPSOURCE", absent="*tree*")
    send(":tree-quit\r", "KEEPSOURCE")
    send("h", row="KEEPSOURCE")
    assert screen.cursor.x == screen.display[screen.cursor.y].index("KEEPSOURCE") + 3
    send(" o", "needle two", "alpha/")
    assert snapshot() == before

    send("/empty\r", row="empty/")
    send("l", "(empty)", "empty/")
    send("j\r", row="(empty)")
    send("/denied\r", row="denied/")
    send("l", "(unavailable)", "denied/")
    Path("denied").chmod(0o700)
    send("r", "recovered", "denied/")
    send("/swap\r", row="swap/")
    Path("swap").rmdir()
    Path("swap").symlink_to("alpha")
    send("l", "changed type", "swap/")
    send("r", "swap @", "swap @")
    send("/needle two\r", row="needle two")
    Path("alpha/nested/added").touch()
    send("r", "added", "needle two")
    Path("alpha/nested/needle two").unlink()
    send("\r", "vanished", "needle two")
    send("r", "added", "nested/", "needle two")
    send("/cycle\r", row="cycle @")
    send("\r", "only regular files", "cycle @")
    send("/pipe\r", row="pipe [special]")
    send("\r", "only regular files", "pipe")
    send("/-special\r", row="-special")
    before = snapshot()
    send("\r", "LITERAL FILE", absent="*tree*")
    send("\x0f", "*tree*", "-special")  # Native Ctrl-o
    send("\r", "LITERAL FILE")
    send(" o", "*tree*", "-special")
    send("q", "LITERAL FILE")
    send(":buffer-previous\r", "KEEPSOURCE")
    send(":tree\r", "*tree*")
    send(":buffer-close!\r", "KEEPSOURCE")
    send(":tree\r", "*tree*")
    send(":config-reload\r", "KEEPSOURCE", absent="Failed to load")
    send(" o", "*tree*")
    send("q", "KEEPSOURCE")
    assert snapshot() == before
    # Undo the one intentional source edit. A leaked dirty tree would block :qa.
    send("u", "SOURCE", absent="KEEPSOURCE")
    send(":tree\r", "*tree*")
    send(":buffer-close original\r", "*tree*")
    send("q", "LITERAL FILE", absent="*tree*")
    os.write(fd, b":qa\r")


def main(home, cog):
    env = {"HOME": str(home), "STEEL_HOME": str(home / "steel"), "TERM": "xterm-256color",
           "PATH": os.environ["PATH"], "LANG": "C.UTF-8"}
    for name in ("CONFIG", "CACHE", "STATE", "DATA"):
        env[f"XDG_{name}_HOME"] = str(home / name)
    (home / "steel/cogs").mkdir(parents=True)
    (home / "steel/cogs/tree").symlink_to(cog)
    config = home / "CONFIG/helix"
    config.mkdir(parents=True)
    (config / "config.toml").touch()
    (config / "init.scm").write_text(
        '(require "helix/keymaps.scm")\n(require "tree/tree.scm")\n'
        '(keymap (global) (normal (space (o ":tree"))))\n'
    )
    hx = shutil.which("hx")
    if len(sys.argv) == 3:
        hm = json.loads(Path(sys.argv[2]).read_text())
        assert hm["plugins"] == ["helix-file-watcher", "tree", "xit", "yank-flash-hx"]
        assert Path(hm["tree"]) == cog
        for name, path in hm["dependencies"].items():
            (home / "steel" / name).symlink_to(Path(path).resolve(strict=True))
        (config / "init.scm").write_text(hm["init"])
        hx = str(Path(hm["editor"]) / "bin/hx")
    work = home / "fixture"
    work.mkdir()
    os.chdir(work)
    Path("alpha/nested").mkdir(parents=True)
    Path("alpha/nested/needle one").write_text("NESTED FILE\n")
    Path("alpha/nested/needle two").touch()
    Path("original").write_text("SOURCE\n")
    Path(".dot").touch()
    Path("-special α ; :q! %sh{false} ' :12").write_text("LITERAL FILE\n")
    Path("empty").mkdir()
    Path("swap").mkdir()
    Path("denied").mkdir()
    Path("denied/recovered").touch()
    Path("denied").chmod(0)
    Path("cycle").symlink_to(".")
    os.mkfifo("pipe")
    pid, fd = pty.fork()
    if not pid:
        fcntl.ioctl(0, termios.TIOCSWINSZ, struct.pack("HHHH", 32, 120, 0, 0))
        os.execve(hx, [hx, "original"], env)
    try:
        exercise(fd)
        for _ in range(50):
            exited, status = os.waitpid(pid, os.WNOHANG)
            if exited:
                assert status == 0, status
                print("Steelix PTY checks passed")
                return
            time.sleep(0.05)
        raise AssertionError("Helix did not exit cleanly")
    finally:
        os.close(fd)


with tempfile.TemporaryDirectory() as tmp:
    main(Path(tmp), Path(sys.argv[1]).resolve())
