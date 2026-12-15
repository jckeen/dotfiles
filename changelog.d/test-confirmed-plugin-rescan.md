## 2026-12-14 — test: distinguish confirmed plugin mods from unverifiable hooks (#944)

- The cached plugin rescan test checks the confirmed list and rejects an
  unverifiable-only reminder for the same plugin.
