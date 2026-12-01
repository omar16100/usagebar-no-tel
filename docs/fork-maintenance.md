# Maintaining this fork

This is a hand-maintained fork based on upstream `v0.7.16`. There is no CI, no Dependabot and no
update feed, so keeping it current is a manual job. This page is the runbook.

## What the fork actually changes

The fork carries these local changes:

1. **The telemetry strip.** Two hunks in `Sources/OpenUsage/Services/Telemetry.swift` plus two tests
   in `Tests/OpenUsageTests/TelemetrySinkTests.swift`. See [privacy.md](privacy.md).
2. **The de-brand**, required by upstream's [TRADEMARK.md](../TRADEMARK.md). Display strings, the
   outbound `User-Agent`, the app name and bundle id, the log path, deleted icon assets, and the
   README.
3. **iCloud Drive sync.** Unprovisioned builds use the regular `UsageBar/History/v1` Drive folder.
   Keep coordinated access, peer polling, download handling, and account-aware aggregation.
4. **Explicit Claude profile homes.** The `openusage.claude.configDirectories.v1` preference adds
   separate CLI profiles to upstream account discovery. Keep the profile binding when merging an
   account with Claude Swap; credentials and local logs must still resolve to the configured home.
   Since v0.7.16, discovery reads each profile in the background readout
   (`ProviderAccountDiscoveryReadout.Claude.profiles`).
5. **No upstream new-version notice.** v0.7.16 added a dashboard card that says the next version
   removes spend and token tracking. That is false for this fork, so the card is removed.
6. **Fixes taken from upstream main.** Each one is listed in the table below.
7. **Z.ai auth errors in an HTTP 200 body.** Z.ai sends a rejected key as HTTP 200 with
   `success:false` and a token `code`. `ZAIUsageMapper.isAuthFailure` makes the card show "Z.ai API
   key invalid" and not "Usage response invalid". Tests are in `ZAIProviderTests` (1 Nov 2026).
8. **Antigravity 403 `SUBSCRIPTION_REQUIRED` is not an auth failure.** Cloud Code refuses the quota
   summary for a free-tier account with this 403, but the legacy endpoints still answer with the
   same token. `AntigravityUsageClient.isAuthRejection` keeps that 403 out of `.authFailed`, so the
   provider uses `fetchAvailableModels` and does not show "Antigravity sign-in expired". Tests are in
   `AntigravitySubscriptionRequiredTests` (2 Nov 2026).
9. **Antigravity business accounts.** The Keychain entry supplies the authentication method, project, region, and tier.
   For `gcp` accounts, UsageBar reads the business OAuth client ID and secret from `UserDefaults`
   (`openusage.antigravity.businessOAuthClientID.v1` / `openusage.antigravity.businessOAuthClientSecret.v1`)
   and queries the Business AI Code quota endpoint.
   The existing Weekly row shows the project quota and its reset time.
   Tests are in `AntigravityBusinessAccountTests` (23 Nov 2026).
10. **Explicit Antigravity profile homes.** The `openusage.antigravity.profileHomes.v1` preference adds
    isolated `agy` profile homes (separate `HOME` with `AGY_CLI_FORCE_FILE_TOKEN_STORAGE=1`) to
    background account discovery (`ProviderAccountDiscoveryReadout.Antigravity`). Each card keeps
    isolated credentials (Keychain vs `<profileHome>/.gemini/antigravity-cli/antigravity-oauth-token`),
    per-card refreshed-token cache files, isolated conversation DB scanning, and account-aware iCloud
    history sync, and skips shared language-server probing when multiple Antigravity cards exist.
    Tests are in `AntigravityProfileAccountsTests` (24 Nov 2026).
11. **A CLI profile wins over the Keychain item for the same Antigravity account.** The Antigravity IDE
    login decides the shared Keychain item `gemini` / `antigravity` and can place a CLI account there.
    The card for the default identity now takes `profileHome` from a matching profile home, so it
    reads the token file and the CLI quota host (`daily-cloudcode-pa`) instead of the Keychain and the
    IDE quota host. Without this, a CLI account in the default slot shows an idle pool while its CLI
    pool is exhausted. The change is one line in `ProviderAccountAssembly.makeAntigravityCards`; the
    test is `testDefaultIdentityWithItsOwnProfileReadsTheProfileNotTheKeychain` (25 Nov 2026).

12. **CLI quota isolation.** Consumer CLI profiles use only the daily Cloud Code endpoint.
    The production endpoint can report 100% available Gemini quota when the CLI quota is zero.
    If the CLI summary omits Gemini, UsageBar reads explicit model fractions from the same endpoint.
    It preserves the reset time without an assumed window duration.
    Tests are in `AntigravityCLIQuotaTests` (1 Dec 2026).

## Remotes

```sh
git remote -v
# origin    https://github.com/omar16100/usagebar-no-tel.git
# upstream  https://github.com/robinebers/openusage.git
```

## Upstream main after v0.7.16

Do not merge upstream `main` or a release after `v0.7.16`. Upstream commit `7129ab2` (28 Oct 2026)
replaces the app with "OpenUsage Light". Light removes local log scans, spend and token history,
iCloud sync, the CLI, the local HTTP API and the log file. This fork depends on all of these.

To get a later upstream fix, use `git cherry-pick` and resolve it by hand. Examine each fix before
you apply it, because upstream files can be absent here. Upstream tests often use types that exist
only in Light (`Account`, `AccountProviderRuntime`). Change those tests to use the code in this fork.

| Date | Upstream commit | Fork commit | Change |
|---|---|---|---|
| 1 Nov 2026 | `dd94b65` (#1499) | `a9daaf2` | Claude plan badge reads Max and Ultra, Anthropic's new names for Max 5x and Max 20x (30 Oct 2026). Upstream tests adapted to `formatLivePlan(profile:credentials:)` |

## Rebasing onto a newer upstream release

```sh
git fetch upstream --tags
git log --oneline v0.7.16..v<new>  -- Sources/OpenUsage/Services/Telemetry.swift
git rebase v<new>
swift test
script/build_and_run.sh run
```

### The one thing you must re-check

The strip works only because `PostHogTelemetrySink.init` refuses to configure itself when the
resolved token equals `TelemetryConfig.placeholderToken`. **If upstream ever changes that guard, a
token-less build stops being silent, and the rebase will not conflict to warn you.** Re-read
`Telemetry.swift` after every rebase and confirm the guard is intact, then re-run the three
verification checks in [privacy.md](privacy.md). The tests in `TelemetrySinkTests` assert the token
is the placeholder; they do not assert that a placeholder token still means "inert", because that
lives in upstream's code.

### Expect these conflicts

- `README.md` conflicts every time, since ours is a full replacement. Keep ours.
- `assets/` reappears if upstream touches the icon. Delete it again.
- Display strings conflict wherever upstream edits a line we renamed. Re-apply `UsageBar`.
- `script/build_and_run.sh` conflicts on the three identity variables near the top.

## Known deviations from upstream, by design

| Area | State here | Why |
|---|---|---|
| Telemetry | None | The point of the fork |
| App icon | None | Upstream's logo removed per their trademark policy |
| Auto-update | None | No `SUFeedURL`, so Sparkle is inert. See [updates.md](updates.md) |
| iCloud sync | iCloud Drive folder | Uses `UsageBar/History/v1` without a private-container profile |
| Code signing | Ad-hoc | No Apple Development identity present. Set `CODESIGN_IDENTITY` to change |
| CI | Actions disabled | Upstream's release automation does not apply to a personal fork |
| Dependency updates | Manual | Dependabot config removed, so rebase to pick up security fixes |

## Test validation

The v0.7.16 fork passes the full suite: 1,681 XCTest cases, 4 skipped, no failures, plus 3 Swift
Testing cases (last run 2 Nov 2026 with the Antigravity fix on top of `387030d`; see the README
Build section). The
personal-profile tests also cover overlap with Claude Swap and a default login with no organization.

The business-account repair passed 121 Antigravity tests on 23 Nov 2026.
The full suite passed 1,691 XCTest cases, with four optional live checks skipped and no failures.
The three Swift Testing cases also passed.
The source check found no private account identifiers or account tokens in the 499 source, test, and script files.
The release build and local installation passed. The native menu-bar Weekly value matched the live business quota response.
The application signature passed validation. The bundle check found no private account data in its 120 files.

The explicit Antigravity profile homes support passed 6 new tests in `AntigravityProfileAccountsTests` on 24 Nov 2026.
The full suite passed 1,697 XCTest cases, with four optional live checks skipped and no failures, plus all 3 Swift Testing cases.
The release build, code signature verification, live multi-card refresh, and v2 account-aware iCloud history export all passed.

The CLI-profile-wins fix passed the full suite with 1,699 XCTest cases, four optional live checks skipped and no failures, on 25 Nov 2026.
The release build, ad-hoc signature verification and live refresh passed with 8 of 8 providers ok, including both Antigravity cards and Z.ai.

The CLI quota isolation fix passed all six new tests on 1 Dec 2026.
The full suite completed 1,705 XCTest cases with four optional live checks skipped and no failures.
All three Swift Testing cases also passed.
The release build, application signature, and live API checks passed at 13:02 SGT.
The personal Gemini quota reported 100% used with a reset at 15:27 SGT on 3 Dec 2026.
The API omitted the unavailable Gemini weekly window and the unknown model quota duration.

The combined CLI and multi-host quota changes passed 1,709 XCTest cases on 1 Dec 2026.
Four optional live checks were skipped. No tests failed, and all three Swift Testing cases passed.
The release build, application signature, and bundled CLI checks passed.
The first application refresh reached the 120-second limit for both Antigravity cards.
The next refresh completed all eight providers without errors in 5.7 seconds at 13:54 SGT.
The fresh personal Gemini response reported 0% available and a reset at 15:27 SGT on 3 Dec 2026.

Keep tests isolated from this Mac's live data. The empty-Claude-history fixtures explicitly exclude
Pi history; the OpenCode integration fixture uses the same instant for its record and test clock so
its Today assertion also works in Singapore time. These are fixture changes, not usage behavior changes.

## A trap when reading logs

`swift test` writes into the real log file, because `LogFile.shared` uses the production default
path. A test run therefore leaves genuine-looking `[ERROR]` lines about expired keychain
credentials and HTTP 503s in `~/Library/Logs/UsageBar/UsageBar.log`. They are tests exercising
failure paths, not the app failing. Find the `UsageBar v… starting` line and only read forward from
there.

## Build environment notes

- `actool` fails on `assets/AppIcon.icon` under Xcode 26.5 with an `NSPlaceholderArray` exception.
  Irrelevant here since the icon is deleted, and the script continues without one.
- A cold `swift build` takes roughly eight minutes. Incremental rebuilds are about 25 seconds.
- Only one build can run at a time: the app binds the local API on `127.0.0.1:6736`, and
  `build_and_run.sh` opens with `pkill -x OpenUsage`, which also stops an installed official app.
