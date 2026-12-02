# Assumptions

## Explicit assumptions
- A1. Cause: `ChangeRecord#recorded_commit` takes the newest commit whose subject is
  `Record <slug> specify` (ATK-010). `phase seal` gates before it commits, so the gate compares
  the re-recorded files with the previous seal and fails; the commit that would move the lock is
  never made.
- A2. `ChangeRecord#reopened_since?(phase, since, git:)` already answers "was this phase reopened
  from a commit at or after `since`" for the commit-lineage check, and is the right signal.
- A3. The tool's own re-record test (`factory_readiness_test`) commits with a free-text subject,
  which predates the seal-subject lock, so it never exercised this path.

## Ambiguities resolved
None needed.

## Ambiguities that block safe progress
None.
