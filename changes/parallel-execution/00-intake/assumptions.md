# Assumptions

## Explicit assumptions
- "Parallel execution" means sessions building work concurrently, not only the evidence-phase parallelism that already exists. Both are in scope for discovery; neither is chosen here.
- "Doc this as a possible next step" means an intake-only record, the same way `changes/init-command/` documented the next milestone in `README.md`. No phase after intake has been started, and nothing here commits the maintainer to running the change.
- The figures in `request.md` come from the phase-seal commits on `main` at `eba54cd` (2026-12-02): the span between a record's `Record <slug> specify` and `Record <slug> judge` commits, and the `executed_by` timestamps in the fresh-session handoffs. They measure this repository's own changes, not an application repository.
- What is said about Obvious Autobuild and Factory.ai comes from their public pages as summarised by web search on 2026-11-17 and 2026-12-02. Their sites were not reachable from the session that wrote this, so the claims are theirs and unverified.

## Ambiguities resolved
- **Branch.** The record was created on a session branch, not on `change/parallel-execution`, so `change new` was given `--branch change/parallel-execution` and `metadata.yml` names that branch. `phase seal` will refuse until the record is checked out on it. The `git.worktree` path is the session's and should be corrected when the maintainer adopts the record.
- **Track.** The repository default, `gated`, was kept. The maintainer can recreate the record with `--track light` or leave it, depending on the risk decided.
- **Type.** `feature`, because every shape of the outcome adds behaviour to the runner.
- **Risk.** Left `TBD` in `metadata.yml` on purpose: it is the maintainer's decision, and the gate's `no placeholders` check will name it until it is made.

## Ambiguities that block safe progress
None. The risk and the track are decisions the maintainer makes before the specification; they do not block intake.
