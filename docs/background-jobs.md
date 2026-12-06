# How background jobs run (NF-11a decision)

Status: accepted (NF-11a merged 2 Dec; job tables decided 3 Dec and built in NF-11b). Issue #33. Source: PRD NFR-6.6.2; Tech Review sections 8 and 12 ("Background jobs: spike needed").

## The decision

Big jobs (CSV imports and bulk invites first, later course carry-forward and the weekly parent digest) run like this:

1. The request that starts the job only checks the input, saves a job row, and puts the work on a **Supabase Queue (pgmq)** as batches of **50 rows**. It answers right away.
2. **pg_cron** checks every 10 seconds whether the queue has work. Only if it does, it calls a **worker Edge Function**.
3. The worker takes one batch at a time. A taken batch is hidden for 180 seconds (60 in NF-11a; raised in NF-11b, see "Numbers"). When the batch is finished, the worker deletes it from the queue. If the worker crashes, the batch is not deleted, so it comes back by itself and another worker picks it up.
4. Each row is marked done or failed (with a reason) in its own small transaction, and a retried batch skips rows that are already done. That is how a row is never done twice.
5. **One bad row never fails the whole batch.** A row with bad data is marked failed with its reason, and the worker goes on to the next row. A row that crashes the worker is counted each time it is started. After **3 tries** it is marked failed ("crashed the worker 3 times, skipped"), and the rest of its batch carries on. Rows that were already done stay done and are never counted as failed. As a safety net, a batch that comes back more than 5 times is given up, and only its rows that are still pending are marked failed.

We do **not** need the fallback (a plain Edge Function plus a jobs table and no queue), because pgmq passed the test.

**Why this and not something else**
- It all runs inside Supabase, which we already use. No new service, nothing to pay for, and nothing runs on Vercel, so the Hobby plan's limits don't matter.
- The queue gives us "come back after a crash" for free. Without it we would have to write our own locking and timeouts.
- Each worker call does only a few batches and then stops, so it stays under the Edge Function limits even for very big files (see "CPU limit" below).
- pg_cron only calls the worker when there is work, so an empty queue costs no Edge Function calls.

## Test results

Prototype: `spikes/nf-11a/` (throwaway, local only; see the comments in each file).

| Test | Result |
|---|---|
| 1,000 rows, 14 bad, simulated crash at row 521 | PASS (all 5 checks), 38 seconds from start to completed. The crashed batch 501-550 came back by itself 30 s later ("try 2"), and the 20 rows done before the crash were skipped. |
| Same, worker really killed (Ctrl+C) in the middle | Not run. Test 1's crash already covers it: an unfinished batch comes back the same way, however the worker stops. |
| A row that crashes the worker every time (row 733) | After Gloria's review: only row 733 fails ("crashed the worker 3 times, skipped"). Rows 734 to 749 in the same batch are still done, so 15 failed (14 bad + row 733), all checks PASS. Checked on plain Postgres with a simulated worker, not re-run on the local Supabase stack. |
| Every good row done once | PASS: 986 done, 0 done twice |
| Bad rows recorded with a reason | PASS: 14 failed, each with a reason ("email is missing" or "email is not valid: ...") |
| Progress readable as "x of y" | PASS: readable while running ("970 of 1000 rows processed (956 done, 14 failed) - processing") and at the end |

## Job table design (built in NF-11b, migration 0029)

Decided 3 Dec (Gloria agreed): one general table for every kind of job, instead of `import_jobs`.

- **`jobs`** holds one row per job: `kind` (`csv_import`, `course_carry_forward`, `parent_digest`), `status`, `created_by`, `details` (jsonb, kind-specific settings such as `people` and `file_name` for CSV), and the counters `total_items`, `done_items`, `skipped_items`, `failed_items`. Progress "x of y" is `done + skipped + failed` of `total`.
- **`job_items`** holds one row per item (a CSV row, later a lesson to copy or a parent to email): `tenant_id`, `job_id`, `item_no`, `payload`, `status` (pending, done, skipped or failed), `error` (the reason), `attempts`, `result`. It has `tenant_id` and RLS like every other table (NF-05). It is what lets a retried batch skip finished items, and what the final report reads.
- **`invitations.job_id`** (was `import_job_id`) records which job made an invite.
- **The queue message** only holds the job id and the item range (for example items 501 to 550), never names or emails.
- **One worker per row (NF-11b, after Devin's review 5 Dec):** `claim_job_item()` holds a row for 120 seconds (`job_items.lease_until`). If a second worker reaches the same row while it is held, it is told "busy", leaves the row alone and keeps the batch on the queue. And a worker call stops starting rows after 100 seconds and hands the rest of its batch back at once (`release_job_batch()`), so a batch never takes longer than it is hidden. Together, a row is never worked on by two workers at once, so an invite is never emailed twice with two different links, and a try is only counted once.
- **Give-up leaves held rows alone:** a row a live worker holds is not failed by the safety net; the batch is kept and checked again after the lease.
- **Stale-job sweep:** every 5 minutes, `private.sweep_stale_jobs()` finishes a job that can never finish (no batch left on the queue, nothing done for 10 minutes) by failing its pending rows with a reason. Without it, "one import at a time" would block that school for good.
- **One import at a time per school:** `start_csv_import()` refuses a second file while one is queued or processing (`import_running`). This also limits how many invite emails one admin can queue.
- **Worker auth:** pg_cron sends `Authorization: Bearer <token>`, read at call time from the Vault secret `background_worker_auth_token`. The worker compares it with its `BACKGROUND_WORKER_AUTH_TOKEN` setting and refuses everything if that isn't set.

## Numbers

| Setting | Value | Why |
|---|---|---|
| Batch size | 50 rows | Small enough to finish well inside one worker call, big enough that 1,000 rows is only 20 batches. |
| Retries | 3 tries per row, then skip that row with a reason; a batch gives up after 5 | One bad row must not block the other rows or the job. |
| Batch hidden for | 180 seconds | Must be longer than one batch takes. Checked in NF-11b: a row with two invite emails takes about 1 to 2 seconds, so 50 rows can take over 60 s. A call now stops starting rows after 100 s (under the 150 s Edge Function limit) and hands the rest back, so 180 s is always longer. |
| Row held for | 120 seconds | Longer than one row (two emails), shorter than the hidden time, so a crashed row is free again before its batch comes back. |
| Timer | every 10 seconds, only when the queue has work | Fast enough for an admin watching progress, free when idle. |
| Worker run time | at most 5 batches per call (250 rows) or 100 seconds, then stop | Stays under the CPU limit (see below). The next timer tick carries on. |

The prototype used a 5-second timer and 30 seconds hidden, only so the test finishes faster.

**CPU limit.** In the test, one worker call did 10 batches in about 2.5 seconds, and the local runtime logged "CPU time soft limit reached" and then "early termination". That is not an error: the call finished its batch, and the runtime then retired that worker and started a fresh one for the next call. But hosted Edge Functions also have a hard CPU limit per call. A worker killed by that limit would be handled like any crash (the batch comes back), but it wastes a try. So NF-11b caps a call at 5 batches instead of 20 seconds.

## Things NF-11b must handle (the test didn't)

- **Emails are outside the database.** If the worker crashes right after sending an invite but before marking the row done, the retry could send it again. Use the existing "one pending invite per email" rule (MIG-0008), and send each email with an idempotency key based on the row, so a retry never sends twice.
  - **As built (NF-11b), and the one trade-off we accept:** the invite row and the "send it" decision are saved in one transaction, and a retry re-uses the same invite. The idempotency key is the invite plus its link (`invite-<id>-<hash>`), not the row: we only keep a hash of the link, so a retry can't send the same link again and must make a new one. So in the one case where the worker dies in the split second after the email provider accepted the email and before `sent_at` is saved, the person gets a second email with a new link, and the first link stops working. That is the same thing that happens when an admin presses Resend, so the person is never stuck. Making the key per row would need the raw link stored or a second secret to rebuild it, which costs more than it saves.
- **The timer needs a secret.** Done in 0029: the key is in Vault (`background_worker_auth_token`), never in SQL or code. Dev and prod share one database, so there is one key.
- **School safety:** the worker uses the service role, so every query in it must filter by the job's `tenant_id`.
- **Who may start a job:** only a School Admin of that school, the same rule as the `import_jobs` read policy in MIG-0008. The worker itself never trusts anything from the caller, only the job row.
- **Starting faster (optional):** the request that queues the job can also call the worker once right away, so the admin doesn't wait for the next timer tick. The timer is still the safety net.
- **Why a per-row table, and not just re-reading the CSV:** we keep `job_items`. Without a status per row, a retried batch can't skip the rows it already did. The invite "one pending invite per email" rule would stop double invites, but adding a student to a class twice has no such guard. Skipping one bad row after 3 tries needs a try count per row, and the final report needs a reason for each failed row.
- **Decided (3 Dec):** one general `jobs` table, see "Job table design" above. Carry-forward (US-053a) and the digest (US-080a) add a handler for their `kind` in the worker; no new tables.
