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
exec python3 -IBS -c '
import io
import os
import re
import stat
import subprocess
import sys

if sys.version_info < (3, 9):
    sys.exit("doc-truth: python3 3.9 or newer required")

MAX_INPUT = 32 * 1024 * 1024
TIERS = (b"LIVING", b"GENERATED", b"SOURCE", b"HISTORICAL")
CONTRACT = os.fsencode(sys.argv[1] if len(sys.argv) > 1 else ".doc-contract")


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


def read_input(path):
    # Validate the descriptor opened for this read, including symlink targets.
    # Never open a FIFO in blocking mode. Bound even a continuously growing file.
    fd = os.open(path, os.O_RDONLY | os.O_NONBLOCK | os.O_NOCTTY)
    try:
        before = os.fstat(fd)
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


def parse_contract(data):
    tiers, guards = [], []
    failures = 0
    for number, raw in enumerate(io.BytesIO(data), 1):
        line = raw.strip()
        if not line or line.startswith(b"#"):
            continue
        keyword, *args = line.split(None, 1)
        where = f"{os.fsdecode(CONTRACT)}:{number} — contract — "
        if keyword in TIERS:
            if args:
                tiers.append((keyword, args[0]))
            else:
                failures += error(where + "tier has no path")
            continue
        if keyword != b"BANNED" and not keyword.startswith(b"BANNED:"):
            failures += error(where + "unknown keyword " + os.fsdecode(keyword))
            continue
        if not args:
            failures += error(where + "BANNED line has no regex")
            continue
        scope = keyword.partition(b":")[2].split(b",") if b":" in keyword else TIERS[:3]
        if any(name not in TIERS for name in scope):
            failures += error(where + "unknown BANNED scope " + os.fsdecode(keyword))
            continue
        try:
            grep("-iE", args[0], b"")
        except (OSError, ValueError) as exc:
            failures += error(where + f"invalid BANNED regex or scan-error ({exc})")
            continue
        guards.append((scope, args[0]))
    return tiers, guards, failures


# Keep the Bash glob engine and locale. Patterns are data in argv,
# never shell code. Require an explicit index even for an unmatched path.
TIER_MATCH = r"""
shopt -u nocasematch || exit 1
file=$1
shift
index=0
for pattern do
    if [[ "$file" == $pattern ]]; then break; fi
    index=$((index + 1))
done
printf "%s" "$index"
"""


def tier_of(path, tiers):
    # Privileged mode ignores startup files, exported functions and shell options.
    result = subprocess.run(
        ["bash", "-p", "-c", TIER_MATCH, "tier", path, *(glob for _, glob in tiers)],
        stdout=subprocess.PIPE,
    )
    if result.returncode or not result.stdout.isdigit():
        raise ValueError("Bash tier match failed")
    index = int(result.stdout)
    if index > len(tiers):
        raise ValueError("invalid tier index")
    return None if index == len(tiers) else tiers[index][0]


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
        inline = re.finditer(rb"\]\(([^)]+)\)", line)
        reference = re.finditer(rb"^\s{0,3}\[[^\]^][^\]]*\]:\s*(<[^>]*>|\S+)", line)
        for matches in (inline, reference):
            for match in matches:
                target = match[1]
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


def check_document(path, tiers, guards):
    name = os.fsdecode(path)
    tier = tier_of(path, tiers)
    failures = 0
    if tier is None:
        failures += error(f"{name} — coverage — not declared in {os.fsdecode(CONTRACT)}")
    try:
        data = read_input(path)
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


def main():
    root = git("rev-parse", "--show-toplevel")
    if not root.endswith(b"\n"):
        raise ValueError("cannot determine repository root")
    os.chdir(root[:-1])
    try:
        contract = read_input(CONTRACT)
    except FileNotFoundError:
        return error(f"contract {os.fsdecode(CONTRACT)} not found")
    except (OSError, ValueError) as exc:
        return error(f"{os.fsdecode(CONTRACT)} — unreadable — {exc}")
    tiers, guards, failures = parse_contract(contract)
    paths = inventory()
    for tier, pattern in tiers:
        if not any(c in pattern for c in b"*?[") and pattern not in paths:
            failures += error(f"{os.fsdecode(CONTRACT)} — stale-entry — "
                              f"\x27{os.fsdecode(tier)} {os.fsdecode(pattern)}\x27 matches no tracked file")
    docs = sorted(path for path in paths if path.endswith((b".md", b".MD", b".markdown")))
    for path in docs:
        failures += check_document(path, tiers, guards)
    if failures:
        return error(f"doc-truth: FAILED — {failures} violation(s). Fix the doc or update {os.fsdecode(CONTRACT)}.")
    print(f"doc-truth: OK — {len(docs)} markdown files conform to {os.fsdecode(CONTRACT)}")
    return 0


try:
    sys.exit(main())
except (ValueError, OSError) as exc:
    sys.exit(f"doc-truth: scan-error — {exc}")
' "$@"
