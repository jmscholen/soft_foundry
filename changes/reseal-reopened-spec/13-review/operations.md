# Operations Review

## Scope reviewed
Operator-facing behaviour of the CLI gate and seal. Also the tooling behaviour this review session hit.

- Rollback: revert d0889ae. The check then fails again on a re-recorded specification, as before. No data migration is needed.
- Records already sealed are unaffected: the new branch only applies where files under 02-specification differ from the lock.
- The full suite passes with git hooks enabled (verification CHECK-004). CHECK-002 failed because the session environment disabled hooks (VER-F1). The suite's environment sensitivity is a pre-existing test property.

## Findings
| ID | Severity | Location | Finding | Failure it prevents | Rule or requirement |
| --- | --- | --- | --- | --- | --- |
| REV-003 | minor | `lib/soft_foundry/guard.rb` (after-hook; not modified by this change) | VER-F3 reproduced in this review. After a `cd` into `changes/reseal-reopened-spec/`, the after-hook reported a false tamper on `.ai/policies/enforcement.yml`. It also wrote `changes/reseal-reopened-spec/.ai/policies/enforcement.yml` and `changes/reseal-reopened-spec/.soft-foundry/{guard-baseline.yml,guard.log}`, untracked. They are outside the review write set, so they were left in place. | Any phase session that `cd`s into a subdirectory gets a false tamper block. Stray policy copies land in the record directory, where a careless `git add` would commit them. | outside this change; follow-up |

## Conformance
Conforms for the change. REV-003 is a follow-up outside this change.
