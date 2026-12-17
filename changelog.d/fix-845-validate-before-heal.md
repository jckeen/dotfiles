## 2026-12-16 — fix: validate the development directory before Claude repairs

- Reject a relative `DOTFILES_DEV_DIR` before `check-claude.sh --heal` can retire
  historical links. Test that the same links survive refusal and are retired
  when the override is valid (#845).
