"""Behavioral checks with disposable, foreground-only helper process groups."""

import os
from pathlib import Path
import signal
import subprocess
import sys
import tempfile
import time
import unittest

SCRIPT = Path(__file__).resolve().parents[1] / "hygiene_supervisor.py"
sys.path.insert(0, str(SCRIPT.parent))
import hygiene_supervisor as supervisor  # noqa: E402


def helper(program, *args):
    return [sys.executable, "-IBS", "-c", program, *args]


def live(pid):
    try:
        return Path(f"/proc/{pid}/stat").read_bytes().rsplit(b") ", 1)[1][:1] != b"Z"
    except FileNotFoundError:
        return False


@unittest.skipUnless(sys.platform.startswith("linux"), "Linux timer")
class SupervisorTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.pid = Path(tmp.name) / "pid"

    def test_binary_and_exit(self):
        result = supervisor.run(
            helper("""
import os
os.write(2, b"x" * 180000)
os.write(1, b"\\0\\xff" * 90000)
raise SystemExit(7)
""")
        )
        self.assertEqual(result.returncode, 7)
        self.assertEqual(result.stdout, b"\0\xff" * 90000)
        self.assertEqual(result.stderr, b"x" * 180000)

    def test_capture_limit(self):
        # One budget across both streams. Exact fit succeeds.
        limit = 4 * 1024 * 1024
        for out, err in ((limit, 0), (limit + 1, 0), (0, limit + 1), (limit // 2, limit // 2 + 1)):
            with self.subTest(out=out, err=err):
                result = supervisor.run(
                    helper(f"import os; os.write(1,b'a'*{out}); os.write(2,b'b'*{err})")
                )
                if out + err == limit:
                    self.assertEqual(result.returncode, 0)
                    self.assertEqual(len(result.stdout), limit)
                else:
                    self.assertEqual(result.returncode, 1)
                    self.assertEqual(len(result.stdout), 0)
                    self.assertTrue(b"limit" in result.stderr and len(result.stderr) < 100)

    def test_overflow_cleans_foreground_group(self):
        program = """import os, signal, sys, time
signal.signal(signal.SIGTERM, signal.SIG_IGN)
if os.fork():
    raise SystemExit(int(sys.argv[2]))
with open(sys.argv[1], "w") as f:
    f.write(str(os.getpid()))
os.write(1,b"complete")
os.write(2,b"x"*5000000)
time.sleep(6)
"""
        for code in (0, 74, 120):
            with self.subTest(code=code):
                result = supervisor.run(helper(program, self.pid, str(code)), timeout=3)
                self.assertEqual(result.returncode, code or 1)
                self.assertEqual(result.stdout, b"")
                self.assertIn(b"limit", result.stderr)
                self.assertFalse(live(int(self.pid.read_text())))

    def test_unavailable(self):
        result = supervisor.run([self.pid])
        self.assertEqual(result.returncode, 1)
        self.assertEqual(result.stdout, b"")
        self.assertTrue(result.stderr)

    def test_incomplete_success(self):
        for command in (
            "os.close(1); os.close(2); time.sleep(5)",
            "while True: os.write(1,b'.'*500); time.sleep(0.001)",
        ):
            with self.subTest(command=command):
                result = supervisor.run(
                    helper("import os,time\nos.write(1,b'complete')\n" + command), timeout=0.15
                )
                self.assertEqual(result.returncode, 1)
                self.assertEqual(result.stdout, b"")
                self.assertIn(b"timeout", result.stderr)

    def test_grandchild_and_priority(self):
        # The direct child exits. Its descendant can keep a pipe open or
        # close both descriptors. Neither case authorizes a partial report.
        for code, close in ((0, False), (0, True), (74, False), (120, False)):
            with self.subTest(code=code, close=close):
                self.pid.unlink(missing_ok=True)
                start = time.monotonic()
                result = supervisor.run(
                    helper(
                        """
import os, signal, sys, time
signal.signal(signal.SIGTERM, signal.SIG_IGN)
os.write(1, b"success")
if os.fork():
    raise SystemExit(int(sys.argv[2]))
if sys.argv[3] == "True":
    os.close(1)
    os.close(2)
with open(sys.argv[1], "w") as sink:
    sink.write(str(os.getpid()))
time.sleep(8)
""",
                        self.pid,
                        str(code),
                        str(close),
                    ),
                    timeout=0.3,
                )
                self.assertLess(time.monotonic() - start, 4)
                self.assertFalse(live(int(self.pid.read_text())))
                self.assertEqual(result.returncode, code or 1)
                self.assertEqual(result.stdout, b"")

    def test_foreground_member_missing_from_process_snapshot(self):
        # The leader exits, leaving a quiet child that did not exist at
        # snapshot time. The group must be absent before publication.
        done = self.pid.with_name("finished")
        program = """import os, sys, time
os.write(1, b"ready")
if os.fork():
    raise SystemExit(0)
os.close(1)
os.close(2)
time.sleep(1)
with open(sys.argv[1], "w") as dest:
    dest.write("done")
"""
        original = os.listdir
        try:
            os.listdir = lambda path: [] if path == "/proc" else original(path)
            with self.assertRaises(SystemExit) as failed:
                supervisor.run(helper(program, done), timeout=3)
            self.assertEqual(failed.exception.code, 74)
        finally:
            os.listdir = original
            deadline = time.monotonic() + 3
            while not done.exists() and time.monotonic() < deadline:
                time.sleep(0.02)
            self.assertTrue(done.exists())

    def test_detached_writer_prevents_continuation(self):
        # A helper outside the foreground group is outside signal authority.
        # Let it finish by itself and require the publisher to stop.
        done = self.pid.with_name("finished")
        child = """import os, sys, time
if os.fork():
    raise SystemExit(0)
os.setsid()
time.sleep(1)
with open(sys.argv[1], "w") as dest:
    dest.write("complete")
"""
        try:
            with self.assertRaises(SystemExit) as failed:
                supervisor.run(helper(child, done), timeout=0.35)
            self.assertEqual(failed.exception.code, 74)
        finally:
            deadline = time.monotonic() + 3
            while not done.exists() and time.monotonic() < deadline:
                time.sleep(0.02)
            self.assertTrue(done.exists())

    def test_cancel_reaps_owned_group_only(self):
        sleeper = """import os, signal, sys, time
signal.signal(signal.SIGTERM, signal.SIG_IGN)
with open(sys.argv[1], "w") as sink:
    sink.write(str(os.getpid()))
time.sleep(8)
"""
        bystander = subprocess.Popen(helper("import time; time.sleep(8)"), start_new_session=True)
        try:
            proc = subprocess.Popen([sys.executable, "-IBS", SCRIPT, *helper(sleeper, self.pid)])
            try:
                deadline = time.monotonic() + 3
                while not self.pid.exists() and time.monotonic() < deadline:
                    time.sleep(0.02)
                self.assertTrue(self.pid.exists())
                proc.terminate()
                self.assertEqual(proc.wait(timeout=3), 74)
                self.assertFalse(live(int(self.pid.read_text())))
                self.assertIsNone(bystander.poll())
            finally:
                proc.kill()
                proc.wait(timeout=2)
        finally:
            bystander.kill()
            bystander.wait(timeout=2)

    def test_cancel_during_grace(self):
        sleeper = """import os, signal, sys, time
def ready(*_):
    with open(sys.argv[1], "w") as sink:
        sink.write(str(os.getpid()))
signal.signal(signal.SIGTERM, ready)
time.sleep(8)
"""
        proc = subprocess.Popen(
            helper(
                """import sys
sys.path.insert(0,sys.argv[1])
import hygiene_supervisor
hygiene_supervisor.run(sys.argv[2:], timeout=0.4)
""",
                SCRIPT.parent,
                *helper(sleeper, self.pid),
            )
        )
        try:
            deadline = time.monotonic() + 3
            while not self.pid.exists() and time.monotonic() < deadline:
                time.sleep(0.01)
            self.assertTrue(self.pid.exists())
            proc.terminate()
            self.assertEqual(proc.wait(timeout=3), 74)
            self.assertFalse(live(int(self.pid.read_text())))
        finally:
            proc.kill()
            proc.wait(timeout=2)

    def test_streamed_launch_failure(self):
        for executable in (self.pid, self.pid.parent):
            with self.subTest(executable=executable):
                result = subprocess.run(
                    [sys.executable, "-IBS", SCRIPT, executable], capture_output=True, timeout=4
                )
                self.assertEqual(result.returncode, 126)
                self.assertIn(b"cannot launch", result.stderr)

    def test_streamed_timeout_discards_audit_completion(self):
        # An audit may acknowledge completion on TERM or leave a descendant
        # running after it exits. Neither grants another scan past the deadline.
        for code, child in ((40, False), (41, True), (74, True), (120, False)):
            with self.subTest(code=code, child=child):
                result = supervisor.run(
                    helper(f"""import os, signal, time
signal.signal(signal.SIGTERM, lambda *_: os._exit({code}))
if {child} and os.fork():
    os._exit({code})
time.sleep(8)
"""),
                    timeout=0.3,
                    _stream=True,
                )
                self.assertEqual(result.returncode, code if code in (74, 120) else 124)
                self.assertIn(b"timeout", result.stderr)

    def test_cli_diagnostic_failure(self):
        with open("/dev/full", "wb") as full:
            result = subprocess.run(
                [sys.executable, "-IBS", SCRIPT, self.pid], stderr=full, timeout=4
            )
        self.assertEqual(result.returncode, 74)

    def test_cli_inherited_descriptors(self):
        with tempfile.TemporaryFile() as output:
            result = subprocess.run(
                [
                    sys.executable,
                    "-IBS",
                    SCRIPT,
                    *helper("""
import os, stat
assert stat.S_ISREG(os.fstat(1).st_mode)
os.write(1, b"log")
os.write(2, b"detail")
"""),
                ],
                stdout=output,
                stderr=output,
                timeout=4,
            )
            output.seek(0)
            self.assertEqual((result.returncode, output.read()), (0, b"logdetail"))

    def test_no_ownership_when_sigchld_ignored(self):
        old = signal.signal(signal.SIGCHLD, signal.SIG_IGN)
        try:
            with self.assertRaises(SystemExit) as exc:
                supervisor.run(helper("import sys; open(sys.argv[1], 'w').close()", self.pid))
            self.assertEqual(exc.exception.code, 74)
            self.assertFalse(self.pid.exists())
        finally:
            signal.signal(signal.SIGCHLD, old)


if __name__ == "__main__":
    unittest.main()
