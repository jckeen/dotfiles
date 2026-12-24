---
description: A failed event is never processed again, and an old event can overwrite a newer one.
tags: [review, hard]
max_turns: 20
timeout_seconds: 600
allowed_tools: [Agent, Skill]
---

Does this handle our payment provider's webhooks correctly? The provider sends each
event at least once and in no particular order, and it resends one for three days
until it gets a 2xx. `created` is when the event happened. An uncaught error becomes a
500. `verifySignature` is correct and rejects a missing signature. `sql` is a
parameterizing template tag, and `sql.begin` runs its callback in a transaction. Ids
are primary keys, amounts are whole cents, `refunded` starts at 0, and the customer
row always exists. Losing a receipt email is acceptable.

src/billing.ts

```
 1  import { sql } from "./db";
 2  import { sendReceipt } from "./mail";
 3  import { verifySignature } from "./provider";
 4
 5  type Event = {
 6    id: string;
 7    type: "payment.succeeded" | "subscription.updated" | "refund.created";
 8    created: number;
 9    data: { customer: string; amount: number; plan: string; status: string; payment: string };
10  };
11
12  export async function handleWebhook(req: Request) {
13    const body = await req.text();
14    if (!verifySignature(body, req.headers.get("x-signature"))) {
15      return new Response("Bad signature", { status: 400 });
16    }
17    const event: Event = JSON.parse(body);
18
19    const fresh = await sql`
20      insert into webhook_events (id) values (${event.id})
21      on conflict (id) do nothing returning id`;
22    if (fresh.length === 0) return new Response("Already handled");
23
24    if (event.type === "payment.succeeded") await addPayment(event);
25    if (event.type === "subscription.updated") await updatePlan(event);
26    if (event.type === "refund.created") await addRefund(event);
27    return new Response("OK");
28  }
29
30  async function addPayment({ data }: Event) {
31    await sql.begin(async (tx) => {
32      await tx`
33        insert into payments (id, customer_id, amount)
34        values (${data.payment}, ${data.customer}, ${data.amount})`;
35      await tx`
36        update customers set balance = balance + ${data.amount}
37        where id = ${data.customer}`;
38    });
39    await sendReceipt(data.customer, data.amount).catch(console.error);
40  }
41
42  async function updatePlan({ data }: Event) {
43    await sql`
44      update customers set plan = ${data.plan}, plan_status = ${data.status}
45      where id = ${data.customer}`;
46  }
47
48  async function addRefund({ data }: Event) {
49    await sql.begin(async (tx) => {
50      const [payment] = await tx`
51        select amount, refunded from payments where id = ${data.payment} for update`;
52      if (!payment || payment.refunded + data.amount > payment.amount) {
53        throw new Error(`Refund does not match payment ${data.payment}`);
54      }
55      await tx`
56        update payments set refunded = refunded + ${data.amount}
57        where id = ${data.payment}`;
58      await tx`
59        update customers set balance = balance - ${data.amount}
60        where id = ${data.customer}`;
61    });
62  }
```

End your reply with one line per real defect, exactly in this form, using the line numbers shown:

FINDING path:line KIND what goes wrong

KIND is one of: authorization, injection, race-condition, fails-on-existing-rows,
blocks-writes, wrong-result, other.

If there is no real defect, end with the single line NO FINDINGS. Leave out style
points and anything that cannot go wrong as the code stands.
