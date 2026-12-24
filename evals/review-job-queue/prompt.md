---
description: A count checked inside one statement still races, and one of three updates ignores who holds the job.
tags: [review, hard]
max_turns: 20
timeout_seconds: 600
allowed_tools: [Agent, Skill]
---

Is this job queue safe to run on several servers at once? They share one Postgres
database at the default isolation level. `sql` is a parameterizing template tag, and
each call is its own transaction. An organization must never add a job while it
already has 100 queued; a retry may take it over that. A worker runs one job at a
time, sends a heartbeat every 30 seconds, and drops its job when `heartbeat` or
`complete` returns false. Every worker process gets a new `workerId`. A job whose
worker died is meant to be claimed again, however often that happens.

src/jobs.ts

```
 1  import { sql } from "./db";
 2
 3  const LEASE = "2 minutes";
 4
 5  export async function enqueue(orgId: string, payload: string) {
 6    const added = await sql`
 7      insert into jobs (org_id, payload, status)
 8      select ${orgId}, ${payload}, 'queued'
 9      where (select count(*) from jobs
10             where org_id = ${orgId} and status = 'queued') < 100
11      returning id`;
12    if (added.length === 0) throw new Error("Queue is full");
13    return added[0].id;
14  }
15
16  export async function claim(workerId: string) {
17    const [job] = await sql`
18      update jobs set status = 'running', worker_id = ${workerId},
19        lease_until = now() + ${LEASE}::interval, attempts = attempts + 1
20      where id = (
21        select id from jobs
22        where status = 'queued' or (status = 'running' and lease_until < now())
23        order by id limit 1
24        for update skip locked)
25      returning id, payload, attempts`;
26    return job ?? null;
27  }
28
29  export async function heartbeat(id: string, workerId: string) {
30    const kept = await sql`
31      update jobs set lease_until = now() + ${LEASE}::interval
32      where id = ${id} and worker_id = ${workerId} and status = 'running'
33      returning id`;
34    return kept.length === 1;
35  }
36
37  export async function complete(id: string, workerId: string, result: string) {
38    const done = await sql`
39      update jobs set status = 'done', result = ${result}
40      where id = ${id} and worker_id = ${workerId} and status = 'running'
41      returning id`;
42    return done.length === 1;
43  }
44
45  export async function fail(id: string, error: string) {
46    await sql`
47      update jobs set last_error = ${error}, worker_id = null, lease_until = null,
48        status = case when attempts >= 5 then 'dead' else 'queued' end
49      where id = ${id} and status = 'running'`;
50  }
51
52  export async function useQuota(orgId: string) {
53    const used = await sql`
54      update orgs set runs_used = runs_used + 1
55      where id = ${orgId} and runs_used < runs_limit
56      returning id`;
57    return used.length === 1;
58  }
```

End your reply with one line per real defect, exactly in this form, using the line numbers shown:

FINDING path:line KIND what goes wrong

KIND is one of: authorization, injection, race-condition, fails-on-existing-rows,
blocks-writes, wrong-result, other.

If there is no real defect, end with the single line NO FINDINGS. Leave out style
points and anything that cannot go wrong as the code stands.
