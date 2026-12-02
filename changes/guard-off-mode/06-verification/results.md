# Verification Results

Commit SHA: 085de48f2392c66e972aba390b17d40aaaa40ff9 (branch change/guard-off-mode; code last changed at GREEN faec703, no `lib/`, `exe/` or `test/` change since)

Change: guard-off-mode, light track, risk medium, type fix. Size from `soft-foundry change size --phase verify`: `full_at_verify` (whole repository, no scope declared), so the full suite was run on this tree and is recorded under `full_suite:` in `tests.yml`.

Performed in a fresh session started by `soft-foundry phase run verify`. Nothing under `lib/`, `exe/`, `test/`, `docs/` or `.ai/` was changed by this phase; no test was rewritten.

## Deterministic checks

| Check | What | Result |
| --- | --- | --- |
| CHECK-001 | `test/guard_off_mode_test.rb` alone, in-process through `SoftFoundry::CLI` (AC-GOM-001..005) | pass: 5 runs, 39 assertions, 0 failures |
| CHECK-002 | The same file run against the RED tree `254da63` | pass as a RED claim: 4 failures of 5 (AC-GOM-001, 002, 004, 005); the AC-GOM-003 test already passed there, as the implementation log says |
| CHECK-003 | Full suite, `bundle exec rake test`, tree `d3299c8` | pass: 985 runs, 7331 assertions, 0 failures, 0 errors, 0 skips, 988 s |
| CHECK-004 | Existing guard tests `test/guard_test.rb`, `test/guard_session_marker_test.rb`, unchanged by this change | pass: 27 runs, 167 assertions, 0 failures |
| CHECK-005 | `soft-foundry check` | pass: 17 phases, 18 skills, no errors |
| CHECK-006 | `soft-foundry eval` | pass: 35 passed, 0 failed, 0 errors, 1 skipped |
| CHECK-007 | `soft-foundry ci` | pass |
| CHECK-008 | Live check: the real `exe/soft-foundry guard` as a subprocess, from the top level and from `lib/`, in fresh fixture repositories (AC-GOM-001..005, REQ-GOM-006) | pass: 48 observations, 0 failures |
| CHECK-009 | `ruby -wc` on the two changed library files and the new test | pass: Syntax OK |
| CHECK-010 | AC-GOM-006 (documentation read against the code) | skipped: the documentation phase has not run yet (VER-001) |

RED evidence: `red_commit` 254da63 on CHECK-001 holds `test/guard_off_mode_test.rb` (its parent does not), is an ancestor of 085de48, and `lib/soft_foundry/cli.rb` and `lib/soft_foundry/guard.rb` change after it (GREEN faec703). The test file was run against the RED tree (CHECK-002) to confirm the claim rather than take it from the implementation log.

What the live check (CHECK-008) observed beyond the minitest coverage:

- The post-call check in off mode consumes the baseline file, so nothing is left for a later block-mode call to restore against.
- The fail line printed when a command switches the guard off reads `✗ fail guard: .ai/policies/enforcement.yml, .soft-foundry/enforcement.yml changed during the tool call and were restored to the state before it (tamper logged to .soft-foundry/guard.log; mode: block)`; the outcome word is first on the line, as `.ai/rules/accessibility.md` asks of CLI output.
- From `lib/` on a change branch at implement, the refusal of an Edit to `.ai/rules/ruby.md` names the implementation skill's `deny_write` set, and after a Bash call that edits the top-level policy the post-call check restores it at the top level and creates nothing under `lib/`.
- With no baseline and nothing to restore the post-call check writes no guard log at all.
- In block mode from the top level the baseline now carries `mode: block` and a plain command leaves the policy untouched with no output and no tamper line (REQ-GOM-006).

Environment: Ruby 3.3.6, Linux. The session carried `SOFT_FOUNDRY_PHASE` (set by `phase run`); `test/test_helper.rb` clears it and the provider keys when the suite loads, and the live check cleared `SOFT_FOUNDRY_GUARD` and `SOFT_FOUNDRY_PHASE` for every subprocess. `soft-foundry check`, `eval` and `ci` ran with the variable present and passed.

## Failures

None in any check. CHECK-010 is skipped, not failed: AC-GOM-006 is a should criterion about documents the documentation phase has yet to write (finding VER-001).

Observations for later phases, none blocking:

- VER-001: AC-GOM-006 is unverifiable until the documentation phase writes README.md, `docs/user/guard-hook.md` and the FAQ; `run_phases` names `document`. Review should read them against the code as the criterion asks.
- VER-002: The installed hook command (`Hooks::GUARD_COMMAND`, `lib/soft_foundry/hooks.rb`) tests `[ -x exe/soft-foundry ] && [ -f lib/soft_foundry.rb ]` relative to the shell's directory and otherwise falls back to a `soft-foundry` on PATH. From a subdirectory of this repository with no gem installed, neither branch runs and no guard check happens at all. The fix in `CLI#guard` resolves the top level once the executable runs; the implementation's `decisions.md` names this limit. The live check invoked the executable directly, so the wrapper's behaviour from a subdirectory is not covered by any check here.
- VER-003: Pre-existing, outside this change's diff: `Guard#shell_paths` expands glob characters in any token against the repository root with `FNM_DOTMATCH`, so a quoted regex such as `grep -q "runs, .* assertions"` in a Bash command is read as the glob `.*`, matches `.soft-foundry`, and the pre-call hook refuses the command as touching the guard's own configuration. Observed in this session; the pre-call path for the top level is REQ-GOM-006's "as before", so it is reported, not held against the change.
- VER-004: The thirty-minute young-baseline rule is kept (implementation decision): a block-mode baseline left by an interrupted command within that window still wins over a later off override until a `guard --after` clears it. Not covered by a test in this change; documented behaviour.

## Evidence

All under `evidence/`, each listed with its SHA-256 in `evidence/manifest.yml`:

- `full-suite.log`: `bundle exec rake test` on tree d3299c8 (CHECK-003).
- `guard-off-mode-test.log`: the new test file alone (CHECK-001).
- `red-commit-run.log`: the new test file against the RED tree 254da63 (CHECK-002).
- `guard-existing-tests.log`: the existing guard tests (CHECK-004).
- `check.log`, `eval.log`, `ci.log`: `soft-foundry check`, `eval`, `ci` (CHECK-005..007); `eval.log` and `ci.log` end with the command's exit status.
- `live-hook-check.rb`, `live-hook-check.log`: the live check's script and its output (CHECK-008).
- `syntax-check.log`: `ruby -wc` (CHECK-009).

No payload in this evidence contains hidden, zero-width, bidirectional or control characters; the only non-ASCII text is the `✓`/`✗`/`!` outcome marks the tool prints.

Evidence generated for a different implementation commit is stale.
