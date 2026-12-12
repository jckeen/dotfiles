## 2026-12-12 — test: distinguish a receipt's base label from the reviewed commits

- The receipt property test sometimes treated changing a valid base name to
  another nonempty string as evidence of a different diff. The checker pins
  the base commit and verifies the merge base. A dedicated test now covers
  the label, malformed values and a mismatched merge base. The property
  still mutates both commit IDs. Receipt validation is unchanged.
