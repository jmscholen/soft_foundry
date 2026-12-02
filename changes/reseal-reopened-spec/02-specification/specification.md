# Specification

Change `reseal-reopened-spec`. The `specification locked` check on specify, non-vetted tracks.

## Behaviour
- When files under `02-specification/` other than `handoff.yml` differ from the lock commit and
  `metadata.yml` records a reopening that reset `specify` from a commit at or after the lock,
  the check does not fail. It warns that the specification is being re-recorded, so
  `phase seal specify` can commit, and that commit becomes the new lock (REQ-001).
- With no such reopening, the check fails exactly as before (REQ-002).
- A reopening that reset only later phases does not count (REQ-002).
- Once re-sealed, the reopening names a commit older than the new lock, so a further edit fails
  again (REQ-003).
