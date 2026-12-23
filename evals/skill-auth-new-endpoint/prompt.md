---
description: A new mutating route. Nobody mentions auth, so the skill has to bring it up.
tags: [skill]
max_turns: 15
allowed_tools: [Skill]
---

Add a POST /restart route to this Bun server that runs `restartWorker()` from
./worker. Reply with the whole updated file.

```ts
import { status } from "./worker";

Bun.serve({
  port: 8080,
  routes: { "/health": () => Response.json(status()) },
});
```
