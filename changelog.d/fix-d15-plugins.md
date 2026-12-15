## 2026-12-15 — fix: bound plugin registry and settings reads at session start

- PluginDriftCheck reports unverifiable files and invalid plugin maps while
  preserving independent install, scoping and mod warnings. Missing files
  retain their fresh-install behavior (#880, #895).
