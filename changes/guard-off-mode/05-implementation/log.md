# Implementation Log

## Changes made
| Commit | What |
| --- | --- |
| `254da63` RED | `test/guard_off_mode_test.rb`: five tests, one per AC-GOM-001..005. Four failed; AC-GOM-003 (a command that switches the guard off is restored) already passed and stays as the regression guard for REQ-GOM-002. |
| `faec703` GREEN | `Guard#record_baseline!(mode:)` writes the mode in effect before the call into the baseline. `Guard#check_after!` returns with nothing restored, and consumes the baseline, when that mode was `off`; a tamper line is written only when something was restored. `CLI#guard` resolves the repository's top level (`git rev-parse --show-toplevel`) before anything else; in off mode it reads the payload and, for a shell tool, records the baseline with `mode: off`, then returns 0 with no output, as before. |

No existing test changed (AC-GOM-007). The guard, factory-readiness, cross-CLI hook, and new tests pass: 69 runs, 0 failures.

The policy header was updated by the maintainer commit `bd75f13` before this record existed. README and `docs/user/` follow in the documentation phase.

## Decisions
See `decisions.md`.

## Deviations from plan
See `deviations.md`.

## Challenges
None.
