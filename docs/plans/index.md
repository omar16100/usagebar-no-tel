# Plans

Newest first.

| Date | Objective | Plan | Status |
|------|-----------|------|--------|
| 2026-11-30 | Show the Antigravity quota that `agy` enforces | [2026-11-30-2220_antigravity-daily-host-quota.md](2026-11-30-2220_antigravity-daily-host-quota.md) | Implemented and merged from branch `fix/antigravity-daily-host-quota` after two codex reviews; 1,698 tests, 0 failures; live card verified on the Studio. |
| 2026-11-01 | Merge upstream v0.7.16 into the fork | [2026-11-01-0739_merge-upstream-v0.7.16.md](2026-11-01-0739_merge-upstream-v0.7.16.md) | Implemented (`a33dcbc`), plus upstream fix #1499 for Max and Ultra plan names (`a9daaf2`). Installed on the laptop; 1,677 tests, 0 failures. Studio install and push not done. |
| 2026-09-27 | Date the README test count and record the run behind it | [2026-09-27-1140_test-count-provenance.md](2026-09-27-1140_test-count-provenance.md) | Merged (#5). Docs only; `swift test` reproduced 1227 tests, 3 skipped, 1 known failure. |
| 2026-09-27 | Add a docs index and a C4 model written from the Swift source | [2026-09-27-0915_docs-index-and-c4model.md](2026-09-27-0915_docs-index-and-c4model.md) | Merged (#3, `7b0bf69`). Docs only; no CI added (Actions disabled, inherited workflows untouched). |
| 2026-09-01 | Rebrand the fork per upstream's trademark policy | [2026-09-01-1555_rebrand-fork-per-trademark-policy.md](2026-09-01-1555_rebrand-fork-per-trademark-policy.md) | Implemented and published. Renamed to UsageBar / `usagebar-no-tel`, logo removed, fork notice added; Dependabot removed; docs corrected. |
| 2026-09-01 | Strip PostHog telemetry from a local build | [2026-09-01-1447_strip-posthog-telemetry-local-build.md](2026-09-01-1447_strip-posthog-telemetry-local-build.md) | Implemented and verified. Token-less build off `v0.7.10`; no `phc_` token in binary; no Sparkle feed. |
