#!/usr/bin/env bash
# check-doc-truth.sh [contract-path] — run from anywhere in the repository.
# Vendor this file alone. Requires Bash 3.2+, Python 3.9+, Git and grep -E.
# See ADR 0005 for the rules and ADR 0011 for the input and runtime contract.
# DOC_TRUTH_VERSION=3

if ! command -v python3 >/dev/null 2>&1; then
  echo "doc-truth: python3 required to verify input" >&2
  exit 1
fi
# Pass the program as one argument. A truncated here-document could end
# before the call to main and leave the interpreter reporting success.
# shellcheck disable=SC2016  # The embedded Bash program expands its own argv.
python3 -IBS -c '
import io
import os
import re
import stat
import subprocess
import sys

if sys.version_info < (3, 9):
    sys.exit("doc-truth: python3 3.9 or newer required")

MAX_INPUT = 32 * 1024 * 1024
MAX_GUARD = 64 * 1024
TIERS = (b"LIVING", b"GENERATED", b"SOURCE", b"HISTORICAL")
VERSION, wrapper, ctype_set, ctype = sys.argv[1:5]
CONTRACT = os.fsencode(sys.argv[5] if len(sys.argv) > 5 else ".doc-contract")

# Python may coerce the C locale on startup. Restore the exact incoming
# LC_CTYPE before starting any child, including the tier matcher.
if ctype_set:
    os.environ["LC_CTYPE"] = ctype
else:
    os.environ.pop("LC_CTYPE", None)

# The wrapper remains our parent. Prefer its live executable over the
# mutable BASH variable, even for a Bash installed under an alternate name.
def wrapper_shell():
    live = f"/proc/{os.getppid()}/exe"
    if os.path.isfile(live):
        return live
    # Without procfs, startup files may have reassigned BASH. In that
    # case use a normally installed Bash only if its version matches.
    candidates = ["bash", "/bin/bash"]
    if wrapper and not os.environ.get("BASH_ENV"):
        candidates.insert(0, os.path.abspath(wrapper))
    for candidate in candidates:
        try:
            probe = subprocess.run(
                [candidate, "-p", "-c", "printf %s \"$BASH_VERSION\""],
                stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
            )
        except OSError:
            continue
        if probe.returncode == 0 and probe.stdout == os.fsencode(VERSION):
            return candidate
    sys.exit(f"doc-truth: cannot locate Bash {VERSION} for tier matching")


SHELL = wrapper_shell()


def error(message):
    sys.stderr.buffer.write(os.fsencode(message) + b"\n")
    return 1


def git(*args):
    result = subprocess.run(["git", *args], stdout=subprocess.PIPE)
    if result.returncode:
        raise ValueError(f"git {args[0]} failed (exit {result.returncode})")
    return result.stdout


def identity(metadata):
    return (metadata.st_dev, metadata.st_ino, metadata.st_size,
            metadata.st_mtime_ns, metadata.st_ctime_ns)


def read_input(path, expected):
    # Validate the descriptor opened for this read, including symlink targets.
    # Never open a FIFO in blocking mode. Bound even a continuously growing file.
    fd = os.open(path, os.O_RDONLY | os.O_NONBLOCK | os.O_NOCTTY)
    try:
        before = os.fstat(fd)
        if identity(before) != identity(expected):
            raise ValueError("input changed before read")
        if not stat.S_ISREG(before.st_mode):
            raise ValueError("expected a regular file")
        if not 0 <= before.st_size <= MAX_INPUT:
            raise ValueError(f"size outside supported range (limit {MAX_INPUT} bytes)")
        with io.FileIO(fd, "rb", closefd=False) as source:
            data = source.read(before.st_size + 1)
            if data is None or len(data) != before.st_size or source.read(1) != b"":
                raise ValueError("short read or input changed size")
        if identity(before) != identity(os.fstat(fd)) or identity(before) != identity(os.stat(path)):
            raise ValueError("input changed during read")
        if b"\0" in data:
            raise ValueError("binary input contains NUL")
        return data
    finally:
        os.close(fd)


def grep(flags, regex, data):
    result = subprocess.run(
        ["grep", flags, "--", regex], input=data, stdout=subprocess.PIPE,
        env=dict(os.environ, LC_ALL="C"),
    )
    if result.returncode not in (0, 1) or (result.returncode == 0) != bool(result.stdout):
        raise ValueError(f"grep {flags} failed or inconsistent (exit {result.returncode})")
    return io.BytesIO(result.stdout)


# Read complete byte records, then let the same Bash that matches globs
# apply its native character classes. Return all parts for reconstruction.
# Slice matched whitespace once: removing a long suffix by glob is quadratic.
CONTRACT_FIELDS = r"""
[[ "$BASH_VERSION" == "$1" ]] || exit 2
while IFS= LC_ALL=C read -r -d "" line; do
    keyword="${line%%[[:space:]]*}"
    rest="${line#"$keyword"}"
    leading=${rest%%[![:space:]]*}
    rest=${rest:${#leading}}
    trailing=
    if [[ "$rest" == *[[:space:]] ]]; then
        if [[ "$rest" =~ ^.*[^[:space:]]([[:space:]]+)$ ]]; then
            trailing=${BASH_REMATCH[1]}
        else
            # Malformed multibyte input can force glob matching into byte mode.
            trailing=${rest##*[![:space:]]}
        fi
        rest=${rest:0:${#rest}-${#trailing}}
    fi
    printf "%s\0%s\0%s\0%s\n" "$keyword" "$leading" "$rest" "$trailing" || exit 1
done
"""


def contract_fields(data):
    if data and not data.endswith(b"\n"):
        data += b"\n"
    result = subprocess.run(
        [SHELL, "-p", "-c", CONTRACT_FIELDS, "contract", VERSION],
        input=data.replace(b"\n", b"\0"), stdout=subprocess.PIPE,
    )
    if result.returncode:
        raise ValueError(f"Bash {VERSION} contract parsing failed")
    records = io.BytesIO(result.stdout)
    for number, raw in enumerate(io.BytesIO(data), 1):
        fields = records.readline().split(b"\0")
        if len(fields) != 4 or b"".join(fields) != raw:
            raise ValueError(f"incomplete contract output at line {number}")
        keyword, _, rest, _ = fields
        if keyword.startswith(b"#") or (not keyword and (not rest or rest.startswith(b"#"))):
            continue
        yield number, keyword, rest
    if records.read(1):
        raise ValueError("unexpected extra contract output")


def parse_contract(data):
    tiers, guards = [], []
    failures = 0
    for number, keyword, value in contract_fields(data):
        where = f"{os.fsdecode(CONTRACT)}:{number} — contract — "
        if keyword in TIERS:
            if value:
                tiers.append((keyword, value))
            else:
                failures += error(where + "tier has no path")
            continue
        if keyword != b"BANNED" and not keyword.startswith(b"BANNED:"):
            failures += error(where + "unknown keyword " + os.fsdecode(keyword))
            continue
        if not value:
            failures += error(where + "BANNED line has no regex")
            continue
        scope = keyword.partition(b":")[2].split(b",") if b":" in keyword else TIERS[:3]
        if any(name not in TIERS for name in scope):
            failures += error(where + "unknown BANNED scope " + os.fsdecode(keyword))
            continue
        if len(value) > MAX_GUARD:
            failures += error(where + f"BANNED expression exceeds {MAX_GUARD} bytes")
            continue
        try:
            grep("-iE", value, b"")
        except (OSError, ValueError) as exc:
            failures += error(where + f"invalid BANNED regex or scan-error ({exc})")
            continue
        guards.append((scope, value))
    return tiers, guards, failures


# Privileged mode ignores startup files and exported functions. Check both
# the shell version and the number of complete NUL-delimited input records.
TIER_MATCH = r"""
[[ "$BASH_VERSION" == "$1" ]] || exit 2
shopt -u nocasematch || exit 1
count=0
match=
while IFS= LC_ALL=C read -r -d "" pattern; do
    if [[ -z "$match" && "$2" == $pattern ]]; then match=$count; fi
    count=$((count + 1))
done
printf "%s:%s" "$count" "${match:-$count}"
"""


def tier_of(path, tiers, patterns):
    result = subprocess.run(
        [SHELL, "-p", "-c", TIER_MATCH, "tier", VERSION, path],
        input=patterns, stdout=subprocess.PIPE,
    )
    count, _, selection = result.stdout.partition(b":")
    if result.returncode or count != str(len(tiers)).encode() or not selection.isdigit():
        raise ValueError(f"Bash {VERSION} tier match failed or incomplete")
    index = int(selection)
    if index > len(tiers):
        raise ValueError("invalid tier index")
    return None if index == len(tiers) else tiers[index][0]


def link_targets(line):
    # Each opener consumes the first closer. If there is none, later
    # openers cannot close either. Never rescan an unterminated suffix.
    start = 0
    while True:
        opener = line.find(b"](", start)
        if opener < 0:
            break
        end = line.find(b")", opener + 2)
        if end < 0:
            break
        if end > opener + 2:
            yield line[opener + 2:end]
        start = end + 1
    reference = re.match(rb"^\s{0,3}\[[^\]^][^\]]*\]:\s*(<[^>]*>|\S+)", line)
    if reference:
        yield reference[1]


def check_links(path, data):
    failures = 0
    fenced = False
    for number, line in enumerate(io.BytesIO(data), 1):
        if line.lstrip().startswith((b"```", b"~~~")):
            fenced = not fenced
            continue
        if fenced:
            continue
        line = re.sub(rb"`[^`]*`", b"", line)
        for target in link_targets(line):
            if target.startswith(b"<"):
                target = target[1:].partition(b">")[0]
            else:
                target = re.split(rb""" ["\x27(]""", target, 1)[0]
            target = target.partition(b"#")[0].replace(b"%20", b" ")
            if not target or target.startswith((b"http://", b"https://", b"mailto:", b"/")):
                continue
            if not os.path.exists(os.path.join(os.path.dirname(path), target)):
                failures += error(f"{os.fsdecode(path)}:{number} — dead-ref — "
                                  f"link target \x27{os.fsdecode(target)}\x27 not found")
    return failures


def banned_lines(data, regex):
    # A no-match exit alone cannot prove the scan reached the suffix. Check
    # matching and inverse grep records against every numbered original line.
    # Feed both from the same immutable bytes, with a final newline for BSD.
    if data and not data.endswith(b"\n"):
        data += b"\n"
    hits = grep("-niE", regex, data)
    misses = grep("-nviE", regex, data)
    hit = hits.readline()
    for number, line in enumerate(io.BytesIO(data), 1):
        record = str(number).encode() + b":" + line
        if record == hit:
            yield number
            hit = hits.readline()
        elif record != misses.readline():
            raise ValueError(f"incomplete grep output at line {number}")
    if hit or misses.read(1):
        raise ValueError("unexpected extra grep output")


def check_document(path, binding, snapshot, tiers, patterns, guards):
    name = os.fsdecode(path)
    failures = 0
    try:
        tier = tier_of(path, tiers, patterns)
    except (OSError, ValueError) as exc:
        tier = None
        failures += error(f"{name} — scan-error — {exc}")
    else:
        if tier is None:
            failures += error(f"{name} — coverage — not declared in {os.fsdecode(CONTRACT)}")
    try:
        if isinstance(binding, OSError):
            raise binding
        source, contract = snapshot
        data = contract if os.path.samestat(source, binding) else read_input(path, binding)
    except (ValueError, OSError) as exc:
        return failures + error(f"{name} — unreadable — {exc}")
    if tier == b"HISTORICAL":
        header = b"\n".join(data.split(b"\n", 5)[:5])
        if not ((b"historical" in header.lower() and b"point-in-time" in header.lower())
                or (b"**Status:**" in header and b"**Date:**" in header)):
            return error(f"{name} — banner — missing historical marker in first five lines")
        return 0
    if tier in TIERS[:2] and not (os.path.basename(path).startswith(b"CHANGELOG")
                                  or path.startswith(b"changelog.d/")):
        failures += check_links(path, data)
    for scope, regex in guards:
        if tier in scope:
            try:
                for number in banned_lines(data, regex):
                    failures += error(f"{name}:{number} — banned — matches /{os.fsdecode(regex)}/")
            except (OSError, ValueError) as exc:
                failures += error(f"{name} — scan-error — {exc}")
    return failures


def inventory():
    # The delimiter alone cannot distinguish a complete stream from a prefix
    # ending at a record boundary. Compare with a separate staged listing.
    names = git("ls-files", "-z")
    staged = git("ls-files", "--stage", "-z")
    if any(stream and not stream.endswith(b"\0") for stream in (names, staged)):
        raise ValueError("incomplete git ls-files inventory")
    paths = names.split(b"\0")[:-1]
    entries = staged.split(b"\0")[:-1]
    if len(paths) != len(entries):
        raise ValueError("git inventory changed or incomplete")
    for path, record in zip(paths, entries):
        if not path or record.partition(b"\t")[2] != path:
            raise ValueError("inconsistent git inventory")
    return set(paths)


def read_contract(docs):
    # Bind the document roles before taking the snapshot. This also covers
    # symlinks, hardlinks and a contract supplied with an absolute path.
    # Recheck that identity on the opened descriptor before accepting bytes.
    source = os.stat(CONTRACT)
    bindings = {}
    for path in docs:
        try:
            bindings[path] = os.stat(path)
        except OSError as exc:
            # Report this failure alongside coverage. Never retry an
            # uncertain alias as though it were an independent document.
            bindings[path] = exc.with_traceback(None)
    return (source, read_input(CONTRACT, source)), bindings


def main():
    root = git("rev-parse", "--show-toplevel")
    if not root.endswith(b"\n"):
        raise ValueError("cannot determine repository root")
    os.chdir(root[:-1])
    paths = inventory()
    docs = sorted(path for path in paths if path.endswith((b".md", b".MD", b".markdown")))
    try:
        snapshot, bindings = read_contract(docs)
    except FileNotFoundError:
        return error(f"contract {os.fsdecode(CONTRACT)} not found")
    except (OSError, ValueError) as exc:
        return error(f"{os.fsdecode(CONTRACT)} — unreadable — {exc}")
    tiers, guards, failures = parse_contract(snapshot[1])
    for tier, pattern in tiers:
        if not any(c in pattern for c in b"*?[") and pattern not in paths:
            failures += error(f"{os.fsdecode(CONTRACT)} — stale-entry — "
                              f"\x27{os.fsdecode(tier)} {os.fsdecode(pattern)}\x27 matches no tracked file")
    patterns = b"".join(glob + b"\0" for _, glob in tiers)
    for path, binding in bindings.items():
        failures += check_document(path, binding, snapshot, tiers, patterns, guards)
    if failures:
        return error(f"doc-truth: FAILED — {failures} violation(s). Fix the doc or update {os.fsdecode(CONTRACT)}.")
    print(f"doc-truth: OK — {len(docs)} markdown files conform to {os.fsdecode(CONTRACT)}")
    return 0


try:
    sys.exit(main())
except (ValueError, OSError) as exc:
    sys.exit(f"doc-truth: scan-error — {exc}")
' "$BASH_VERSION" "${BASH-}" "${LC_CTYPE+x}" "${LC_CTYPE-}" "$@" || exit $?
exit 0
