"""Read user plugin state for sync-plugins.sh. No plugin CLI or writes."""

from contextlib import ExitStack, contextmanager
import json
import os
import stat
import sys

MAX_BYTES = 1024 * 1024
DIRECTORY = os.O_DIRECTORY | getattr(os, "O_PATH", getattr(os, "O_SEARCH", os.O_RDONLY))


class EvidenceChanged(Exception):
    """Discard both decisions, including when opening a context failed."""


class NotRegular(ValueError):
    pass


def identity(info):
    return (info.st_dev, info.st_ino, info.st_size, info.st_mtime_ns, info.st_ctime_ns)


def route_identity(info):
    # Other users of /tmp or HOME can change directory timestamps. Pin
    # directory identity, retaining the stricter check for symlink entries.
    if stat.S_ISDIR(info.st_mode):
        return info.st_dev, info.st_ino
    return identity(info)


def require_same(parent, name, before, key, follow=False):
    try:
        current = os.stat(name, dir_fd=parent, follow_symlinks=follow)
    except OSError as exc:
        raise EvidenceChanged from exc
    if key(before) != key(current):
        raise EvidenceChanged


@contextmanager
def opened(parent, name, directory=False, key=identity):
    # Test the entry relative to its pinned parent. A stable dangling
    # link is unreadable. Losing an entry we already saw invalidates both.
    try:
        entry = os.stat(name, dir_fd=parent, follow_symlinks=False)
    except FileNotFoundError:
        yield None
        try:
            os.stat(name, dir_fd=parent, follow_symlinks=False)
        except FileNotFoundError:
            return
        raise EvidenceChanged from None

    before = entry
    if stat.S_ISLNK(entry.st_mode):
        try:
            before = os.stat(name, dir_fd=parent)
        except OSError:
            require_same(parent, name, entry, key)
            raise

    def verify_name():
        require_same(parent, name, entry, key)
        if before is not entry:
            require_same(parent, name, before, key, follow=True)

    if not directory and not stat.S_ISREG(before.st_mode):
        raise NotRegular
    flags = DIRECTORY if directory else os.O_RDONLY | os.O_NONBLOCK | os.O_NOCTTY
    try:
        fd = os.open(name, flags, dir_fd=parent)
    except OSError:
        verify_name()
        raise
    try:
        if key(before) != key(os.fstat(fd)):
            raise EvidenceChanged
        yield fd
        verify_name()
        if key(before) != key(os.fstat(fd)):
            raise EvidenceChanged
    except OSError as exc:
        raise EvidenceChanged from exc
    finally:
        try:
            os.close(fd)
        except OSError as exc:
            raise EvidenceChanged from exc


def invalid_constant(value):
    raise ValueError(value)


def read_bytes(fd):
    size = os.fstat(fd).st_size
    if not 0 <= size <= MAX_BYTES:
        raise ValueError("unsupported size")
    with open(fd, "rb", buffering=0, closefd=False) as source:
        data = source.read(size + 1)
        if data is None or len(data) != size or source.read(1) != b"":
            raise EvidenceChanged
    return data


def selection(path):
    if not os.path.isabs(path):
        raise ValueError("expected absolute path")
    # Walk literal components without collapsing a symlink followed by ..
    # or treating a dangling ancestor as a missing selection.
    with ExitStack() as evidence:
        parent = os.open("/", DIRECTORY)
        evidence.callback(os.close, parent)
        parts = path.split("/")
        for index, name in enumerate(parts[:-1]):
            if not name:
                continue
            parent = evidence.enter_context(
                opened(parent, name, directory=True, key=route_identity)
            )
            if parent is None:
                if ".." in parts[index + 1 :]:
                    raise ValueError("ambiguous missing path")
                return b"A\n"
        fd = evidence.enter_context(opened(parent, parts[-1]))
        if fd is None:
            return b"A\n"
        data = read_bytes(fd)
        return f"S{len(data)}:".encode("ascii") + data + b"\n"


def read_map(evidence, parent, name, key):
    if parent is None:
        return {}
    fd = evidence.enter_context(opened(parent, name))
    if fd is None:
        return {}
    data = read_bytes(fd)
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
    if sys.argv[1] == "--selection":
        try:
            response = selection(sys.argv[2])
        except (EvidenceChanged, OSError, ValueError):
            sys.exit(1)
        sys.stdout.buffer.write(response)
        return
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
                raise EvidenceChanged
        finally:
            os.close(home)
    except (EvidenceChanged, OSError, ValueError):
        registry = "U" if count else "K"
        settings = "U" if selected else "K"
    print(f"{registry}:{settings}:end")


if __name__ == "__main__":
    main()
