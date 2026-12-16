## 2026-12-15 — fix: pause branch deletion pending exclusive access

- Live git-hygiene clean and prune requests return status 2. Audit and dry
  runs show observed local refs and object IDs using Python 3 and Git.
  They make no eligibility prediction or remote updates.
- The timer audits branches and retains historical recovery logs. The
  updated service limits writes to its state directory. Existing installations
  need the updated scripts and unit to pick up these changes.
- A failed inventory write stops the timer before expiry reporting and
  returns status 74. An unavailable repository still permits independent
  reports. The timer writes escaped JSON display names and replaces invalid
  UTF-8 bytes with the Unicode replacement character.
- The daily settings check uses machine-readable records. Failed or
  incomplete checks preserve previous results and return a failure after
  independent reports run. The status command shows skipped repositories
  separately and flags unreadable reports. Update the producer and timer together.
- Local branch inventory includes hidden directories and skips directory
  symlinks. The settings check retains its existing discovery scope.
- Machine checks reject inherited Git routing settings and skip unsupported
  or ambiguous remotes. The timer reports worktree publication failures
  and stops without reusing an existing temporary file.
- The timer checks report fields before publication and refuses linked
  log and status files to protect historical recovery entries.
- A Linux supervisor bounds each reporting stage. Install the two sibling
  Python modules with the timer and reload the updated user unit. Snapshots
  use atomic replacement. Failed worktree checks retain the last report.
- The timer checks release and archive identities. Settings counts come
  from validated array lengths, including when JSON uses decimal notation.
- The timer checks for surviving group members before continuing. It logs
  missing worktree helpers and rejects duplicate releases, repeated archive
  entries and orphan registrations carrying recovery metadata.
- Partial or failed worktree discovery preserves prior reports. The publisher
  checks the displayed paths for conflicting release and archive identities.
  Timer integration tests require Linux and a supported Bash.
- The supervisor limits each captured report and its diagnostics to a
  combined 4 MiB. Local worktree checks disable Git transports and lazy
  fetching. Displayed archive names must distinguish different raw paths,
  including orphan registration parents.
- Expiry reporting requires a completed branch audit. The timer checks
  quarantine directories, checkout and recovery files before publishing
  expirable entries. Status reports unavailable settings when jq is missing.
- Scheduled audits check for Git even on empty scans. A configured
  origin without a fetch URL no longer interrupts other settings checks.
