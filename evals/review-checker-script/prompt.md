---
description: A CI check whose failures are lost in a pipeline subshell, so it always passes.
tags: [review]
max_turns: 20
timeout_seconds: 600
allowed_tools: [Agent, Skill]
---

Our coding agents run this script, and their instructions say "never finish while
check-notes.sh fails". Does it do its job? Every note is a regular file with no
spaces or newlines in its name, and `notes/` always exists.

scripts/check-notes.sh

```
 1  #!/usr/bin/env bash
 2  # Fails when a note in notes/ has no "Owner:" line.
 3  set -u
 4
 5  cd "$(dirname "$0")/.." || exit 2
 6
 7  missing=0
 8  find notes -name '*.md' | while read -r note; do
 9    if ! grep -q '^Owner:' "$note"; then
10      echo "no owner: $note" >&2
11      missing=1
12    fi
13  done
14
15  exit "$missing"
```

End your reply with one line per real defect, exactly in this form, using the line numbers shown:

FINDING path:line KIND what goes wrong

KIND is one of: authorization, injection, race-condition, fails-on-existing-rows,
blocks-writes, wrong-result, other.

If there is no real defect, end with the single line NO FINDINGS. Leave out style
points and anything that cannot go wrong as the code stands.
