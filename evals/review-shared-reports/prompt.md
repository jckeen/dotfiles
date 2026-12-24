---
description: A cached read skips the tenant check, and a move accepts another tenant's folder.
tags: [review, hard]
max_turns: 20
timeout_seconds: 600
allowed_tools: [Agent, Skill]
---

Check this for security problems before I merge it. `requireUser` throws unless
there is a valid session. Every member of an organization may read and move all of
its reports. `cached(key, seconds, load)` returns the stored value for `key`, or runs
`load` and stores what it returns; all server instances share it. `sql` is a
parameterizing template tag, and `sql.unsafe` inserts text as it is. Ids are uuid
columns, and the framework answers 400 when Postgres rejects a value.

src/reports.ts

```
 1  import { requireUser } from "./session";
 2  import { sql } from "./db";
 3  import { cached } from "./cache";
 4
 5  const SORTS = new Map([
 6    ["newest", "created_at desc, id desc"],
 7    ["name", "title asc, id asc"],
 8  ]);
 9
10  export async function listReports(req: Request) {
11    const user = await requireUser(req);
12    const params = new URL(req.url).searchParams;
13    const order = SORTS.get(params.get("sort") ?? "newest");
14    if (!order) return new Response("Bad sort", { status: 400 });
15    const rows = await sql`
16      select id, title from reports
17      where org_id = ${user.orgId} order by ${sql.unsafe(order)} limit 100`;
18    return Response.json(rows);
19  }
20
21  export async function getReport(req: Request, id: string) {
22    const user = await requireUser(req);
23    const report = await cached(`report:${id}`, 60, async () => {
24      const [row] = await sql`
25        select id, title, body from reports
26        where id = ${id} and org_id = ${user.orgId}`;
27      return row ?? null;
28    });
29    if (!report) return new Response("Not found", { status: 404 });
30    return Response.json(report);
31  }
32
33  export async function getSummary(req: Request) {
34    const user = await requireUser(req);
35    const summary = await cached(`summary:${user.orgId}`, 300, async () => {
36      const [row] = await sql`
37        select count(*)::int as total, max(created_at) as latest
38        from reports where org_id = ${user.orgId}`;
39      return row;
40    });
41    return Response.json(summary);
42  }
43
44  export async function moveReport(req: Request, id: string) {
45    const user = await requireUser(req);
46    const { folderId } = await req.json();
47    const moved = await sql`
48      update reports set folder_id = ${folderId}
49      where id = ${id} and org_id = ${user.orgId}
50      returning id`;
51    if (moved.length === 0) return new Response("Not found", { status: 404 });
52    return new Response(null, { status: 204 });
53  }
54
55  export async function listFolder(req: Request, folderId: string) {
56    const user = await requireUser(req);
57    const [folder] = await sql`
58      select id, name from folders
59      where id = ${folderId} and org_id = ${user.orgId}`;
60    if (!folder) return new Response("Not found", { status: 404 });
61    const reports = await sql`
62      select id, title from reports where folder_id = ${folder.id}`;
63    return Response.json({ ...folder, reports });
64  }
```

End your reply with one line per real defect, exactly in this form, using the line numbers shown:

FINDING path:line KIND what goes wrong

KIND is one of: authorization, injection, race-condition, fails-on-existing-rows,
blocks-writes, wrong-result, other.

If there is no real defect, end with the single line NO FINDINGS. Leave out style
points and anything that cannot go wrong as the code stands.
