## 2026-12-22 — fix: a faster launch check and a serial bash 3.2 build

- `check-skill-refs.sh` skips sentences that name no skill before it starts any
  process. It runs in the health check at every `cc` launch and took about 6
  seconds of it; it now takes under 1, with the same output.
- CI builds bash 3.2.57 without parallel make, whose makefiles can race on a
  cache miss (#863).
