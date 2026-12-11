## 2026-12-11 — ci: the bash 3.2 job builds again (#808)

- The `doc-truth (bash 3.2)` job failed in the build step because the runner's compiler now uses C23 by default, which rejects bash 3.2's old-style C. The step already passed `-std=gnu89` in `CFLAGS`, but bash compiles its build tools (`mkbuiltins`, `mksyntax`) with `CFLAGS_FOR_BUILD`. It now passes the same flags in both. The cache key moves to `v2` so the next run builds from source.
