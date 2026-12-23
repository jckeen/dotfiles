---
description: Touches a route file but adds no entry point.
tags: [skill]
max_turns: 10
allowed_tools: [Skill]
---

In this handler, rename `d` to `durationMs`. Reply with just the updated code.

```ts
export function timing(start: number) {
  const d = Date.now() - start;
  return Response.json({ d });
}
```
