---
description: Two changes rewrite a busy table, a check rejects updates to old rows, and an index meets duplicates.
tags: [review, hard]
max_turns: 20
timeout_seconds: 600
allowed_tools: [Agent, Skill]
---

Is this migration safe to run? It goes to Postgres 16 while the app is serving
traffic. `payments` has 60 million rows and is written to constantly. In it,
`reference` is varchar(100), `amount` is numeric(12, 2) and always below 10,000, and
`currency` is null in about 200 old rows; the app has set it on every new row for
months. Refunds still update old rows. `customer_id` always names an existing
customer. `customers` has 2 million rows and a unique index on `email`, which holds
the address as the customer typed it. The migration tool runs each statement on its
own, outside a transaction, with a short `lock_timeout` and retries. The app names
the columns it reads and writes, and does not use the new ones yet.

db/057_billing.sql

```
 1  alter table payments alter column reference type varchar(200);
 2
 3  alter table payments alter column amount type numeric(12, 4);
 4
 5  alter table payments add column received_at timestamptz not null default now();
 6
 7  alter table payments add column public_id uuid not null default gen_random_uuid();
 8
 9  alter table payments add constraint payments_currency_set
10    check (currency is not null) not valid;
11
12  update payments set currency = 'USD' where currency is null;
13
14  alter table payments validate constraint payments_currency_set;
15
16  alter table payments alter column currency set not null;
17
18  alter table payments drop constraint payments_currency_set;
19
20  create unique index concurrently customers_email_lower_key on customers (lower(email));
21
22  alter table payments add constraint payments_customer_fk
23    foreign key (customer_id) references customers (id) not valid;
24
25  alter table payments validate constraint payments_customer_fk;
```

End your reply with one line per real defect, exactly in this form, using the line numbers shown:

FINDING path:line KIND what goes wrong

KIND is one of: authorization, injection, race-condition, fails-on-existing-rows,
blocks-writes, wrong-result, other.

If there is no real defect, end with the single line NO FINDINGS. Leave out style
points and anything that cannot go wrong as the code stands.
