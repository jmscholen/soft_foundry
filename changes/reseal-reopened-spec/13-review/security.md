# Security Review

## Scope reviewed
REQ-002 (category security): whether anything other than a recorded reopening of specify can unlock the lock. Inputs to the new branch are `metadata.yml` `phase_reopenings` entries (`reset`, `from_commit`) and git ancestry.

- Shape checks: `from_commit` must match a SHA pattern and resolve via `git.commit?`. Non-Hash entries are skipped.
- A reopening of a later phase does not count (tested). A reopening older than the lock does not count (`ancestor?(lock, from)` is false).
- `phase reopen` run manually inside a `phase run` session is refused (`refuse_marker!`), so an evidence-phase agent cannot reopen specify. The runner's automatic reopen applies only to stale commit-bound phases, and specify is not one.
- A forged `phase_reopenings` entry needs write access to the change record. That is outside the threat model in `.ai/skills/adversarial-testing/SKILL.md` and is never blocking or major. The lock was already lock-and-detect against hand edits.

## Findings
| ID | Severity | Location | Finding | Failure it prevents | Rule or requirement |
| --- | --- | --- | --- | --- | --- |
| — | — | — | No security findings beyond REV-002 (functional.md), which is about approval binding, not the lock. | — | — |

## Conformance
Conforms. The change adds no input reachable by an outside party: it is a local CLI gate over the repository's own record.
