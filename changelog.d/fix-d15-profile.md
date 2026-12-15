## 2026-12-15 — fix: flag an uncertain plugin profile when subprocess variables are scrubbed

- PluginDriftCheck warns when the scrub flag makes the active profile
  uncertain. It keeps reporting default and project mod evidence without
  applying the allowlist or suggesting plugin changes. A change in that
  flag’s effective state triggers a prompt rescan (#869).
