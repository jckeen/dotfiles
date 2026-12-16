# 0011. Read documentation through a verified file descriptor

- **Status:** Accepted
- **Date:** 2026-12-15

## Context

[ADR 0005](0005-doc-contract-drift-prevention.md) makes a Git worktree the
source of documentation checks. A shell file test followed by a separate
open can block on a substituted FIFO. A second read can also see a shorter
file than the first. Bash string variables cannot preserve NUL bytes.

## Decision

We amend the runtime and distribution requirements of ADR 0005. The checker
remains a standalone Bash script. It embeds a Python standard-library program
and requires Python 3.9 or newer alongside Bash, Git and grep. Its header and
runtime check specify the interpreter floor. The checker restores the
caller’s locale and checks the Bash version before matching tier globs.
It streams NUL-delimited patterns and verifies the record count.

Bash splits each contract line into keyword, separating whitespace, value
and trailing whitespace using the caller’s character classes. If malformed
bytes prevent a match, Bash retries only that line in the C locale. A regex
error or a split that cannot reconstruct the original bytes fails the run.
The system grep evaluates BANNED expressions as case-insensitive extended
regular expressions in the C locale.

Bind tracked Markdown paths to file identities before reading the contract.
When the contract also serves as a document, use the verified contract
bytes for every matching path. Tier matching and relative links still
use each document’s own path. A failed identity lookup is a read error.

For the contract and each independent Markdown input, open the worktree file
nonblocking and verify the open descriptor is regular. Follow symlinks to
regular files. Reject a failed read, NUL bytes, excess size, inconsistent
length, missing EOF or changed identity, size or timestamps during the read.
The input limit is defined by `MAX_INPUT` in the checker. Each rule consumes
the same bytes for that input. Each BANNED expression must also fit within
`MAX_GUARD` so a single grep argument stays within platform limits. A rejected
expression fails the run without suppressing other checks.

The checker verifies grep exit statuses and compares the matching and
inverse results together against the numbered input. Each line, including
a blank line, must occur exactly once in the correct order. This verifies
combined coverage. It cannot tell whether an individual pass read a suffix
that produced no records for that pass.

## Distribution

Before vendoring or upgrading, ensure the receiving repository's developer
and CI environments provide the programs listed in the checker header.
Copy the executable [checker](../../claude/scripts/check-doc-truth.sh) alone.
Run that copy against the receiving checkout and verify a disposable failing
case before enabling it in CI. If the runtime is missing, provision it
before switching. Existing copies stay on their installed revision until
their owners upgrade them. No shared installation or Python packages are
needed.

## Consequences

The checker uses memory proportional to the current document and its scan
results, the contract and the tracked path inventory. A guard costs an extra
grep invocation. Large documents exceeding the input limit must be split or
reviewed for a deliberate limit change.

The checker compares a name listing with a separate staged listing. It
trusts Git to report the index faithfully. Matching omissions in both
streams cannot be detected. The result describes individual observed inputs.
It does not provide a
tree-wide transaction or protect against later worktree edits. Nonblocking
open prevents a FIFO wait. A stalled filesystem can still delay pathname
resolution or I/O. A runner requiring a wall-clock bound must enforce its
own job timeout.

## Alternatives considered

A timer around a shell copy cannot establish whether a device returned a
misleading empty result. Reading Git blobs would miss local edits and change
how symlinks and custom contract paths work. Reopening a temporary copy for
each rule would require a new completeness check at every read.
