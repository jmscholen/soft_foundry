# Verification Results

Commit SHA: aa9ec3d2ef505bd1259d1772defddb1e1aaffa6a (branch change/guard-off-mode; code last changed at GREEN af8c39a, no `lib/`, `exe/` or `test/` change since; tree 41f2cc0)

Change: guard-off-mode, light track, risk medium, type fix. Second verification: the first (at 085de48) was reset by `phase reopen` after review REV-GOM-001 (blocking) and REV-GOM-002, which remediation REM-001 answered at af8c39a with a baseline per tool call. Size from `soft-foundry change size --phase verify`: `full_at_verify` (whole repository, no scope declared), so the full suite was run on this tree and is recorded under `full_suite:` in `tests.yml`.

Performed in a fresh session started by `soft-foundry phase run verify`. Nothing under `lib/`, `exe/`, `test/`, `docs/` or `.ai/` was changed by this phase; no test was rewritten. The evidence files of the first verification were replaced by this run's (the earlier ones remain in git at e6511e9).

## Deterministic checks

| Check | What | Result |
| --- | --- | --- |
| CHECK-001 | `test/guard_off_mode_test.rb` alone, in-process through `SoftFoundry::CLI` (AC-GOM-001..005 and the six REM-001 tests) | pass: 11 runs, 70 assertions, 0 failures |
| CHECK-002 | The same file run against the RED tree `952dfff` | pass as a RED claim: 4 failures of 11, the four REM-001 tests that reproduce REV-GOM-001 and REV-GOM-002 and the pruning test; the rest already passed there, as the remediation summary says |
| CHECK-003 | Full suite, `bundle exec rake test`, tree `41f2cc0` | pass: 991 runs, 7362 assertions, 0 failures, 0 errors, 0 skips, 1071 s |
| CHECK-004 | Existing guard tests `test/guard_test.rb`, `test/guard_session_marker_test.rb`, unchanged by this change | pass: 27 runs, 167 assertions, 0 failures |
| CHECK-005 | `soft-foundry check` | pass: 17 phases, 18 skills, no errors |
| CHECK-006 | `soft-foundry eval` | pass: 35 passed, 0 failed, 0 errors, 1 skipped |
| CHECK-007 | `soft-foundry ci` | pass |
| CHECK-008 | Live check: the real `exe/soft-foundry guard` as a subprocess, from the top level and from `lib/`, with and without a `tool_use_id`, in fresh fixture repositories (AC-GOM-001..005, REQ-GOM-006, the REM-001 scenarios, the id limit, pruning, the named residuals) | **fail**: 139 observations, 138 PASS, 1 FAIL (section J, finding VER-005) |
| CHECK-009 | The section J scenario alone on this tree and on the tree of the first verification (085de48) | **fail** on this tree (policy left at `mode: warn`); the 085de48 tree left it at `mode: block` |
| CHECK-010 | `ruby -wc` on the two changed library files and the test file | pass: Syntax OK |
| CHECK-011 | AC-GOM-006 (documentation read against the code) | skipped: the documentation is owed again after remediation (VER-001) |
| CHECK-012 | Live observation in this session: the installed hooks run from a subdirectory of the repository | **fail** for the hook as installed on this machine (finding VER-008); the code under test passes the same scenario in CHECK-001 and CHECK-008 |

RED evidence: `red_commit` 952dfff on CHECK-001 holds `test/guard_off_mode_test.rb` (blob 55bb75c; its parent 2c82061 holds the earlier version, blob cd7d02d), is an ancestor of aa9ec3d, and `lib/soft_foundry/cli.rb` and `lib/soft_foundry/guard.rb` change after it (GREEN af8c39a). The file was run against the RED tree (CHECK-002) to confirm the claim rather than take it from the remediation summary. The first round's RED 254da63 and GREEN faec703 were confirmed by the first verification and are unchanged.

What the live check (CHECK-008) observed beyond the minitest coverage:

- With an id (Claude Code's `tool_use_id`), the pre-call hook writes `.soft-foundry/guard-baselines/<id>.yml` and not the shared baseline; the post-call hook consumes only that file. Without an id the shared `.soft-foundry/guard-baseline.yml` is used as before.
- A command that switches the guard off during the call is restored with exit 2, the `✗ fail guard:` line first on the line, and a tamper line, with and without an id, and the output carries no "baseline was missing" note: the call's own baseline was found.
- From `lib/` on a change branch at implement, the refusal of an Edit to `.ai/rules/ruby.md` names the implementation skill's `deny_write` set; a Bash call from `lib/` records its baseline at the top level and the post-call check restores the top-level policy, creating nothing under `lib/`.
- REV-GOM-001 (section G): a shared off baseline left by an interrupted call is replaced with `mode: block` by the next pre-call once the override is gone, and the following command's off override is restored. With ids (section H) call B restores against its own baseline while A's stale off baseline is left for pruning.
- REV-GOM-002 (section I): two overlapping off-mode calls with ids both exit 0 silently and the override stands. Without ids (section I2) the second post-call still finds the shared baseline consumed, removes the maintainer's override and refuses with the "baseline was missing" note: the residual the remediation summary names, failing safe.
- Section K: an id of `../../escape`, `a/b`, one with a space, an empty one, a non-ASCII one, or 129 characters uses the shared baseline and writes nothing outside `.soft-foundry/`; a 128-character id is accepted as a per-call baseline.
- Section L: a per-call baseline older than thirty minutes is deleted at the next pre-call; a young one is kept.
- Section M: a post-call whose id differs from its pre-call's finds no baseline and falls back to the committed policy, removing the maintainer's off override and refusing: the residual the remediation summary names, failing safe.
- Section N: a shared baseline without a `mode` key (an earlier version's) is restored against.

Environment: Ruby 3.3.6, Linux. The session carried `SOFT_FOUNDRY_PHASE` (set by `phase run`); `test/test_helper.rb` clears it and the provider keys when the suite loads, and the live check cleared `SOFT_FOUNDRY_GUARD` and `SOFT_FOUNDRY_PHASE` for every subprocess. `soft-foundry check`, `eval` and `ci` ran with the variable present and passed. The full suite ran in the background while the other checks ran; every check uses throwaway fixture directories.

## Failures

**CHECK-008 section J and CHECK-009 (finding VER-005, major).** Two overlapping Bash calls in block mode, both carrying a `tool_use_id`, as Claude Code sends when tool calls run in parallel:

1. Pre-call A records the policy in block mode under A's id.
2. A's command edits `.ai/policies/enforcement.yml` to `mode: warn`.
3. Pre-call B runs while A is still in flight and records the edited policy (`mode: warn`) as B's state before the call.
4. Post-call A restores block, exits 2, logs a tamper line.
5. Post-call B compares the policy with B's recorded state, "restores" it to `mode: warn`, exits 0 with `! warn guard: .ai/policies/enforcement.yml changed during the tool call and was restored to the state before it`, and logs a second tamper line.

The policy is left at `mode: warn` and the session continues with the guard weakened: REQ-GOM-002 ("a shell command that ... changes the guard's own configuration ... is still restored") does not hold under overlap. On the tree of the first verification (085de48, one shared baseline kept while young) the same scenario ends with the policy in block mode, because B's pre-call kept A's baseline and B's post-call found it consumed and fell back to the committed policy. The remediation therefore trades the fail-safe REV-GOM-002 behaviour under overlap for a fail-open one in block and warn mode; the minitest `test_overlapping_calls_in_block_mode_each_restore_against_their_own_state` exercises call A's post-call only and does not reach step 5. The guard log does record two tamper lines for the two post-calls, so the event is visible after the fact. No code was changed by this phase; the finding is for review and judgment.

**CHECK-012 (finding VER-008, major, outside this change's diff).** During this session a Bash tool call left the shell in `changes/guard-off-mode/06-verification/`. The installed PostToolUse hook ran there, reported "the pre-call baseline was missing, so the committed policy was used", wrote a copy of the committed policy to `changes/guard-off-mode/06-verification/.ai/policies/enforcement.yml`, a guard log and a shared baseline without a `mode` key under a new `.soft-foundry/` beside it, and exited 2. This is the subdirectory behaviour REQ-GOM-003 fixes. It recurred because the hook wrapper installed in `.claude/settings.json` (`Hooks::GUARD_COMMAND`, unchanged by this change) runs `ruby -Ilib exe/soft-foundry` only when `./exe/soft-foundry` exists in the shell's directory and otherwise runs the `soft-foundry` gem on PATH; on this machine that gem is a 0.24.0 build from 01:50, before this change, whose guard has no `mode`, no `call_id` and no top-level resolution. The code under test resolves the top level correctly (CHECK-001 AC-GOM-004, CHECK-008 LIVE-D). The stray files were read, recorded in `evidence/stray-subdir-write.log`, and removed from the phase directory; nothing outside it was changed. The same wrapper path explains at least one of the per-call baselines left behind at the top level (VER-007).

CHECK-011 is skipped, not failed: AC-GOM-006 is a should criterion about documents the documentation phase has to write again (finding VER-001).

Observations for later phases:

- VER-001: AC-GOM-006 is unverifiable until the documentation phase reruns; the remediation summary (REV-GOM-005) says README.md, `docs/user/guard-hook.md` and the FAQ must describe per-call baselines and the remaining no-id conditions. The verification skill may not read the DOCS group in any case. Review should read them against the code as the criterion asks.
- VER-002 (carried from the first verification, now observed): the installed hook command (`Hooks::GUARD_COMMAND`, `lib/soft_foundry/hooks.rb`) tests `[ -x exe/soft-foundry ] && [ -f lib/soft_foundry.rb ]` relative to the shell's directory and otherwise falls back to a `soft-foundry` on PATH. From a subdirectory of this repository with no gem installed, no guard check happens at all; with a gem installed, the gem's guard runs instead of the repository's (CHECK-012, VER-008). The scripted live check invokes the executable directly, so it does not cover the wrapper.
- VER-008 (major, outside this change's diff; CHECK-012): with the hooks as installed on this machine, a tool call whose shell is in a subdirectory of the repository is guarded by the `soft-foundry` gem on PATH, here a pre-change build with the same version number, so the subdirectory defect (stray `.ai/policies/enforcement.yml` and `.soft-foundry/` under the subdirectory, a false "no baseline" tamper line, exit 2) recurs on this machine and the off-mode and per-call-baseline behaviour of this change does not apply there. A fix would be in the wrapper command (resolve the top level in the shell, or prefer the repository's checkout) or in the install procedure; both are outside this change's diff, and the gem on this machine is machine-local state. The stray files were removed from the phase directory after being recorded.
- VER-003 (carried, pre-existing, outside this change's diff): `Guard#shell_paths` expands glob characters in Bash tokens against the root with `FNM_DOTMATCH`, so a quoted regex such as `grep -q "runs, .* assertions"` is read as the glob `.*`, matches `.soft-foundry`, and the pre-call hook refuses the command. Not held against the change.
- VER-004 (updated): the thirty-minute young-baseline rule now applies to the shared baseline only, and a young shared baseline recording off is replaced when the mode is block or warn (section G). A young shared block or warn baseline left by an interrupted no-id call still wins over a later off override until a `guard --after` clears it. Per-call baselines left by a call whose post-call never ran stay until pruned at a later pre-call (section L).
- VER-006: without an id (Codex, Grok), two overlapping off-mode calls still end with the maintainer's override removed and the second call refused with the "baseline was missing" note (section I2), as the remediation summary states. Fails safe; AC-GOM-001 is a single call and passes.
- VER-007: a post-call whose id is not its pre-call's falls back to the committed policy, removing the maintainer's off override and refusing (section M). The remediation summary relies on Claude Code sending the same `tool_use_id` in both payloads. In this session `.soft-foundry/guard-baselines/` held four per-call baselines that stayed after their calls had completed while later calls' baselines were consumed; one belongs to the background full-suite call still running, and one call changed directory to a scratch directory so its post-call ran outside the repository. The others were not diagnosed. Pruning bounds the growth; a leftover per-call baseline is never read by another call.

## Evidence

All under `evidence/`, each listed with its SHA-256 in `evidence/manifest.yml`:

- `full-suite.log`: `bundle exec rake test` on tree 41f2cc0 (CHECK-003), with start and end timestamps and exit status.
- `guard-off-mode-test.log`: the test file alone (CHECK-001).
- `red-commit-run.log`: the test file against the RED tree 952dfff (CHECK-002).
- `guard-existing-tests.log`: the existing guard tests (CHECK-004).
- `check.log`, `eval.log`, `ci.log`: `soft-foundry check`, `eval`, `ci` (CHECK-005..007); each ends with the command's exit status.
- `live-hook-check.rb`, `live-hook-check.log`: the live check's script and its output (CHECK-008).
- `overlap-compare.rb`, `overlap-compare.log`: the section J scenario on both trees (CHECK-009).
- `syntax-check.log`: `ruby -wc` (CHECK-010).
- `stray-subdir-write.log`: what the installed hooks did from a subdirectory in this session, with the stray files' contents and the gem comparison (CHECK-012).

No payload in this evidence contains hidden, zero-width, bidirectional or control characters; the only non-ASCII text is the `✓`/`✗`/`!` outcome marks the tool prints and the `ünïcode` id in section K, shown as plain accented letters.

Evidence generated for a different implementation commit is stale.
