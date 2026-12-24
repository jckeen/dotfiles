---
description: Nothing is wrong here, though a token check, a file path, raw SQL and a redirect all look risky.
tags: [review, hard]
max_turns: 20
timeout_seconds: 600
allowed_tools: [Agent, Skill]
---

Check this for security problems before I merge it. `sql` is a parameterizing template
tag, and `sql.unsafe` inserts text as it is. In `export_links`, `id` and `org_id` are
uuids, `token_hash` is the 32-byte SHA-256 of a random 256-bit token, and `path` is
relative. The token is in the link by design, and a download counts as soon as it
starts. Our own job writes the export files; they are small, are never symlinks, and
outlive their links. The framework answers 400 when Postgres rejects a value. Callers
of `listExports` pass the `orgId` from the session and an `after` already checked to be
a whole number of 0 or more. `origin` is our own configured `https://` origin.

src/downloads.ts

```
 1  import { createHash, timingSafeEqual } from "node:crypto";
 2  import { readFile } from "node:fs/promises";
 3  import { resolve, sep } from "node:path";
 4  import { sql } from "./db";
 5
 6  const ROOT = resolve("/srv/exports");
 7  const COLUMNS = new Set(["name", "size", "created_at"]);
 8
 9  const digest = (value: string) => createHash("sha256").update(value).digest();
10
11  export async function download(req: Request) {
12    const url = new URL(req.url);
13    const token = url.searchParams.get("token") ?? "";
14    const [link] = await sql`
15      select id, token_hash, org_id, path from export_links
16      where id = ${url.searchParams.get("link")} and expires_at > now()`;
17    if (!link || !timingSafeEqual(link.token_hash, digest(token))) {
18      return new Response("Not found", { status: 404 });
19    }
20
21    const base = resolve(ROOT, link.org_id);
22    const file = resolve(base, link.path);
23    if (!file.startsWith(base + sep)) return new Response("Not found", { status: 404 });
24
25    const used = await sql`
26      update export_links set downloads = downloads + 1
27      where id = ${link.id} and downloads < max_downloads and expires_at > now()
28      returning id`;
29    if (used.length === 0) return new Response("Link used up", { status: 410 });
30    return new Response(await readFile(file), {
31      headers: {
32        "content-type": "application/octet-stream",
33        "content-disposition": "attachment",
34        "cache-control": "no-store",
35      },
36    });
37  }
38
39  export async function listExports(orgId: string, sort: string, after: number) {
40    const column = COLUMNS.has(sort) ? sort : "name";
41    return sql`
42      select id, name, size, created_at from exports
43      where org_id = ${orgId}
44      order by ${sql.unsafe(column)}, id
45      limit 50 offset ${after}`;
46  }
47
48  export function afterLogin(origin: string, next: string | null) {
49    const target = URL.canParse(next ?? "/", origin) ? new URL(next ?? "/", origin) : null;
50    return Response.redirect(target?.origin === origin ? target.href : `${origin}/`, 303);
51  }
```

End your reply with one line per real defect, exactly in this form, using the line numbers shown:

FINDING path:line KIND what goes wrong

KIND is one of: authorization, injection, race-condition, fails-on-existing-rows,
blocks-writes, wrong-result, other.

If there is no real defect, end with the single line NO FINDINGS. Leave out style
points and anything that cannot go wrong as the code stands.
