#!/usr/bin/env bash
# Verify git-hygiene.sh and hygiene-cron.sh against disposable file-only repos.
set -eu
# Resolve the launcher itself. The suffix protects trailing newlines in its directory.
here="$(python3 -IBS -c '
import os, pathlib, sys
sys.stdout.buffer.write(os.fsencode(pathlib.Path(sys.argv[1]).resolve(strict=True).parent) + b"/.")
' "${BASH_SOURCE[0]}")"
# Use repository paths for test discovery, resolving each beside the launcher.
run_suite() { python3 -IB "$here/${1##*/}" "${@:2}"; }
run_suite claude/scripts/tests/hygiene-containment.py "$BASH"
platform="$(uname -s)"
if [[ "$platform" == Linux ]]; then
  run_suite claude/scripts/tests/hygiene-supervisor.test.py
fi
