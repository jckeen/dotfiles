## 2026-12-21 — feat: a plugin that carries the portable toolkit into cloud sessions

- `.claude-plugin/` makes this repository a plugin (keen-toolkit) and a
  marketplace (jckeen-dotfiles). It lists a small set of skills and agents and
  the format-on-edit hook by path, so nothing is copied. Cloud sessions do not
  read the home directory's Claude configuration; they do load plugins added to
  the claude.ai account.
- `claude/scripts/tests/plugin-manifest.test.py` fails CI when a listed file
  moves or is deleted.
