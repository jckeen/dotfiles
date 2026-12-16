"""Deadline for a trusted Linux timer helper and its foreground process group.

Run from the single-threaded timer with exclusive child ownership. Helpers must
not detach or create other process groups. No PID is signalled after reaping.
"""

import os
import select
import selectors
import signal
import subprocess
import sys
import time

_CAPTURE_LIMIT = 4 * 1024 * 1024
_SIGNALS = (signal.SIGINT, signal.SIGTERM, signal.SIGHUP, signal.SIGQUIT)


class CaptureOverflow(Exception):
    """Combined report and diagnostics exceed the timer budget."""


def _quiet(pid):
    # WNOWAIT leaves the leader's PID (and hence its group ID) reserved.
    # killpg(..., 0) alone also sees the zombie leader.
    if os.waitid(os.P_PID, pid, os.WEXITED | os.WNOHANG | os.WNOWAIT) is None:
        return False
    for entry in os.listdir("/proc"):
        if not entry.isdigit() or int(entry) == pid:
            continue
        try:
            if os.getpgid(int(entry)) != pid:
                continue
            with open(f"/proc/{entry}/stat", "rb") as source:
                state = source.read().rsplit(b") ", 1)[1].split()[0]
            if state != b"Z":
                return False
        except (FileNotFoundError, ProcessLookupError):
            continue
    return True


def _stop(pid):
    for signum, grace in ((signal.SIGTERM, 0.25), (signal.SIGKILL, 1.0)):
        # Refuse to signal if the child was already reaped (ECHILD).
        os.waitid(os.P_PID, pid, os.WEXITED | os.WNOHANG | os.WNOWAIT)
        try:
            os.killpg(pid, signum)
        except ProcessLookupError:
            pass
        deadline = time.monotonic() + grace
        while not _quiet(pid):
            if time.monotonic() >= deadline:
                break
            time.sleep(0.02)
        else:
            return
    raise SystemExit(74)


def _collect(child, deadline, cancelled):
    stdout, stderr = bytearray(), bytearray()
    with selectors.DefaultSelector() as poll:
        for pipe, output in ((child.stdout, stdout), (child.stderr, stderr)):
            if pipe is not None:
                os.set_blocking(pipe.fileno(), False)
                poll.register(pipe, selectors.EVENT_READ, output)
        while not cancelled():
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                break
            if not poll.get_map() and _quiet(child.pid):
                return bytes(stdout), bytes(stderr)
            for event, _ in poll.select(min(remaining, 0.05)):
                try:
                    chunk = os.read(event.fd, 65536)
                except BlockingIOError:
                    continue
                if chunk:
                    if len(stdout) + len(stderr) + len(chunk) > _CAPTURE_LIMIT:
                        raise CaptureOverflow
                    event.data.extend(chunk)
                else:
                    poll.unregister(event.fileobj)
    return None


def _confirm_absent(group):
    # A member can fork and exit during /proc enumeration. After reaping
    # the leader, probe only for existence. Never send a signal by reused
    # ID. Delayed zombie reaping or ID reuse may conservatively stop a run.
    until = time.monotonic() + 0.25
    while True:
        try:
            os.killpg(group, 0)
        except ProcessLookupError:
            return
        if time.monotonic() >= until:
            raise SystemExit(74)
        time.sleep(0.01)


def run(argv, timeout=180, *, _stream=False):
    """Return byte output. Timeout discards all payloads. Unsafe cleanup exits 74."""
    if signal.getsignal(signal.SIGCHLD) != signal.SIG_DFL:
        raise SystemExit(74)
    cancelled = False

    def cancel(*_):
        nonlocal cancelled
        cancelled = True

    previous = {sig: signal.signal(sig, cancel) for sig in _SIGNALS}
    try:
        deadline = time.monotonic() + timeout
        sink = None if _stream else subprocess.PIPE
        try:
            child = subprocess.Popen(
                argv, stdin=subprocess.DEVNULL, stdout=sink, stderr=sink, start_new_session=True
            )
        except (OSError, ValueError):
            return subprocess.CompletedProcess(
                argv, 126 if _stream else 1, b"", b"cannot launch hygiene helper\n"
            )

        output = None
        failure = b"hygiene helper timeout\n"
        try:
            output = _collect(child, deadline, lambda: cancelled)
        except CaptureOverflow:
            failure = b"hygiene helper exceeded capture limit\n"
        finally:
            # No Popen context manager: __exit__ waits without a deadline.
            try:
                if output is None:
                    _stop(child.pid)
                code = child.wait(timeout=1)
                _confirm_absent(child.pid)
                if time.monotonic() >= deadline:
                    output = None
                if output is None and not _stream:
                    # An escaped writer can outlive the group. Do not chase
                    # it by PID, drain unbounded output, or start another scan.
                    closed = select.poll()
                    for pipe in (child.stdout, child.stderr):
                        closed.register(pipe, select.POLLHUP)
                    if len([1 for _, flags in closed.poll(0) if flags & select.POLLHUP]) != 2:
                        raise SystemExit(74)
            finally:
                for pipe in (child.stdout, child.stderr):
                    if pipe is not None:
                        pipe.close()
    except (OSError, subprocess.TimeoutExpired) as exc:
        raise SystemExit(74) from exc
    finally:
        for sig, handler in previous.items():
            signal.signal(sig, handler)
        if cancelled:
            raise SystemExit(74)

    if output is None:
        # Never pass through an audit completion received during shutdown.
        # Output failures take priority even when the deadline elapsed.
        if code not in (74, 120):
            code = 124 if _stream else 1
        output = b"", failure
    return subprocess.CompletedProcess(argv, code, *output)


if __name__ == "__main__":
    if not sys.argv[1:]:
        sys.exit(74)
    result = run(sys.argv[1:], _stream=True)
    if result.stderr:
        try:
            if os.write(2, result.stderr) != len(result.stderr):
                sys.exit(74)
        except OSError:
            sys.exit(74)
    sys.exit(result.returncode)
