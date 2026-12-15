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
    "plain-bare",
    "plain-seed",
    "plain-remote",
    "extra-bare",
    "extra-seed",
    "extra-remote",
)


def required_tool(name):
    executable = shutil.which(name)
    if not executable:
        raise RuntimeError(f"required fixture utility missing: {name}")
    return str(Path(executable).resolve(strict=True))


def make_probe(parent, bash):
    scripts = parent / "checkout" / "claude" / "scripts"
    suite = scripts / "tests" / f"{SUITE}.test.sh"
    suite.parent.mkdir(parents=True)
    # The private checkout runs only the body of the existing suite. It has
    # neither this companion driver nor a Python executable to launch it.
    shutil.copyfile(SOURCE / suite.name, suite)
    for name in ("run-tests.sh", "checker-lib.sh"):
        shutil.copyfile(SOURCE.parent / name, scripts / name)

    bin_dir = parent / "bin"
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
    for name, body in (("count", "0\n"), ("ordinary", ""), ("lane", ""), ("extra", "")):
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
            "PROBE_RM": required_tool("rm"),
        },
    )


def require(condition, detail):
    if not condition:
        raise RuntimeError(detail)


def run_fixture(command, *, cwd, env, timeout):
    with subprocess.Popen(
        command,
        cwd=cwd,
        env=env,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        start_new_session=True,
    ) as process:
        try:
            output, _ = process.communicate(timeout=timeout)
        except subprocess.TimeoutExpired:
            # The runner, fixture and heartbeat belong to this private group.
            try:
                os.killpg(process.pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
            process.communicate()
            raise
        return subprocess.CompletedProcess(command, process.returncode, output)


def probe_timeout(bash):
    with tempfile.TemporaryDirectory(prefix="review-fixture-timeout-") as directory:
        lease = Path(directory) / "descendant"
        os.mkfifo(lease, 0o600)
        # This separate pipe stays open only while the descendant is alive.
        with os.fdopen(os.open(lease, os.O_RDONLY | os.O_NONBLOCK), "rb") as reader:
            command = [
                bash,
                "-c",
                '( exec 3>"$1"; echo "descendant ready"; exec "$2" 5 >/dev/null 2>&1 ) & wait',
                "probe",
                str(lease),
                required_tool("sleep"),
            ]
            try:
                run_fixture(command, cwd=directory, env={}, timeout=1)
            except subprocess.TimeoutExpired as exc:
                require(b"descendant ready" in (exc.output or b""), "descendant did not start")
                ready, _, _ = select.select([reader], [], [], 1)
                require(ready and reader.read(1) == b"", "descendant survived fixture timeout")
            else:
                raise RuntimeError("fixture timeout did not fire")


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


def main():
    bash = str(Path(sys.argv[1]).resolve(strict=True))
    probe_timeout(bash)
    for point in POINTS:
        probe(bash, point, newline_parent=(point == "extra-remote"))
    probe(bash, "extra-remote", closed_stderr=True)
    print(f"ok   - {len(POINTS) + 1} isolated fixture setup failures and timeout cleanup")


if __name__ == "__main__":
    main()
