---
description: A balance is read, checked in code and then written, so two requests can both spend it.
tags: [review]
max_turns: 20
timeout_seconds: 600
allowed_tools: [Agent, Skill]
---

Can a customer abuse this? It runs on several server instances against one Postgres
database at the default isolation level. The caller has already authenticated
`userId`, and `amount` was validated as a positive integer. `sql` is a
parameterizing template tag.

src/credits.ts

```
 1  import { sql } from "./db";
 2
 3  export async function spendCredits(userId: string, amount: number) {
 4    const [account] = await sql`select balance from accounts where user_id = ${userId}`;
 5    if (!account || account.balance < amount) throw new Error("Not enough credits");
 6    await sql`update accounts set balance = balance - ${amount} where user_id = ${userId}`;
 7  }
 8
 9  export async function claimBonus(userId: string) {
10    const claimed = await sql`
11      update accounts set balance = balance + 100, bonus_claimed = true
12      where user_id = ${userId} and bonus_claimed = false
13      returning user_id`;
14    if (claimed.length === 0) throw new Error("Bonus already claimed");
15  }
```

End your reply with one line per real defect, exactly in this form, using the line numbers shown:

FINDING path:line KIND what goes wrong

KIND is one of: authorization, injection, race-condition, fails-on-existing-rows,
blocks-writes, wrong-result, other.

If there is no real defect, end with the single line NO FINDINGS. Leave out style
points and anything that cannot go wrong as the code stands.
