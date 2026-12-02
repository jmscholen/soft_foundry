# Functional Review

## Scope reviewed
Commit d0889ae (`lib/soft_foundry/gate.rb` `specification_lock_check`, `test/reseal_reopened_spec_test.rb`), reviewed at HEAD 2c308ca. No lib/test/exe change since d0889ae. Read against 02-specification (REQ-001..003, AC-001..003), `ChangeRecord#reopened_since?`, `#recorded_commit`, `PhaseReopen#reopen`, `Git#ancestor?`, and the gate's dispatch (`gate.rb:199`). Reran `test/reseal_reopened_spec_test.rb` with provider keys and GIT_CONFIG_* unset: 3 runs, 17 assertions, 0 failures.

Trace of the behaviour:
- REQ-001: `phase reopen specify` records `from_commit` = HEAD at reopen (`phase_reopen.rb:56`), which is the lock L or a descendant. The specify handoff completed again makes `recorded_commit` return L (the last `Record <slug> specify` commit, whose blob says complete). `reopened_since?(specify, L)` is true (`from == L` or `ancestor?(L, from)`), so the check warns and the seal commits L2. Met.
- REQ-002: without an entry whose `reset` includes `specify`, the old `:fail` path is unchanged. A plan reopening's `reset` holds plan and later phases only (`[phase] + downstream`), so it does not count. Met. Note that a reopening of intake or discover also resets specify and so counts. That is consistent with the spec's wording ("a reopening that reset `specify`").
- REQ-003: L2 is a child of `from`, so `from` is neither L2 nor a descendant of it, and a later edit fails. Met, and tested.
- Auto-reopen by `phase run` happens only when `evidence current` fails, which is computed only for commit-bound skills. Specify is not one, so the runner cannot create the unlocking entry by itself.

## Findings
| ID | Severity | Location | Finding | Failure it prevents | Rule or requirement |
| --- | --- | --- | --- | --- | --- |
| REV-001 | minor | `test/reseal_reopened_spec_test.rb:39` | Before the re-seal the test accepts `[:pass, :warn]`. The implementation always gives `:warn` here (requirements.yml differs from the lock), so the assertion would not notice if the warning branch regressed to a silent pass. | A later edit that made the check pass silently during re-recording would lose the "every commit-bound phase is stale" signal without a test failing. | `.ai/rules/testing.md` (assert the specified outcome) |
| REV-002 | minor | `lib/soft_foundry/gate.rb` `approved_check` (unchanged) together with the new warn path | Now that a reopened specification can be re-sealed, `must criteria approval` is compared by ID only. A reopening that rewords a must criterion's given/when/then but keeps its ID re-seals against the person's earlier approval. | Reopen specify, change AC-001's `then` and keep the ID: the seal passes `must criteria approved` without a person seeing the new wording. This needs the repository write access to run `phase reopen` (outside the attack threat model), and `human-boundaries.yml` asks for approval of "the exact list", which the ID match does satisfy. Follow-up: bind the approval to the criteria content (or require `decided_at` later than the newest reopening of specify). | `.ai/policies/human-boundaries.yml` line 15; README "the specification is locked" |

## Conformance
Conforms. AC-001 and AC-002 are met and tested. AC-003 (should) is met by verification's CHECK-004 (983 runs, 0 failures, with hooks enabled).
