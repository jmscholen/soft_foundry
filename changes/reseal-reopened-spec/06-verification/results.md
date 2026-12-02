# Verification Results

Commit SHA: 8c535ee3d62355816ad070229ff736eb576b8317 (tree bf22d69adb7e). The code under test is
d0889ae; 8c535ee adds only the implementation record. `lib/`, `test/` and `exe/` were clean.

Check size: `full_at_verify` (no scope declared), so the full suite was run.

## Deterministic checks
| Check | Command | Result | Criteria |
| --- | --- | --- | --- |
| CHECK-001 | `test/reseal_reopened_spec_test.rb` | pass: 3 runs, 17 assertions, 0 failures | AC-001, AC-002 |
| CHECK-002 | full suite, session environment as given | **fail**: 983 runs, 1 failure | — |
| CHECK-003 | `test/phase_seal_test.rb`, git hooks enabled | pass: 14 runs, 0 failures | — |
| CHECK-004 | full suite, git hooks enabled | pass: 983 runs, 7309 assertions, 0 failures | AC-003 |
| CHECK-005 | `soft-foundry check` | pass: 17 phases, 18 skills, no errors | — |
| CHECK-006 | `ruby -wc lib/soft_foundry/gate.rb` | pass: Syntax OK | — |

Provider API keys were unset for every test run.

## Failures
CHECK-002: `PhaseSealTest#test_hook_failure_leaves_rerunnable_state` (test/phase_seal_test.rb:144)
expected exit 2, got 0. The test plants a failing `.git/hooks/pre-commit`. This session's
environment sets `GIT_CONFIG_COUNT=1`, `GIT_CONFIG_KEY_0=core.hooksPath`,
`GIT_CONFIG_VALUE_0=/dev/null` (`git config --show-origin` reports it from the command line),
so git never ran the hook and the seal committed. The same test fails alone in that
environment (evidence/hook-test-rerun.txt). With those four variables unset, the whole
phase-seal file passes (CHECK-003) and the full suite passes (CHECK-004). The failure is from
the environment, is unrelated to the change (which touches only the specification lock check),
and is kept in the record, not repaired.

## Evidence
See evidence/manifest.yml: targeted-test.txt, full-suite.txt (failing run kept),
hook-test-rerun.txt, phase-seal-test-hooks-enabled.txt, full-suite-hooks-enabled.txt, check.txt.

No red_commit: the test and the fix landed together in d0889ae, so there is no
failing-test-first commit to cite.

Evidence generated for a different implementation commit is stale.
