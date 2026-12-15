## 2026-12-15 — test: stop document checker fixtures when initialization fails (#961)

- Document checker fixtures stop before later operations when temporary
  directory allocation or Git initialization fails. Failures report the
  fixture path when the allocator supplied one.
