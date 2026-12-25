#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Process-level exclusive file lock (fcntl.flock) and atomic file replacement helpers.

Ensures concurrent invocations of setup/install/refresh/restore never race on
Script.js, port allocation, or node snapshots, and prevents half-written files.
"""
from __future__ import annotations

import argparse
import errno
import fcntl
import os
import subprocess
import sys
import tempfile
import time
from pathlib import Path
from typing import Optional


class LockTimeoutError(RuntimeError):
    pass


class ToolkitLock:
    """OS-backed flock mutex stored in <toolkit_root>/state/.toolkit.lock.

    Automatically re-entrant within the same process if TOOLKIT_LOCK_HELD_PID matches os.getpid(),
    and automatically released by the kernel even if the holder crashes or receives SIGKILL.
    """

    def __init__(self, toolkit_root: Path, timeout: float = 15.0) -> None:
        self.toolkit_root = Path(toolkit_root).resolve()
        self.timeout = max(0.0, float(timeout))
        self.state_dir = self.toolkit_root / "state"
        self.lock_path = self.state_dir / ".toolkit.lock"
        self._fd: Optional[int] = None
        self._reentrant = False

    def acquire(self) -> "ToolkitLock":
        held_pid = os.environ.get("TOOLKIT_LOCK_HELD_PID", "")
        held_root = os.environ.get("TOOLKIT_LOCK_HELD_ROOT", "")
        if held_pid.isdigit() and held_root:
            try:
                if Path(held_root).resolve() == self.toolkit_root:
                    os.kill(int(held_pid), 0)
                    self._reentrant = True
                    return self
            except OSError:
                pass

        self.state_dir.mkdir(parents=True, exist_ok=True)
        try:
            self.state_dir.chmod(0o700)
        except OSError:
            pass

        fd = os.open(str(self.lock_path), os.O_CREAT | os.O_RDWR, 0o600)
        deadline = time.monotonic() + self.timeout
        while True:
            try:
                fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
                break
            except OSError as exc:
                if exc.errno not in (errno.EACCES, errno.EAGAIN):
                    os.close(fd)
                    raise
                if time.monotonic() >= deadline:
                    holder = ""
                    try:
                        os.lseek(fd, 0, os.SEEK_SET)
                        holder = os.read(fd, 256).decode("utf-8", errors="replace").strip()
                    except OSError:
                        pass
                    os.close(fd)
                    detail = f" ({holder})" if holder else ""
                    raise LockTimeoutError(
                        f"Another toolkit operation is currently running{detail}. Wait for it to finish and retry."
                    )
                time.sleep(0.08)

        self._fd = fd
        try:
            os.ftruncate(fd, 0)
            os.lseek(fd, 0, os.SEEK_SET)
            stamp = time.strftime("%Y-%m-%dT%H:%M:%S%z")
            os.write(fd, f"pid={os.getpid()} acquired={stamp}\n".encode("utf-8"))
        except OSError:
            pass
        return self

    def release(self) -> None:
        if self._reentrant:
            self._reentrant = False
            return
        if self._fd is not None:
            fd = self._fd
            self._fd = None
            try:
                fcntl.flock(fd, fcntl.LOCK_UN)
            except OSError:
                pass
            try:
                os.close(fd)
            except OSError:
                pass

    def __enter__(self) -> "ToolkitLock":
        return self.acquire()

    def __exit__(self, exc_type, exc, tb) -> None:
        self.release()


def atomic_write_text(path: Path, content: str, mode: Optional[int] = None) -> None:
    """Write text to a sibling temporary file, fsync, set mode, and os.replace atomically."""
    target = Path(path)
    target.parent.mkdir(parents=True, exist_ok=True)
    preserved_mode = mode
    if preserved_mode is None and target.exists():
        try:
            preserved_mode = target.stat().st_mode & 0o777
        except OSError:
            preserved_mode = None

    fd, tmp_name = tempfile.mkstemp(prefix=f".{target.name}.tmp-", dir=str(target.parent))
    tmp_path = Path(tmp_name)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as fh:
            fh.write(content)
            fh.flush()
            os.fsync(fh.fileno())
        if preserved_mode is not None:
            try:
                os.chmod(tmp_path, preserved_mode)
            except OSError:
                pass
        os.replace(str(tmp_path), str(target))
    except Exception:
        try:
            tmp_path.unlink(missing_ok=True)
        except OSError:
            pass
        raise


def main(argv: Optional[list[str]] = None) -> int:
    ap = argparse.ArgumentParser(description="Run a command under the toolkit exclusive flock mutex")
    ap.add_argument("--toolkit-root", required=True)
    ap.add_argument("--timeout", type=float, default=15.0)
    ap.add_argument("cmd", nargs=argparse.REMAINDER)
    args = ap.parse_args(argv)
    cmd = list(args.cmd)
    if cmd and cmd[0] == "--":
        cmd = cmd[1:]
    if not cmd:
        print("Error: file_lock.py requires a command after --", file=sys.stderr)
        return 2
    root = Path(args.toolkit_root).resolve()
    try:
        with ToolkitLock(root, timeout=args.timeout):
            env = dict(os.environ)
            env["TOOLKIT_LOCK_HELD_PID"] = str(os.getpid())
            env["TOOLKIT_LOCK_HELD_ROOT"] = str(root)
            env["TOOLKIT_LOCK_WRAPPED"] = "1"
            proc = subprocess.run(cmd, env=env)
            return proc.returncode
    except LockTimeoutError as exc:
        print(f"Error: {exc}", file=sys.stderr)
        return 75


if __name__ == "__main__":
    sys.exit(main())
