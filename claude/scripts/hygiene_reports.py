"""Generate and publish one scheduled hygiene report from trusted local tools."""

from contextlib import contextmanager
from datetime import datetime, timezone
import json
import os
import stat
import sys

# Isolated Python omits the script directory. Import only from this installation.
sys.path.append(os.path.dirname(os.path.realpath(__file__)))
from hygiene_supervisor import run  # noqa: E402


def publish(directory, name, data):
    parent = os.open(directory, os.O_RDONLY | os.O_DIRECTORY)
    try:
        try:
            prior = os.stat(name, dir_fd=parent, follow_symlinks=False)
        except FileNotFoundError:
            pass
        else:
            if (
                not stat.S_ISREG(prior.st_mode)
                or prior.st_nlink != 1
                or prior.st_uid != os.geteuid()
            ):
                sys.exit("Unexpected report destination")
        tmp = name + ".tmp"
        fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600, dir_fd=parent)
        with os.fdopen(fd, "wb", buffering=0) as stream:
            if stream.write(data) != len(data):
                sys.exit("Incomplete report")
            os.fsync(fd)
            opened = os.fstat(fd)
        if opened.st_nlink != 1 or not os.path.samestat(
            opened, os.stat(tmp, dir_fd=parent, follow_symlinks=False)
        ):
            sys.exit("Report temporary file changed")
        os.replace(tmp, name, src_dir_fd=parent, dst_dir_fd=parent)
    finally:
        os.close(parent)


def generate(argv):
    result = run(argv)
    if result.stderr and os.write(2, result.stderr) != len(result.stderr):
        sys.exit(74)
    if result.returncode in (74, 120):
        sys.exit(74)
    if result.returncode:
        print("unavailable")
        sys.exit(0)
    return result.stdout


def decode(data):
    fields = data.split(b"\0")
    size, remainder = divmod(len(fields) - 10, 3)
    total = str(size).encode()
    if size < 0 or remainder or fields[:3] != [b"gh-bootstrap", b"1", total]:
        raise ValueError("invalid report header or length")
    groups = {state: [] for state in (b"clean", b"drift", b"skipped", b"error")}
    for index in range(3, 3 + 3 * size, 3):
        state, name, count = fields[index : index + 3]
        if state not in groups or not name:
            raise ValueError("invalid repository record")
        if state == b"drift":
            if len(count) != 1 or not b"1" <= count <= b"8":
                raise ValueError("invalid drift count")
        elif count != b"0":
            raise ValueError("unexpected drift count")
        groups[state].append(name.decode("utf-8", "replace"))
    counts = [str(len(group)).encode() for group in groups.values()]
    if fields[-7:] != [b"end", total, *counts, b""] or groups[b"error"]:
        raise ValueError("inconsistent or failed report")
    return groups[b"drift"], groups[b"skipped"]


def settings(path, root, producer):
    payload = generate([producer, "--check", "--all", root, "--records"])
    try:
        repos, skipped = decode(payload)
    except ValueError:
        print("unavailable")
        return
    # These are display names. Decode only after verifying the complete report.
    checked_at = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    report = dict(
        checked_at=checked_at,
        dev_dir=os.fsencode(root).decode("utf-8", "replace"),
        drift_count=len(repos),
        drifted_repos=repos,
        skipped_count=len(skipped),
        skipped_repos=skipped,
    )
    data = (json.dumps(report) + "\n").encode("ascii")
    publish(os.path.dirname(path), os.path.basename(path), data)
    print("written")


def display(value):
    # One projection for path identity checks and the published JSON.
    return "".join("\ufffd" if 0xD800 <= ord(c) <= 0xDFFF else c for c in value)


def reject_constant(value):
    raise ValueError("invalid JSON number in worktree report")


def unique(pairs):
    result = dict(pairs)
    if len(result) != len(pairs) or any(display(key) != key for key in result):
        raise ValueError("duplicate or undecodable field name")
    return result


def require(condition):
    if not condition:
        raise ValueError("inconsistent worktree report")


def count(report, key, expected):
    require(type(report[key]) is int and report[key] == expected)


def absolute(path):
    # Git worktree paths are absolute and can include literal whitespace.
    return (
        isinstance(path, str)
        and "\0" not in path
        and os.path.isabs(path)
        and not path.startswith("//")
        and os.fsdecode(os.fsencode(path)) == path
        and os.path.normpath(path) == path
    )


def record_path(paths, path):
    # Repeated observations may share a label only for the same raw path.
    require(absolute(path))
    require(paths.setdefault(display(path), path) == path)


def object_id(value):
    return (
        isinstance(value, str)
        and len(value) in (40, 64)
        and all(c in "0123456789abcdef" for c in value)
    )


def positive_pr(value):
    return type(value) is int and value > 0


def inventory(report):
    items = report["worktrees"]
    require(isinstance(items, list))
    paths = {}
    checkouts = {}
    for item in items:
        path = item["path"]
        record_path(paths, path)
        require(isinstance(item["reason"], str))
        disposition, head, owner = item["disposition"], item["head"], item["owner"]
        require(disposition in ("primary", "released", "retained"))
        # Repositories can share stale registrations, but a release must
        # identify one unambiguous checkout in this report.
        if path in checkouts:
            require("released" not in (checkouts[path], disposition))
        checkouts[path] = disposition
        # A retained checkout may still have a release marker for an older HEAD.
        require(head is None or object_id(head))
        if owner is None:
            require("pr" not in item)
        else:
            require(disposition != "primary" and isinstance(owner, str) and owner.strip())
            require("\0" not in owner and positive_pr(item["pr"]))
        if disposition == "released":
            require(owner is not None and head and head.strip("0"))
    count(report, "released", sum(item["disposition"] == "released" for item in items))
    count(report, "retained", sum(item["disposition"] == "retained" for item in items))


@contextmanager
def directory_fd(name, parent=None):
    fd = os.open(name, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=parent)
    try:
        yield fd
    finally:
        os.close(fd)


def verify_archive(archive, root, scanned, expirable):
    # Private state is stable during the timer. Verify physical evidence
    # only for expiry claims. The original checkout can be long gone.
    state, name = os.path.split(archive)
    with directory_fd(state) as parent:
        try:
            info = os.stat(name, dir_fd=parent, follow_symlinks=False)
        except FileNotFoundError:
            require(not scanned)  # Only unmatched registrations can remain.
            return
        require(info.st_uid == os.getuid() and not info.st_mode & 0o077)
        with directory_fd(name, parent) as base:
            require(os.path.samestat(os.fstat(base), os.stat(root, follow_symlinks=False)))
            for folder in expirable:
                with directory_fd(os.path.basename(folder), base) as child:
                    record = os.stat("recovery.json", dir_fd=child, follow_symlinks=False)
                    require(stat.S_ISREG(record.st_mode) and record.st_uid == os.getuid())
                    with directory_fd("worktree", child) as checkout:
                        gitfile = os.stat(".git", dir_fd=checkout, follow_symlinks=False)
                        require(stat.S_ISREG(gitfile.st_mode))


def expiry(report, args):
    items = report["entries"]
    require(isinstance(items, list) and report["applied"] is False)
    archive, window = args[4], args[6]
    root = os.path.join(os.path.realpath(os.path.dirname(archive)), os.path.basename(archive))
    require(report["archive_dir"] == root)
    require(window.endswith("d") and window[:-1].isascii() and window[:-1].isdigit())
    count(report, "older_than_days", int(window[:-1]))
    paths = {display(root): root}
    scanned = set()
    expirable = []
    ages = []
    live = 0
    for item in items:
        folder = item["archive"]
        record_path(paths, folder)
        require(isinstance(item["reason"], str))
        # Unmatched registrations name the checkout's parent, possibly the
        # archive root or a nested directory. Every scanned entry is a direct child.
        if item["kind"] == "orphan-registration":
            require(os.path.commonpath([root, folder]) == root)
            require(item["path"] is None)
        else:
            require(folder != root and os.path.dirname(folder) == root)
            require(folder not in scanned)
            scanned.add(folder)
        require(
            item["kind"]
            in (
                "quarantine",
                "interrupted-expiry",
                "orphan-directory",
                "orphan-registration",
                "recovery-files",
            )
        )
        if item["path"] is None:
            require(item["pr"] is None and item["age_days"] is None)
        else:
            record_path(paths, item["path"])
            require(positive_pr(item["pr"]))
        require(item["age_days"] is None or type(item["age_days"]) is int)
        require(item["disposition"] in ("kept", "expirable", "retained"))
        if item["disposition"] == "expirable":
            require(item["kind"] == "quarantine" and item["path"] is not None)
            expirable.append(folder)
            require(item["age_days"] is not None and item["age_days"] >= report["older_than_days"])
        require((item["kind"] == "recovery-files") == (item["disposition"] == "kept"))
        if item["disposition"] != "kept":
            live += 1
            if item["age_days"] is not None:
                ages.append(item["age_days"])
    count(report, "retired", live)
    count(report, "kept", len(items) - live)
    count(report, "expired", 0)
    count(report, "expirable", len(expirable))
    verify_archive(archive, root, scanned, expirable)
    if ages:
        count(report, "oldest_days", max(ages))
    else:
        require(report["oldest_days"] is None)
    count(report, "retained", sum(item["disposition"] == "retained" for item in items))


def worktrees(directory, name, helper, *args):
    payload = generate([sys.executable, "-IBS", helper, *args])

    report = json.loads(
        payload.decode("utf-8"), parse_constant=reject_constant, object_pairs_hook=unique
    )
    require(isinstance(report, dict) and isinstance(report["errors"], list))
    for error in report["errors"]:
        require(isinstance(error["repo"], str) and isinstance(error["reason"], str))

    if args[0] == "inventory":
        inventory(report)
    else:
        require(args[4] == os.path.join(directory, "worktree-archive"))
        expiry(report, args)

    # Even partial discovery can change the classification of an archive.
    # A well-formed but incomplete report cannot supersede the prior snapshot.
    if report["errors"]:
        print("unavailable")
        return
    text = json.dumps(report, ensure_ascii=False, allow_nan=False)
    publish(directory, name, (display(text) + "\n").encode())
    print("written")


if __name__ == "__main__":
    if len(sys.argv) == 4:
        settings(*sys.argv[1:])
    else:
        worktrees(*sys.argv[1:])
