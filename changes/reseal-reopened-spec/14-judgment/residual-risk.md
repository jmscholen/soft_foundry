# Residual Risk

| Risk | Source | Likelihood | Impact | Accepted by | Mitigation owed |
| --- | --- | --- | --- | --- | --- |
| R-1: a must criterion reworded under a reopened specification, keeping its ID, re-seals under the earlier approval | REV-002 | low (needs a person with write access to reopen specify and change wording) | medium (a person never sees the new must wording) | not yet accepted; needs the maintainer | Follow-up: bind the must-criteria approval to criteria content, or require `decided_at` later than the newest specify reopening |
| R-2: the test does not pin the `:warn` outcome before the re-seal | REV-001 | low | low (the warning that every commit-bound phase is stale could be lost without a test failing) | not yet accepted; needs the maintainer | Follow-up: assert `:warn` exactly at `test/reseal_reopened_spec_test.rb:39` |
| R-3: no failing-test-first evidence | VER-F2 | n/a | low (the reproduction is not shown red) | not yet accepted; needs the maintainer | None for this change; advisory on every gate |
| R-4: stray untracked policy and guard-state copies in the record directory | REV-003 / VER-F3 (outside change) | high (present now) | low (a careless `git add` would commit them) | not yet accepted; needs the maintainer | Before merge: `rm -r changes/reseal-reopened-spec/.ai changes/reseal-reopened-spec/.soft-foundry`. Follow-up change: resolve guard after-hook paths from the repository root |
| R-5: evaluation and attack were not run | light track | n/a | low (a local gate check; review covered REQ-002) | track policy | None |
| R-6: the full suite depends on the environment (`core.hooksPath` via `GIT_CONFIG_*`) | VER-F1 (pre-existing) | medium on this machine | low (a false failure only) | not yet accepted; needs the maintainer | Optional follow-up: the hook test unsets or overrides `core.hooksPath` itself |
