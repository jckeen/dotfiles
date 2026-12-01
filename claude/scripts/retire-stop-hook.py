#!/usr/bin/env python3
"""Remove one asynchronous Stop hook from a checkout's local Claude settings.

Usage:
  retire-stop-hook.py --checkout DIR                       preview
  retire-stop-hook.py --checkout DIR --apply --expect-sha256 HEX
  retire-stop-hook.py --rollback RECORD

--command replaces the handler to look for (exact text). Preview prints the
SHA-256 that --apply must be given, so an edit made in between is refused. The
record of an apply (original bytes, removed handlers) is private and lives under
$XDG_STATE_HOME/dotfiles/settings-edits. Rolling back re-arms the hook.

Exit status: 0 done or nothing to do, 1 refused, 2 usage.
Self-test: claude/scripts/tests/retire-stop-hook.test.py
"""

import argparse
import contextlib
import ctypes
from dataclasses import dataclass, replace
from decimal import Decimal
import errno
import fcntl
import hashlib
import json
import math
import os
from pathlib import Path
import re
import shlex
import stat
import sys
import tempfile

DEFAULT_COMMAND = "cd $CLAUDE_PROJECT_DIR && npm test 2>&1 | tail -20"
AT_FDCWD = -100
RENAME_EXCHANGE = 2


class Refused(Exception):
    """The edit cannot be made safely; the message says why."""


# ── Pure core ──────────────────────────────────────────────────────


def _unique(pairs):
    found = {}
    for key, value in pairs:
        if key in found:
            raise Refused(f"duplicate key {key!r}: rewriting the file would drop one of them")
        found[key] = value
    return found


def _no_constant(name):
    raise Refused(f"{name} is not JSON")


def _exact_float(text):
    value = float(text)
    if not math.isfinite(value) or Decimal(text) != Decimal(repr(value)):
        raise Refused(f"the number {text} would change if the file were rewritten")
    return value


def _exact_int(text):
    value = int(text)
    if str(value) != text:
        raise Refused(f"the number {text} would change if the file were rewritten")
    return value


def identity(value):
    """JSON text to compare by: Python's == holds true, 1 and 1.0 to be the same."""
    return json.dumps(value, sort_keys=True)


def parse(raw):
    """The settings document, or Refused for anything but the expected shape."""
    try:
        doc = json.loads(
            raw.decode("utf-8"),
            object_pairs_hook=_unique,
            parse_constant=_no_constant,
            parse_float=_exact_float,
            parse_int=_exact_int,
        )
    except (ValueError, ArithmeticError, RecursionError) as error:
        raise Refused(f"malformed JSON: {error}") from error
    if not isinstance(doc, dict):
        raise Refused("the settings are not a JSON object")
    hooks = doc.get("hooks", {})
    if not isinstance(hooks, dict):
        raise Refused("hooks is not an object")
    groups = hooks.get("Stop", [])
    if not isinstance(groups, list):
        raise Refused("hooks.Stop is not an array")
    for group in groups:
        if not isinstance(group, dict) or not isinstance(group.get("hooks"), list):
            raise Refused("a hooks.Stop entry is not an object with a hooks array")
    return doc


def render(doc, like):
    """Serialise with the indentation and final newline of the original bytes."""
    text = like.decode("utf-8")
    indent = re.search(r"\n([ \t]+)\S", text)
    body = json.dumps(doc, indent=indent.group(1) if indent else None, ensure_ascii=False)
    try:
        raw = (body + ("\n" if text.endswith("\n") else "")).encode("utf-8")
    except UnicodeEncodeError as error:
        raise Refused(f"a string cannot be written back as UTF-8: {error.reason}") from error
    if identity(parse(raw)) != identity(doc):
        raise Refused("the settings would change if the file were rewritten")
    return raw


def matches(handler, command):
    return (
        isinstance(handler, dict)
        and handler.get("type") == "command"
        and handler.get("command") == command
        and handler.get("async") is True
    )


def remove(doc, command):
    """Drop matching handlers in place; return what is needed to put them back."""
    groups = doc.get("hooks", {}).get("Stop", [])
    removed = []
    kept = []
    for group_index, group in enumerate(groups):
        found = [(i, h) for i, h in enumerate(group["hooks"]) if matches(h, command)]
        rest = [h for h in group["hooks"] if not matches(h, command)]
        shell = {key: value for key, value in group.items() if key != "hooks"}
        removed += [
            {"group": group_index, "index": i, "shell": shell, "dropped": not rest, "handler": h}
            for i, h in found
        ]
        group["hooks"] = rest
        if rest or not found:
            kept.append(group)
    if removed:
        if kept:
            doc["hooks"]["Stop"] = kept
        else:
            del doc["hooks"]["Stop"]
    return removed


def restore(doc, removed):
    """Put removed handlers back, keeping every later edit. Count those added."""
    groups = doc.setdefault("hooks", {}).setdefault("Stop", [])
    present = [identity(h) for group in groups for h in group["hooks"]]
    added = 0
    home = {}
    for item in removed:
        handler = identity(item["handler"])
        if handler in present:
            present.remove(handler)
            continue
        key = item["group"]
        if key not in home:
            same = None
            if not item["dropped"] and key < len(groups):
                shell = {k: v for k, v in groups[key].items() if k != "hooks"}
                same = groups[key] if identity(shell) == identity(item["shell"]) else None
            if same is None:
                same = dict(item["shell"], hooks=[])
                groups.insert(min(key, len(groups)), same)
            home[key] = same
        home[key]["hooks"].insert(item["index"], item["handler"])
        added += 1
    return added


def digest(raw):
    return hashlib.sha256(raw).hexdigest()


# ── Files ──────────────────────────────────────────────────────────


@dataclass(frozen=True)
class Snapshot:
    """Everything about a file that replacing it could lose."""

    raw: bytes
    mode: int
    owner: int
    group: int
    links: int
    attributes: tuple


def read_regular(path):
    """A snapshot of a regular file, without following a symlink; None if absent."""
    try:
        fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK | os.O_CLOEXEC)
    except FileNotFoundError:
        return None
    except OSError as error:
        if error.errno == errno.ELOOP:
            raise Refused(f"{path} is a symlink") from error
        raise Refused(f"cannot read {path}: {error.strerror}") from error
    with os.fdopen(fd, "rb") as handle:
        info = os.fstat(fd)
        if not stat.S_ISREG(info.st_mode):
            raise Refused(f"{path} is not a regular file")
        names = os.listxattr(fd) if hasattr(os, "listxattr") else []
        return Snapshot(
            handle.read(),
            stat.S_IMODE(info.st_mode),
            info.st_uid,
            info.st_gid,
            info.st_nlink,
            tuple((name, os.getxattr(fd, name)) for name in sorted(names)),
        )


def replaceable(found, path):
    """Refuse a file that a new file of ours could not faithfully stand in for."""
    if found.owner != os.geteuid():
        raise Refused(f"{path} belongs to another user")
    if found.links != 1:
        raise Refused(f"{path} has other hard links, which an edit would detach")
    if found.attributes:
        raise Refused(f"{path} has extended attributes, which an edit would drop")


def sync_directory(path):
    fd = os.open(path, os.O_RDONLY | os.O_DIRECTORY | os.O_CLOEXEC)
    try:
        os.fsync(fd)
    finally:
        os.close(fd)


def write_new(directory, prefix, raw, mode, group=None):
    fd, name = tempfile.mkstemp(prefix=prefix, dir=directory)
    with os.fdopen(fd, "wb") as handle:
        if group is not None and group != os.fstat(fd).st_gid:
            os.fchown(fd, -1, group)
        os.fchmod(fd, mode)
        handle.write(raw)
        handle.flush()
        os.fsync(handle.fileno())
    return name


def exchange(one, two):
    libc = ctypes.CDLL(None, use_errno=True)
    call = getattr(libc, "renameat2", None)
    if call is None:
        raise Refused("this system has no renameat2, so a concurrent edit cannot be detected")
    if call(AT_FDCWD, os.fsencode(one), AT_FDCWD, os.fsencode(two), RENAME_EXCHANGE):
        code = ctypes.get_errno()
        raise Refused(f"cannot exchange {two}: {os.strerror(code)}")


def snapshot_or_none(path):
    try:
        return read_regular(path)
    except (Refused, OSError):
        return None


def hidden_directory(parent, prefix):
    """A fresh private directory that Git ignores, durably so before anything is put in it.

    Every copy of the settings goes into one, so a worktree around it cannot see it.
    """
    directory = Path(tempfile.mkdtemp(prefix=prefix, dir=parent))
    ignore = directory / ".gitignore"
    # A default ACL on the parent would put grants on every file made in here.
    for name in ("system.posix_acl_default", "system.posix_acl_access"):
        try:
            os.removexattr(directory, name)
        except OSError as error:
            if error.errno not in (errno.ENODATA, errno.ENOTSUP):
                raise
    os.chmod(directory, 0o700)
    with open(ignore, "x") as handle:
        handle.write("*\n")
        handle.flush()
        os.fsync(handle.fileno())
    sync_directory(directory)
    sync_directory(parent)
    return directory, ignore


@contextlib.contextmanager
def staging(beside):
    """A private directory on the same filesystem that Git ignores from its first file.

    It must be beside the settings for an exchange to be possible, and a crash can
    leave it there, so it carries its own ignore rule. It goes only when it is empty.
    """
    directory, ignore = hidden_directory(beside, ".settings-edit-")
    try:
        yield directory
    finally:
        # The removal of a copy must not be undone by a crash that keeps that of its rule.
        sync_directory(directory)
        if set(os.listdir(directory)) <= {ignore.name}:
            ignore.unlink(missing_ok=True)
            directory.rmdir()
        else:
            print(f"retire-stop-hook: another version is kept in {directory}", file=sys.stderr)


def replace_checked(path, raw, expected):
    """Swap new bytes in, and swap back if the displaced file was not the one read.

    A rename cannot be conditional on content. An exchange can be checked after the
    fact, because the displaced file is still there to compare. Whatever ends up in
    the staging directory is deleted only when it is the version read or the version
    written; anything else is somebody's save and stays, on every way out.
    """
    replaceable(expected, path)
    with staging(path.parent) as directory:
        name = Path(write_new(directory, "settings-", raw, expected.mode, expected.group))
        written = read_regular(name)
        try:
            if written != replace(expected, raw=raw):
                raise Refused(f"a copy of {path} would not have its owner, mode and attributes")
            exchange(name, path)
            if snapshot_or_none(name) != expected:
                exchange(name, path)
                raise Refused(f"{path} changed during the edit, which was undone. Preview again.")
            sync_directory(path.parent)
        finally:
            if snapshot_or_none(name) in (expected, written):
                name.unlink()


def state_directory():
    base = os.environ.get("XDG_STATE_HOME") or str(Path.home() / ".local/state")
    return Path(base) / "dotfiles/settings-edits"


@contextlib.contextmanager
def edit_lock():
    directory = state_directory()
    for each in (*reversed(directory.parents), directory):
        if not each.is_dir():
            each.mkdir(mode=0o700, exist_ok=True)
            sync_directory(each.parent)
    os.chmod(directory, 0o700)
    with open(directory / "lock", "a") as handle:
        fcntl.flock(handle, fcntl.LOCK_EX)
        yield directory


def load(path):
    found = read_regular(path)
    return None if found is None else (found, parse(found.raw))


# ── Commands ───────────────────────────────────────────────────────


def settings_path(checkout):
    root = Path(checkout).resolve()
    if not root.is_dir():
        raise Refused(f"{checkout} is not a directory")
    return root / ".claude/settings.local.json"


def apply(path, command, expected):
    with edit_lock() as directory:
        loaded = load(path)
        if loaded is None:
            print(f"{path}: no file, nothing to remove")
            return
        found, doc = loaded
        removed = remove(doc, command)
        if not removed:
            print(f"{path}: no matching handler, nothing to remove")
            return
        before = digest(found.raw)
        if before != expected:
            raise Refused(f"{path} changed since the preview (now {before}). Preview again.")
        inside = directory.resolve()
        if path.parents[1] in (inside, *inside.parents):
            raise Refused(f"the record directory {inside} is inside the checkout")
        new = render(doc, found.raw)
        record = {
            "settings": str(path),
            "original": found.raw.decode("utf-8"),
            "after_sha256": digest(new),
            "command": command,
        }
        body = json.dumps(record, indent=2).encode("utf-8")
        replaceable(found, path)
        private, _ = hidden_directory(directory, "edit-")
        saved = write_new(private, "record-", body, 0o600)
        sync_directory(private)
        replace_checked(path, new, found)
    print(f"{path}: removed {len(removed)} handler(s)")
    print(f"record: {saved}")
    print("undo:   " + shlex.join([sys.argv[0], "--rollback", saved]))


def read_record(path):
    """The edit a record describes, replayed from its original rather than trusted."""
    found = read_regular(path)
    if found is None:
        raise Refused(f"{path} does not exist")
    try:
        record = json.loads(found.raw)
        settings = Path(record["settings"])
        original = record["original"].encode("utf-8")
        command = record["command"]
        doc = parse(original)
        removed = remove(doc, command)
        after = digest(render(doc, original))
        sound = removed and after == record["after_sha256"]
    except (ValueError, KeyError, TypeError, AttributeError, Refused) as error:
        raise Refused(f"{path} is not a sound record of an edit: {error}") from error
    if not sound or settings.parts[-2:] != (".claude", "settings.local.json"):
        raise Refused(f"{path} is not a sound record of an edit")
    return settings, original, after, removed


def rollback(record):
    settings, original, after, removed = read_record(record)
    with edit_lock():
        loaded = load(settings)
        if loaded is None:
            raise Refused(f"{settings} no longer exists; the original is in {record}")
        found, doc = loaded
        now = digest(found.raw)
        if now == digest(original):
            print(f"{settings}: already restored")
            return
        if now == after:
            replace_checked(settings, original, found)
            print(f"{settings}: restored exactly")
            return
        added = restore(doc, removed)
        if added:
            replace_checked(settings, render(doc, found.raw), found)
        print(f"{settings}: put back {added} handler(s), later edits kept")


def preview(path, command):
    loaded = load(path)
    if loaded is None:
        print(f"{path}: no file, nothing to remove")
        return
    found, doc = loaded
    removed = remove(doc, command)
    if not removed:
        print(f"{path}: no matching handler, nothing to remove")
        return
    print(f"{path}: would remove from hooks.Stop")
    for item in removed:
        print("  " + json.dumps(item["handler"], ensure_ascii=False))
    print(f"apply with: --apply --expect-sha256 {digest(found.raw)}")


def main(argv):
    parser = argparse.ArgumentParser(description=(__doc__ or "").splitlines()[0])
    what = parser.add_mutually_exclusive_group(required=True)
    what.add_argument("--checkout")
    what.add_argument("--rollback", metavar="RECORD")
    parser.add_argument("--command", default=DEFAULT_COMMAND)
    parser.add_argument("--apply", action="store_true")
    parser.add_argument("--expect-sha256")
    args = parser.parse_args(argv)
    if args.apply != bool(args.expect_sha256):
        parser.error("--apply and --expect-sha256 go together; preview prints the value")
    if args.rollback and args.apply:
        parser.error("--rollback takes no --apply")
    try:
        if args.rollback:
            rollback(args.rollback)
        elif args.apply:
            apply(settings_path(args.checkout), args.command, args.expect_sha256)
        else:
            preview(settings_path(args.checkout), args.command)
    except (Refused, OSError) as error:
        print(f"retire-stop-hook: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
