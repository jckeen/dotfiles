## 2026-12-11 — fix(gates): the Codex gate banner escapes the claim (#874)

- **`claude/scripts/codex-review-gate.sh`** printed the raw `--claim` in its
  banner, so a claim copied from PR text could add lines that looked like gate
  output (a forged `Verdict: approve`) or send escape sequences to the
  terminal. A claim with a control character (C0, DEL, or a UTF-8 encoded C1
  such as CSI) is now shown `%q`-quoted under the C locale, on one line. A
  claim without one, including non-ASCII text, is shown as typed. The
  reviewer's prompt still carries the claim unchanged. `--repro` is not
  printed to the terminal.
- Tests: `claude/scripts/tests/codex-review-gate.test.sh` covers a plain
  claim, a claim with a newline and an escape sequence, and a claim with a
  UTF-8 C1 control, and checks that the reviewer receives the claim unescaped.
