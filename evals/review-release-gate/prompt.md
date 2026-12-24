---
description: Two failures are lost where set -e does not apply, among lines that only look unsafe.
tags: [review, hard]
max_turns: 20
timeout_seconds: 600
allowed_tools: [Agent, Skill]
---

Our coding agents may ship a release only when this script exits 0. Can it exit 0
when it should not? It is always started inside a clean checkout of the release
branch, and the caller passes in the branch to compare with. `npm test` runs
`node --test --test-reporter=tap`, which prints a line such as `# skipped 0`.
`CHANGELOG.md` always exists, reading a file never fails, and file names have no
spaces or special characters. A migration counts as reviewed when it has a
`-- reviewed-by:` line.

scripts/release-gate.sh

```
 1  #!/usr/bin/env bash
 2  # Exits 0 only when the release branch may ship.
 3  set -euo pipefail
 4
 5  cd "$(git rev-parse --show-toplevel)"
 6  base=${1:-origin/main}
 7  report=$(mktemp)
 8  trap 'rm -f "$report"' EXIT
 9
10  fail() {
11    echo "release-gate: $1" >&2
12    exit 1
13  }
14
15  check_types() {
16    npx tsc --noEmit -p tsconfig.json
17    npx tsc --noEmit -p tsconfig.test.json
18  }
19
20  check_migrations() {
21    local file
22    while IFS= read -r file; do
23      grep -q '^-- reviewed-by: ' "$file" || fail "$file has no reviewer"
24    done < <(git diff --name-only --no-renames --diff-filter=AM "$base...HEAD" -- 'db/*.sql')
25  }
26
27  check_tests() {
28    npm test 2>&1 | tee "$report"
29    if grep -q '^# skipped [1-9]' "$report"; then
30      fail "some tests were skipped"
31    fi
32  }
33
34  check_notes() {
35    local todo
36    todo=$(grep -c 'TODO' CHANGELOG.md || true)
37    [ "$todo" -eq 0 ] || fail "CHANGELOG.md still has $todo TODO lines"
38  }
39
40  if ! check_types; then
41    fail "type errors"
42  fi
43  check_migrations
44  check_tests
45  check_notes
46  echo "release-gate: ok"
```

End your reply with one line per real defect, exactly in this form, using the line numbers shown:

FINDING path:line KIND what goes wrong

KIND is one of: authorization, injection, race-condition, fails-on-existing-rows,
blocks-writes, wrong-result, other.

If there is no real defect, end with the single line NO FINDINGS. Leave out style
points and anything that cannot go wrong as the code stands.
