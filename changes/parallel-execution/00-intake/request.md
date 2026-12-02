# Change Intake

## User intent
On 2026-12-02 the maintainer read a re-evaluation of Soft Foundry's speed and asked: "Can we doc this as a possible next step? I'm curious about parallel execution." This record is that documentation. It is a possible next step, not a commitment: no phase after intake has been started, and the maintainer decides whether, when, at what risk and on which track it runs.

The re-evaluation measured the repository's own records from the phase-seal commits on `main` at `eba54cd`:

- Under the convergence rules and the light track, a change of Soft Foundry's own goes from sealed specification to sealed judgment in 1.2 to 5.9 hours (`light-track`, `purpose-and-scope`, `code-quality-gate`). Before them the same distance was 21 hours to several days (`process-speed`, `phase-lifecycle-controls`, `gate-hardening`).
- The fresh-session evidence tail of `code-quality-gate` ran verification in 23 minutes, review in 2.5 minutes and judgment in 2 minutes. One remediation round, with its verify and review reruns, cost 33 minutes.
- The remaining time is implementation (4.5 of the 5.9 hours on `code-quality-gate`) and the fact that phases run one after another by design. Soft Foundry runs nothing in parallel at the level of building code.
- Hosted products the maintainer compared it against do. Obvious Autobuild, by its own description, splits a specification into initiatives, features and executables and runs coder agents concurrently, each owning a pull request through merge. Factory.ai describes the same shape for its Droids. Both are vendor claims, read from their public pages, not verified.

## What exists today
Intake records this so discovery does not rediscover it.

- `soft-foundry phase run evaluate attack --parallel` runs the phases listed in `isolated_phases` (`.ai/workflow.yml`) side by side, each in its own fresh session from the same start HEAD, and seals them in lifecycle order afterwards. A known defect: the second seal is refused by the pre-commit `ci` while the first is uncommitted (`changes/process-speed/15-learning/findings.md`, follow-up 5).
- A panel (`phase run <phase> --panel`) runs its members concurrently in the independent round, each in a draft folder outside the repository, for `panel_phases` only, never implementation.
- Scoped verification (`scope:` in `metadata.yml`, `shared_core` and `access_control` in `.ai/repository.yml`, `full_suite:` reuse keyed by tree hash) exists so that several active records do not stale one another's evidence. It has never been exercised by two records built at the same time.
- The maintainer already builds in worktrees (`git.worktree` in the records names `.claude/worktrees/<slug>`), and `soft-foundry ps` and `soft-foundry ui` list every session and command across repositories and changes. Nothing dispatches or coordinates them.
- The test suite runs serially (`changes/process-speed/15-learning/findings.md`, follow-up 7). A full run is about ten minutes here and is rerun by every evidence phase that cites it.

## Desired outcome
Each item is an outcome the maintainer must be able to rely on after this change. Which shape of parallelism delivers them, and in what order, is for discovery and specification to decide, not intake.

1. **Several changes in flight at once.** Two or more change records, each on its own branch and worktree and built by its own session, can proceed through their phases at the same time. Their evidence does not go stale because of each other where their scopes do not overlap. The order in which they land, and what happens when both touch `shared_core`, is decided by a rule or by a person at a named boundary, never silently.
2. **One change built by several sessions.** Where the plan names work items that are independent of one another, each can be built in its own worktree by its own session under the implementation skill, and the result is integrated into one commit the evidence binds to. Each item keeps a RED commit before its GREEN commit. The guard applies to each session as it does to one.
3. **Parallel evidence, finished.** Verification, code quality, evaluation and attack run concurrently where they are isolated, the seal defect above is fixed, and the test suite runs in parallel.
4. **No lock is weakened by running in parallel.** The specification lock, commit-bound evidence, `implementation_may_not_grade_itself`, fresh-session review and judgment, the remediation cap and the human boundaries are unchanged. A parallel run that cannot keep one of them is refused, not allowed through.
5. **Every write is attributable.** The record says which session wrote which files and commits, as `executed_by` and the session ledger do today for one session.
6. **The gain is measured, not asserted.** Wall-clock from approved specification to judgment is recorded for the same work run concurrently and serially, on this repository and on at least one application repository, and the result goes into the record whether or not it favours parallel execution.
7. **Resource isolation stays the adopter's responsibility, or the gap is named.** Databases, ports and caches that concurrent sessions would share are declared per session as `--env` does today, and the documentation says what Soft Foundry does not isolate.

## Constraints
- A change to Soft Foundry itself: eligible for the light track unless the maintainer declares it high risk, in which case the gated track is forced (`tracks.forced_by_risk`).
- Evidence phases run with `--shell claude` (maintainer, 2026-11-14).
- The serial path (one change, one session, one phase at a time) must behave exactly as it does today.
- Test first: a RED commit before each GREEN commit.
- Edits under `.ai/` need the maintainer's local guard override, as on earlier changes.
- The maintainer's stated budget for the tool's own changes is 1 to 3 hours from approved specification to result (`changes/code-quality-gate/00-intake/request.md`).

## Non-goals
- Hosting agents, a cloud sandbox or a managed execution service. Soft Foundry stays repository-native and launches the shells installed on the machine.
- A merge queue of its own. GitHub's merge queue, or a documented landing procedure, is enough for this change.
- Running implementation as a panel. `.ai/workflow.yml` excludes `implement` from `panel_phases`, and this change does not revisit that.
- Changing which phases exist, their order, or the three tracks.
- Choosing a shape now. Outcomes 1 to 3 may be delivered by one change or by a sequence of changes; discovery and specification decide, and the maintainer approves the must criteria.

## Task classification
`feature`. Changes the phase runner, possibly the implementation skill's contract and the gate's evidence binding, the documentation and the harness evals. Touches `lib/`, `test/`, `.ai/workflow.yml`, `.ai/skills/`, `.ai/harness-evals/`, `docs/user/` and `README.md`.

## Initial risk
Proposed `medium`; the maintainer decides and records it in `metadata.yml` before the specification. Medium because the change alters when and how the runner launches sessions and how evidence is bound to commits, and a defect could let two sessions write the same evidence or bind evidence to a commit that does not hold all the code. It removes no lock. If outcome 2 is chosen, the maintainer should consider `high`: it changes what the implementation skill may do, which is the control the rest of the lifecycle rests on.
