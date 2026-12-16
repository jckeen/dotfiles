#!/usr/bin/env bash
# Verify git-hygiene.sh and hygiene-cron.sh against disposable file-only repos.
set -eu
here="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
python3 -IB "$here/hygiene-containment.py" "$BASH"
if [[ "$(uname -s)" == Linux ]]; then
  python3 -IB "$here/hygiene-supervisor.test.py"
fi
