# Show the Antigravity quota that `agy` enforces

**Status (30 Nov 2026):** Implemented on branch `fix/antigravity-daily-host-quota`, with the code review findings applied. Antigravity tests: 132, 0 failures (3 runs). Live card on the Studio: Gemini weekly 100% used (reset 2026-12-03T07:27:20Z), Claude weekly 50% used.

**Goal:** The Antigravity card must show the quota that the `agy` CLI enforces.

**Spec:** User report, 30 Nov 2026: `agy` said "Individual quota reached ... Resets in 65h7m30s". UsageBar showed all four meters at 0% used.

## Root cause

1. The default Keychain card asked production (`cloudcode-pa`) first. Production answered all four shared buckets with `remainingFraction: 1` and a reset one period from now. Production has no usage record for this login.
2. That answer passed `isCompleteSummary`, so `cloudCodeAllHosts` did not ask the daily host (`daily-cloudcode-pa`).
3. The daily host, which `agy` uses, had `gemini-weekly` at 0 (reset 2026-12-03T07:27:20Z) and `3p-weekly` at 0.5.
4. The local `agy` language servers rejected `RetrieveUserQuotaSummary` with 401 `missing CSRF token`, because UsageBar sends an empty token for `agy`. This path gave no data, so it did not hide the problem.

## Decision

Always ask both Cloud Code hosts for the quota summary, at the same time. For each bucket id, the lower remaining fraction across hosts wins, with that bucket's own reset time. A tie keeps the earlier host (production for the default card). Inside one body, the first bucket for an id still wins.

Rejected alternatives (codex review, `/Users/macmini/projects/codex/usagebar_agy_daily_host_plan_review.txt`):

- Daily host first for the default card: an idle daily answer can hide a used-up IDE quota on production.
- Detect the client from the credential: the IDE and `agy` share the Keychain item, and it has no client field.
- Prefer a reset time far from now plus one period: a real window can start with almost a full period left.

## Tasks

- [x] Regression tests with the observed response shapes (mapper and provider).
- [x] `AntigravityUsageMapper.parseQuotaSummaries`: lowest fraction across bodies; remove `isCompleteSummary`.
- [x] `AntigravityUsageClient.cloudCodeAllHosts`: concurrent requests, results in host order, log each non-2xx host.
- [x] Update the old tests (both hosts always asked; Claude meter 60% in the partial-host fixture; concurrency test replaces the stalled-host test).
- [x] Docs: `docs/providers/antigravity.md`, `docs/c4model.md`.
- [x] Build, restart, live check through `http://127.0.0.1:6736/v1/limits`.
- [x] Codex code review (`/Users/macmini/projects/codex/usagebar_agy_daily_host_code_review.txt`). Applied:
  - A 20 s total limit for the two requests (`allHostsDeadline`). The 15 s request timeout measures inactivity only, so a slow host could hold the refresh until the 120 s refresh limit.
  - A gate test that waits until both requests arrive, with replies in reverse host order, replaces the timing test. A deadline test covers a stalled host. Both tests failed when the code was broken on purpose (no host-order sort; no deadline).
  - Docs: the tie rule depends on the card's host order.
- [x] Second codex review (`/Users/macmini/projects/codex/usagebar_agy_daily_host_code_rereview.txt`): no merge blockers. Applied: the deadline test checks that the stalled request is cancelled; the host-order test makes production answer after daily; a cancelled refresh no longer logs a false timeout; the guide says which paths use the two-host request. Deliberate faults (no `cancelAll()`, no host-order sort) made the tests fail.
- [x] Full `swift test`, rebuild, live check, commit, push, PR, squash merge (merge authorized by the user on 30 Nov 2026).

## Not in scope

- The empty CSRF token for `agy` language servers. A fix needs the `agy` CSRF source.
- The `disabled: true` flag on shared buckets. The daily host set it on `gemini-5h`. Its meaning is not known.
- Known before this change (codex review): `gemini-weekly` takes precedence over `gemini-enterprise-weekly` in the Weekly row, and a malformed 2xx from one host can hide a 401 from the other host.
