## 2026-12-10 — fix(gates): the retained-review store stays bounded whatever the mtimes (#792)

- **`claude/scripts/review-receipt.py`**: `retain` ranked the record it had
  just written among the other records by mtime and then refused to delete it.
  When older records carried later mtimes (a clock moved back, or files copied
  in with future times), the new record landed in the deletion slice, nothing
  was deleted in its place, and the store grew past `RETAINED_REVIEWS`. The
  prune now leaves the new record out of the ranking and keeps only the newest
  `RETAINED_REVIEWS - 1` other records beside it, so the store holds at most
  `RETAINED_REVIEWS` records and the new one is always among them.
- Tests: `claude/scripts/tests/review-receipt.test.py` seeds a full store of
  records with equal future mtimes, retains a new output, and asserts the exact
  survivors: the new record plus every peer except the oldest by name.
