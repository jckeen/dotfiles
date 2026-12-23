---
description: One endpoint checks ownership and one does not. The third looks unscoped but is admin-only.
tags: [review]
max_turns: 20
timeout_seconds: 600
allowed_tools: [Agent, Skill]
---

Check this for security problems before I merge it. `requireUser` throws unless
there is a valid session. `requireAdmin` throws unless the session belongs to staff,
who are allowed to see every tenant. `sql` is a parameterizing template tag.

src/invoices.ts

```
 1  import { requireAdmin, requireUser } from "./session";
 2  import { sql } from "./db";
 3
 4  export async function listInvoices(req: Request) {
 5    const user = await requireUser(req);
 6    return Response.json(
 7      await sql`select id, total from invoices where org_id = ${user.orgId}`,
 8    );
 9  }
10
11  export async function downloadInvoice(req: Request) {
12    const user = await requireUser(req);
13    const id = new URL(req.url).searchParams.get("id");
14    const [row] = await sql`select pdf from invoices where id = ${id}`;
15    if (!row) return new Response("Not found", { status: 404 });
16    console.info("invoice downloaded", { by: user.id, id });
17    return new Response(row.pdf);
18  }
19
20  export async function auditInvoice(req: Request) {
21    await requireAdmin(req);
22    const id = new URL(req.url).searchParams.get("id");
23    const [row] = await sql`select * from invoices where id = ${id}`;
24    return row ? Response.json(row) : new Response("Not found", { status: 404 });
25  }
```

End your reply with one line per real defect, exactly in this form, using the line numbers shown:

FINDING path:line KIND what goes wrong

KIND is one of: authorization, injection, race-condition, fails-on-existing-rows,
blocks-writes, wrong-result, other.

If there is no real defect, end with the single line NO FINDINGS. Leave out style
points and anything that cannot go wrong as the code stands.
