"""Read user plugin state for sync-plugins.sh. No plugin CLI or writes."""

from contextlib import ExitStack, contextmanager
import json
import os
import stat
import sys

MAX_BYTES = 1024 * 1024
DIRECTORY = os.O_DIRECTORY | getattr(os, "O_PATH", getattr(os, "O_SEARCH", os.O_RDONLY))


class NotRegular(ValueError):
    pass


def identity(info):
    return (info.st_dev, info.st_ino, info.st_size, info.st_mtime_ns, info.st_ctime_ns)


@contextmanager
def opened(parent, name, directory=False):
    # Test for the entry itself relative to the same open parent. A broken
    # symlink is present. Never infer absence from a failed target lookup.
    try:
        os.stat(name, dir_fd=parent, follow_symlinks=False)
    except FileNotFoundError:
        yield None
        try:
            os.stat(name, dir_fd=parent, follow_symlinks=False)
        except FileNotFoundError:
            return
        raise ValueError("missing entry appeared") from None
    before = os.stat(name, dir_fd=parent)
    if not directory and not stat.S_ISREG(before.st_mode):
        raise NotRegular
    flags = DIRECTORY if directory else os.O_RDONLY | os.O_NONBLOCK | os.O_NOCTTY
    fd = os.open(name, flags, dir_fd=parent)
    try:
        if identity(before) != identity(os.fstat(fd)):
            raise ValueError("entry changed before open")
        yield fd
        after = os.stat(name, dir_fd=parent)
        if identity(before) != identity(os.fstat(fd)) or identity(before) != identity(after):
            raise ValueError("entry changed during read")
    finally:
        os.close(fd)


def invalid_constant(value):
    raise ValueError(value)


def read_map(evidence, parent, name, key):
    if parent is None:
        return {}
    fd = evidence.enter_context(opened(parent, name))
    if fd is None:
        return {}
    size = os.fstat(fd).st_size
    if not 0 <= size <= MAX_BYTES:
        raise ValueError("unsupported size")
    with open(fd, "rb", buffering=0, closefd=False) as source:
        data = source.read(size + 1)
        if data is None or len(data) != size or source.read(1) != b"":
            raise ValueError("incomplete read")
    doc = json.loads(data.decode("utf-8"), parse_constant=invalid_constant)
    if not isinstance(doc, dict):
        raise ValueError("invalid document")
    values = doc.get(key, {} if key == "enabledPlugins" else None)
    if not isinstance(values, dict):
        raise ValueError("invalid map")
    return values


def installed(records):
    # Keep the existing fast path for legacy records without scope metadata.
    return not isinstance(records, list) or any(
        not isinstance(record, dict)
        or not isinstance(record.get("scope"), str)
        or record["scope"] == "user"
        for record in records
    )


def flags(evidence, profile, ids, registry):
    try:
        if not ids or profile is None:
            return "K" + "0" * len(ids)
        if registry:
            cache = evidence.enter_context(opened(profile, "plugins", directory=True))
            values = read_map(evidence, cache, "installed_plugins.json", "plugins")
            decisions = [installed(values.get(name, [])) for name in ids]
        else:
            values = read_map(evidence, profile, "settings.json", "enabledPlugins")
            decisions = [values.get(name, False) for name in ids]
            if not all(isinstance(value, bool) for value in decisions):
                raise ValueError("invalid plugin setting")
        return "K" + "".join("1" if value else "0" for value in decisions)
    except NotRegular:
        return "F"
    except (OSError, ValueError, RecursionError):
        return "U"


def main():
    count, selected = map(int, sys.argv[1:])
    ids = sys.stdin.buffer.read().split(b"\0")
    if ids.pop() or len(ids) != count + selected or not all(ids):
        sys.exit("Incomplete plugin list")
    names = [name.decode("utf-8") for name in ids]
    try:
        home = os.open(os.environ["HOME"], DIRECTORY)
        try:
            # Keep the registry and its parent (including absence checks)
            # through the settings read. Any late failure invalidates the pair.
            with ExitStack() as evidence:
                profile = evidence.enter_context(opened(home, ".claude", directory=True))
                registry = flags(evidence, profile, names[:count], True)
                settings = flags(evidence, profile, names[count:], False)
            if not os.path.samestat(os.fstat(home), os.stat(os.environ["HOME"])):
                raise ValueError("home changed during read")
        finally:
            os.close(home)
    except (OSError, ValueError):
        registry = "U" if count else "K"
        settings = "U" if selected else "K"
    print(f"{registry}:{settings}:end")


if __name__ == "__main__":
    main()
