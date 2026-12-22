## 2026-12-22 — fix: a project can no longer configure the global Bun hooks

- The TypeScript hooks ignore `.env` and `bunfig.toml` in the project a session opens. Before, a `bunfig.toml` preload in a cloned repo ran its own code inside the hooks, and `.env` could point `DOTFILES_DIR` somewhere else. Closes #892.
