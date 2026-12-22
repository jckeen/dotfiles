"""Exercise the real wrapper test's setup failures without running a wrapper or Git."""

import os
from pathlib import Path
import select
import shutil
import signal
import subprocess
import sys
import tempfile

SOURCE = Path(__file__).resolve().parent
SUITE = "review-and-push"
REPORT = b"Fixture setup failed. These temporary directories may remain."
POINTS = (
    "ordinary",
    "alternate",
    "sibling-mkdir",
    "sibling-init",
    "newline-mkdir",
    "newline-init",
) + tuple(
    f"{phase}-{step}"
    for phase in ("plain", "services", "after-services", "sentinel", "after-sentinel")
    for step in ("bare", "seed", "remote")
)


def required_tool(name, path=None):
    executable = shutil.which(name, path=path)
    if not executable:
        raise RuntimeError(f"required fixture utility missing: {name}")
    # Multicall utilities select their command from the invocation basename.
    return str(Path(executable).absolute())


def make_probe(parent, bash):
    bin_dir = parent / "bin"
    if os.pathsep in str(bin_dir):
        raise RuntimeError(f"cannot isolate fixture PATH with separator in {str(bin_dir)!r}")

    scripts = parent / "checkout" / "claude" / "scripts"
    suite = scripts / "tests" / f"{SUITE}.test.sh"
    suite.parent.mkdir(parents=True)
    # The private checkout runs only the body of the existing suite. It has
    # neither this companion driver nor a Python executable to launch it.
    shutil.copyfile(SOURCE / suite.name, suite)
    for name in ("run-tests.sh", "checker-lib.sh"):
        shutil.copyfile(SOURCE.parent / name, scripts / name)

    bin_dir.mkdir()
    for name in (
        "basename",
        "cat",
        "chmod",
        "cut",
        "dirname",
        "env",
        "grep",
        "ln",
        "readlink",
        "rmdir",
        "sed",
        "sleep",
    ):
        (bin_dir / name).symlink_to(required_tool(name))
    (bin_dir / "bash").symlink_to(bash)
    shim = parent / "recorder"
    shutil.copyfile(SOURCE / "review-fixture-failures-shim.sh", shim)
    shim.chmod(0o700)
    substitutes = [bin_dir / name for name in ("git", "mkdir", "mktemp", "rm")]
    substitutes.append(scripts / f"{SUITE}.sh")
    for executable in substitutes:
        executable.symlink_to(shim)
    for executable in substitutes:
        if executable.resolve(strict=True) != shim or not os.access(executable, os.X_OK):
            raise RuntimeError(f"unsafe fixture substitute: {executable}")

    state = parent / "state"
    state.mkdir()
    for name, body in (
        ("count", "0\n"),
        ("ordinary", ""),
        ("lane", ""),
        ("extra", ""),
        ("phase", "plain\n"),
    ):
        (state / name).write_text(body)
    roots = parent / "fixtures"
    roots.mkdir()
    home = parent / "home"
    home.mkdir()
    return (
        scripts,
        suite,
        {
            "HOME": str(home),
            "TMPDIR": str(roots),
            "PATH": str(bin_dir),
            "LC_ALL": "C",
            "PROBE_ROOT": str(roots),
            "PROBE_STATE": str(state),
            "PROBE_MKDIR": required_tool("mkdir"),
            # Claude Code puts an rm wrapper first on PATH that runs the next rm on
            # PATH. Under the private PATH that is the recorder itself, so take rm
            # from the system's standard utility path instead.
            "PROBE_RM": required_tool("rm", path=os.confstr("CS_PATH")),
        },
    )


def require(condition, detail):
    if not condition:
        raise RuntimeError(detail)


def supervise_fixture(status_fd, command):
    # Keep the private session leader alive after the fixture exits. Its
    # unreaped PID reserves the group ID until after we signal descendants.
    # Unblock the signals deferred during launch before starting the fixture.
    signal.pthread_sigmask(signal.SIG_UNBLOCK, {signal.SIGINT, signal.SIGTERM})
    completed = subprocess.run(command, stdin=subprocess.DEVNULL, check=False)
    os.write(status_fd, f"{completed.returncode}\n".encode())
    sys.stdin.buffer.read(1)


def run_fixture(command, *, cwd, env, timeout):
    with tempfile.TemporaryFile(dir=cwd) as output:
        reader, writer = os.pipe()
        with os.fdopen(reader, "rb", buffering=0) as status:
            process = None
            # Defer interrupts until the new group's PID is available to clean up.
            previous = signal.pthread_sigmask(signal.SIG_BLOCK, {signal.SIGINT, signal.SIGTERM})
            try:
                try:
                    process = subprocess.Popen(
                        [
                            sys.executable,
                            "-IB",
                            __file__,
                            "--supervise",
                            str(writer),
                            *command,
                        ],
                        cwd=cwd,
                        env=env,
                        stdin=subprocess.PIPE,
                        stdout=output,
                        stderr=subprocess.STDOUT,
                        pass_fds=(writer,),
                        start_new_session=True,
                    )
                finally:
                    os.close(writer)
                    signal.pthread_sigmask(signal.SIG_SETMASK, previous)
                ready, _, _ = select.select([status], [], [], timeout)
                record = status.read(32) if ready else b""
            finally:
                if process is not None:
                    with process:
                        try:
                            os.killpg(process.pid, signal.SIGKILL)
                        except ProcessLookupError:
                            pass
        output.seek(0)
        captured = output.read()
    if not ready:
        raise subprocess.TimeoutExpired(command, timeout, output=captured)
    if not record.endswith(b"\n") or not record[:-1].removeprefix(b"-").isdigit():
        raise RuntimeError("fixture supervisor did not report a complete exit status")
    return subprocess.CompletedProcess(command, int(record), captured)


def probe_descendant_lifetime(bash, mode):
    with tempfile.TemporaryDirectory(prefix="review-fixture-lifetime-") as directory:
        lease = Path(directory) / "descendant"
        marker = Path(directory) / "ready"
        os.mkfifo(lease, 0o600)
        # The separate pipe stays open only while the descendant is alive.
        with os.fdopen(os.open(lease, os.O_RDONLY | os.O_NONBLOCK), "rb") as reader:
            command = [
                bash,
                "-c",
                'mode="$1"; lease="$2"; marker="$3"; sleep="$4"; caller="$5"; '
                '( exec 3>"$lease"; : > "$marker"; exec "$sleep" 10 >/dev/null 2>&1 ) & '
                'until [[ -e "$marker" ]]; do "$sleep" 0.01; done; '
                'case "$mode" in '
                'normal) printf "fixture complete\\n"; exit 7 ;; '
                'interrupt) kill -INT "$caller" ;; '
                'terminate) kill -TERM "$caller" ;; '
                "esac; wait",
                "probe",
                mode,
                str(lease),
                str(marker),
                required_tool("sleep"),
                str(os.getpid()),
            ]
            try:
                result = run_fixture(
                    command, cwd=directory, env={}, timeout=1 if mode == "timeout" else 5
                )
            except subprocess.TimeoutExpired:
                require(mode == "timeout", "unexpected fixture timeout")
            except KeyboardInterrupt:
                if mode != "interrupt":
                    raise
            except SystemExit as exc:
                if mode != "terminate" or exc.code != 128 + signal.SIGTERM:
                    raise
            else:
                require(
                    mode == "normal"
                    and result.returncode == 7
                    and result.stdout == b"fixture complete\n",
                    "fixture did not preserve the expected normal exit",
                )
            require(marker.is_file(), "descendant did not start")
            ready, _, _ = select.select([reader], [], [], 1)
            require(ready and reader.read(1) == b"", f"descendant survived fixture {mode}")


def probe(bash, point, closed_stderr=False, newline_parent=False):
    prefix = "review-fixture\n-" if newline_parent else "review-fixture-"
    with tempfile.TemporaryDirectory(prefix=prefix) as directory:
        parent = Path(directory).resolve(strict=True)
        scripts, suite, env = make_probe(parent, bash)
        sentinel = parent / "parent-sentinel"
        sentinel.write_bytes(b"sentinel\n")
        env["PROBE_POINT"] = point
        if closed_stderr:
            command = [bash, "-c", 'exec 2>&-; exec "$@"', "probe", bash, str(suite)]
        else:
            command = [bash, str(scripts / "run-tests.sh"), SUITE]
        try:
            result = run_fixture(command, cwd=parent, env=env, timeout=20)
        except subprocess.TimeoutExpired as exc:
            raise RuntimeError(f"{point}: fixture timed out after {exc.timeout}s") from exc
        state = Path(env["PROBE_STATE"])
        try:
            require(result.returncode == 1, f"exit {result.returncode}, expected 1")
            fault = state / "fault"
            require(fault.is_file(), "the requested injection did not run")
            records = fault.read_bytes().split(b"\0")
            require(
                records[0] == point.encode() and records[-1] == b"",
                f"wrong injection record: {records!r}",
            )
            late = state / "late"
            require(not late.exists(), f"operations continued after failure: {late}")
            require(sentinel.read_bytes() == b"sentinel\n", "parent sentinel changed")
            roots = Path(env["PROBE_ROOT"])
            for index in range(1, int((state / "count").read_text()) + 1):
                root = roots / f"fixture {index} [keep]"
                require(
                    (root / ".probe-sentinel").read_bytes() == os.fsencode(root) + b"\n",
                    f"fixture sentinel changed: {root}",
                )

            if not closed_stderr:
                paths = subprocess.check_output(
                    [os.fsencode(bash), b"-c", b'printf "  %q\\n" "$@"', b"paths", *records[1:-1]],
                    env=env,
                ).splitlines()
                marker = b"Injected fixture failure: " + point.encode()
                output = result.stdout.splitlines()
                suite_exit = f"── {SUITE} FAILED (exit 1) ──".encode()
                require(output.count(suite_exit) == 1, "runner did not report suite exit 1")
                headline = b"  | " + REPORT
                require(output.count(headline) == 1, "missing or duplicated setup diagnostic")
                start = output.index(headline)
                expected = [b"  | " + line for line in [marker, REPORT, *paths]]
                require(
                    output[start - 1 : start + len(paths) + 1] == expected
                    and not output[start + len(paths) + 1].startswith(b"  | "),
                    f"expected exact failure replay: {expected!r}",
                )
        except (OSError, RuntimeError, IndexError) as exc:
            raise RuntimeError(
                f"{point} (closed stderr={closed_stderr}): {exc}\n{os.fsdecode(result.stdout)}"
            ) from exc


def exit_on_termination(signum, _frame):
    raise SystemExit(128 + signum)


def main():
    signal.signal(signal.SIGINT, signal.default_int_handler)
    signal.signal(signal.SIGTERM, exit_on_termination)
    bash = str(Path(sys.argv[1]).resolve(strict=True))
    for mode in ("normal", "timeout", "interrupt", "terminate"):
        probe_descendant_lifetime(bash, mode)
    for point in POINTS:
        probe(bash, point, newline_parent=(point in {"services-remote", "sentinel-remote"}))
    probe(bash, "sentinel-remote", closed_stderr=True)
    print(f"ok   - {len(POINTS) + 1} isolated fixture setup failures and descendant cleanup")


if __name__ == "__main__":
    if sys.argv[1] == "--supervise":
        supervise_fixture(int(sys.argv[2]), sys.argv[3:])
    else:
        main()
