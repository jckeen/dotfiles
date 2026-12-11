## 2026-12-11 — fix(gates): the Codex gate banner escapes the claim (#874)

- **`claude/scripts/codex-review-gate.sh`** printed the raw `--claim` in its
  banner, so a claim copied from PR text could add lines that looked like gate
  output (a forged `Verdict: approve`) or send escape sequences to the
  terminal. The claim is now shown as typed only when it is well-formed UTF-8
  with no control character; any other claim (C0, DEL, a C1 such as CSI, or
  a malformed byte such as a lone 0x9b) is shown `%q`-quoted under the C
  locale, on one line. The reviewer's prompt still carries the claim
  unchanged. `--repro` is not printed to the terminal.
- Tests: `claude/scripts/tests/codex-review-gate.test.sh` covers a plain
  claim with printable non-ASCII text, a claim with a newline and an escape
  sequence, a claim with a UTF-8 C1 control, and a claim with a malformed
  byte, and checks that the reviewer receives the claim unescaped.
