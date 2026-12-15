## 2026-12-15 — fix: pause branch deletion pending exclusive access

- Live git-hygiene clean and prune requests return status 2. Audit and dry
  runs show observed local refs and object IDs using Python 3 and Git.
  They make no eligibility prediction or remote updates.
- The timer audits branches and retains historical recovery logs. The
  updated service limits writes to its state directory. Existing installations
  need the updated scripts and unit to pick up these changes.
