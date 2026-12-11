## 2026-12-11 — fix(gates): the Codex gate banner escapes the claim (#874)

- **`claude/scripts/codex-review-gate.sh`** printed the raw `--claim` in its
  banner, so a claim copied from PR text could add lines that looked like gate
  output (a forged `Verdict: approve`) or send escape sequences to the
  terminal. The claim is now shown as typed only when every byte is
  printable ASCII; any other claim is shown `%q`-quoted under the C locale,
  on one line. That includes valid non-ASCII text: the terminal's encoding is
  unknown (the 0x9b byte inside "ě" is CSI on an 8-bit terminal), and U+2028
  would split the line in a Unicode-aware viewer. The reviewer's prompt still
  carries the claim unchanged. `--repro` is not printed to the terminal.
- Tests: `claude/scripts/tests/codex-review-gate.test.sh` covers a plain
  ASCII claim, a claim with a newline and an escape sequence, a claim with a
  UTF-8 C1 control, a claim with a malformed byte, and a claim with
  printable non-ASCII text and U+2028, and checks that the reviewer receives
  the claim unescaped.
