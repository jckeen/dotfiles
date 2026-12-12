## 2026-12-12 — test: stop review gate tests on temporary directory failures (#916)

- The Codex and Antigravity review gate suites now exit when `mktemp -d`
  fails. An empty fixture path could make `git -C ""` initialize or change
  the caller's checkout. The Codex suite also stops if it cannot resolve
  the physical path of its temporary shim directory.
