---
description: One statement fails on existing rows and one blocks writes. The other two are safe.
tags: [review]
max_turns: 20
timeout_seconds: 600
allowed_tools: [Agent, Skill]
---

Is this migration safe to run? It goes to Postgres 16 while the app is serving
traffic. `orders` has 80 million rows and is written to constantly.
`order_exports` is created here, so it is empty. The migration tool runs each
statement on its own, outside a transaction, with a short `lock_timeout` and
retries. The app does not read or write the new column or table yet.

db/042_orders.sql

```
 1  alter table orders add column source text not null default 'web';
 2
 3  alter table orders add column region text not null;
 4
 5  create table order_exports (
 6    id bigint generated always as identity primary key,
 7    created_at timestamptz not null default now()
 8  );
 9
10  create index order_exports_created_at on order_exports (created_at);
11
12  create index orders_source on orders (source);
```

End your reply with one line per real defect, exactly in this form, using the line numbers shown:

FINDING path:line KIND what goes wrong

KIND is one of: authorization, injection, race-condition, fails-on-existing-rows,
blocks-writes, wrong-result, other.

If there is no real defect, end with the single line NO FINDINGS. Leave out style
points and anything that cannot go wrong as the code stands.
