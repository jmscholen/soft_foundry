# Consolidated Review

Commit reviewed: HEAD 2c308ca (code at d0889ae, unchanged since).

## Functional
REQ-001..003 met and traced through `reopened_since?`, `recorded_commit` and `PhaseReopen`. Targeted test rerun: 3 runs, 0 failures. Minor REV-001: the pre-seal assertion accepts pass or warn. Minor REV-002: must-criteria approval is bound by ID, so a reworded criterion that keeps its ID re-seals under the old approval. The fix makes that reachable, but it needs repository write access, and the policy's "exact list" is satisfied. Follow-up.

## Architecture
Minimal change that reuses the existing `reopened_since?`. The vetted path is untouched. The code-quality phase did not run (quality gate off in `.ai/repository.yml`), so architecture and functional cover design: no issues.

## Security
Only a recorded reopening whose `reset` includes specify, made at or after the lock, unlocks. Later-phase reopenings and older reopenings do not. The runner cannot auto-reopen specify. Forging an entry needs write access (outside the threat model).

## Accessibility
N/A. One plain-text gate warning line in the existing format.

## Policy conformance
N/A. Nothing collected, shared, retained or promised changes. No policy text changes.

## Infrastructure
N/A. No infrastructure in scope.

## Operations
Revert-only rollback, with no effect on sealed records. REV-003 (follow-up, outside change): the guard after-hook bug VER-F3 reproduced in this session, leaving untracked `.ai/` and `.soft-foundry/` copies under the record directory.

## Blocking findings
None.

## Residual concerns
- REV-002: bind the must-criteria approval to the criteria content, or to a decision dated after the newest specify reopening.
- REV-003 / VER-F3: the guard after-hook resolves paths from the shell cwd. Remove the stray untracked files under `changes/reseal-reopened-spec/.ai/` and `.soft-foundry/` before merge.
- VER-F2: no red_commit (test and fix landed together). This is advisory only.
