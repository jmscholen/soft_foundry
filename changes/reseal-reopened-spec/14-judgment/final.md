# Final Judgment

## Outcome
APPROVED_WITH_RESIDUAL_RISK

## Commit judged
251723dd2678e3442fa06024950fdb5606c04c12 (HEAD, `Record reseal-reopened-spec review`). The code is
d0889ae (`lib/soft_foundry/gate.rb` +8 lines, `test/reseal_reopened_spec_test.rb` new). Nothing under
`lib/`, `test/` or `exe/` changed after d0889ae, so verification (8c535ee) and review (2c308ca) describe
the code judged.

## Requirements status
The record is under convergence rules 3, so the change is held to the must criteria the owner
approved on 2026-12-02T12:08:23Z (AC-001, AC-002).

| Criterion | Tier | Status | Evidence |
| --- | --- | --- | --- |
| AC-001 (REQ-001, REQ-003): reopen, edit, seal passes and becomes the new lock; a later edit fails | must | met | CHECK-001; review traced it through `reopened_since?` and `recorded_commit`; rerun by this judgment at HEAD: 3 runs, 17 assertions, 0 failures |
| AC-002 (REQ-002): an edit with no reopening, or after a reopening of plan only, fails the lock | must | met | CHECK-001; review functional and security traces |
| AC-003: the full suite passes | should | met | CHECK-004: 983 runs, 7309 assertions, 0 failures, with git hooks enabled |

The intake's constraints hold. Only a recorded reopening that reset specify unlocks, and the
reopening must date from the lock or later. The lock re-binds at the new seal. The vetted path is
not touched.

## Verification
Complete and current. CHECK-001 and CHECK-003 through CHECK-006 pass. CHECK-002 (the full suite with
this session's `GIT_CONFIG_*` setting `core.hooksPath=/dev/null`) failed one hook-dependent test, which
the change does not touch. The same suite passes with those variables unset (CHECK-004). The failing
run stays in the record (VER-F1). There is no red_commit, because the test and the fix landed together
(VER-F2, advisory). The log also says the code was written before intake and specify were sealed, then
set aside and restored unchanged. The record discloses this openly, and the test was rerun after the seal.

## Code quality
Not run: `quality_gate.enabled` is false in `.ai/repository.yml`, and the phase is optional on the light track.

## Evaluation
Not run: optional on the light track. Not a pass.

## Attack
Not run: optional on the light track, and there was no threat model. Not a pass. Review's security
section covers REQ-002. Unlocking needs a `phase_reopenings` entry, which needs write access to the
record, and that is outside the threat model.

## Documentation
Not run (optional). The behaviour is one gate warning line on an existing check. No user documentation is owed.

## Observability
Not run (optional). This is a local CLI and no observability surface applies.

## Review findings
None is blocking. Three are minor:
- REV-001: the test accepts `:pass` or `:warn` before the re-seal, so a regression to a silent pass would go unnoticed. Follow-up.
- REV-002: the must-criteria approval is matched by ID only, so a reopened specification that rewords a must criterion re-seals under the old approval. This needs write access, and the policy's "exact list" is satisfied. Residual risk; follow-up owed.
- REV-003 (`outside_change`, same as VER-F3): the guard after-hook resolves paths from the shell's cwd. It reproduced again in this judgment session. Untracked copies sit at `changes/reseal-reopened-spec/.ai/` and `changes/reseal-reopened-spec/.soft-foundry/` and must be deleted before merge.

## Residual risk
See residual-risk.md.
