# Change Intake

## User intent
A specification reopened with `soft-foundry phase reopen specify` cannot be sealed again. The
owner hit it on 2026-12-01 in my_ai change `agent-connector`: after threat modeling, two owner
decisions changed the locked specification; `phase reopen specify` succeeded, the files were
edited and the handoff completed, and `phase seal specify` refused with "specification locked:
changed since the specification was recorded at bc9d85269f20". The owner asked for the tool to
be fixed rather than worked around.

## Desired outcome
After `phase reopen specify` and a rerun, `phase seal specify` passes, its commit becomes the new
specification lock, and the lock holds again from then on. An edit without a reopening still
fails the lock.

## Constraints
- The lock stays "lock and detect": nothing but a recorded reopening of specify unlocks it.
- A reopening of any other phase must not unlock the specification.
- Downstream staleness after a re-recorded specification keeps working as today.

## Non-goals
Changing how `phase reopen` writes `phase_reopenings`; the iterative track's vetted lock.

## Task classification
fix

## Initial risk
low. One gate check; the change only relaxes it when a reopening of specify is recorded since
the lock.
