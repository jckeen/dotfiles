## 2026-12-12 — fix: correct commit rewording advice (#854)

- When a commit subject fails the format check, the checker now asks you to
  reword the listed commits on your topic branch. The previous advice passed
  the entire revision range to `git rebase -i`, which expects an upstream commit.
