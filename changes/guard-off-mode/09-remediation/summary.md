# Remediation

## Finding references
- **REV-GOM-001 (blocking), from 13-review.** A baseline recorded in off mode was kept for thirty minutes whatever the mode now, and `check_after!` skipped the restore whenever the baseline it found said off. After an interrupted off-mode command (or any Codex shell call, which has no post-call hook), a maintainer who turned the guard back on left that baseline in place, and the next command could write an off override that was never restored, with no output and no log line. Fails open; REQ-GOM-002 and AC-GOM-003 unmet in a reachable state. Reproduced as REV-PROBE-1.
- **REV-GOM-002 (major), from 13-review.** Two overlapping shell calls in off mode: the second post-call found the shared baseline consumed by the first, fell back to the committed policy, removed the override, and refused with a false tamper line. Fails safe; AC-GOM-001 unmet under overlap. Reproduced as REV-PROBE-2. Same root cause as attack ATTACK-003.
- **REV-GOM-003 (minor).** No tests for the legacy baseline without a mode, the young-baseline interaction, or the overlap.

## Root cause
One shared baseline file was read by whichever post-call came next, not by the call that wrote it.

## Changes made
- RED `952dfff` (six tests in `test/guard_off_mode_test.rb`; four failed, reproducing REV-PROBE-1 and REV-PROBE-2).
- GREEN (the commit this handoff names):
  - A host that names each tool call (Claude Code's `tool_use_id`, documented in the PreToolUse and PostToolUse payloads on the Claude Code hooks reference) gets a baseline per call in the guard's per-call baseline directory (`Guard::BASELINE_DIR`); `guard --after` now reads the payload's id and checks only the baseline that call's pre-call wrote. Ids are limited to letters, digits, `_` and `-` (at most 128); anything else uses the shared baseline.
  - Without an id (Codex, Grok), the shared baseline (`Guard::BASELINE`) keeps the thirty-minute rule, except that a young shared baseline recording off is replaced when the mode now is block or warn: a command can only turn the guard off, so that change was the maintainer's.
  - Per-call baselines older than thirty minutes (a post-call that never ran) are pruned at the next pre-call.
- Requirement effect: none relaxed. REQ-GOM-001 now holds under overlap; REQ-GOM-002 holds after an interrupted off-mode call.

## Residual, for judgment
- The hooks reference documents `tool_use_id` in both payloads but does not state in words that one call's two values match. If they ever differ, a post-call finds no baseline for its id and uses the committed-policy fallback, which fails closed.
- Without an id, overlapping calls still share one baseline (REV-GOM-002 for Codex and Grok, fails safe); Codex has no post-call hook at all.
- Attack ATTACK-F3 (a planted nested git repository makes the guard pick the wrong root) and the accepted same-user routes stand.

## Documentation owed
REV-GOM-005: README.md "Runtime enforcement", `docs/user/guard-hook.md`, and the FAQ describe per-call baselines and the remaining no-id conditions; the documentation phase reruns. The policy header sentence "a command that switches the guard off is undone" is true again.

## Evidence invalidated
Verification at `085de48`, attack at `e6511e9`, documentation at `4e28fe5`, review at `b899124` (all reset to pending by `phase reopen`).

## Required reruns
Verification, attack, documentation, review, and judgment, each through `phase run`.

## REM-002 (from the second 06-verification, fresh claude session)
- **Finding.** VER-005, CHECK-009 (LIVE-J), fails open: with a baseline per call, call B's pre-call ran while call A's change to the guard's configuration was in progress and recorded the changed state; B's post-call then restored that changed state after A's post-call had undone it, leaving the policy at warn. The single shared baseline of REM-005 in changes/factory-readiness had prevented exactly this by keeping a young baseline; REM-001 here lost it.
- **Root cause.** A per-call baseline captured the files as they were, without regard to another call that was still open.
- **Changes.** RED `d38ce24` (both orders of A and B; an interrupted off-mode call not inherited once the guard is on) and `a681f3e` (hooks install clears per-call baselines). GREEN (the commit this handoff names): a call that begins while another call's baseline is outstanding inherits the oldest outstanding baseline's files and mode, since the state before that call is the state before this one too; an outstanding baseline recording off is not inherited when the mode now is block or warn (only the maintainer turns the guard on). `hooks install` and `hooks uninstall` clear per-call baselines as well as the shared one.
- **Not a code defect: CHECK-012.** From a subdirectory, this repository's hook wrapper runs the gem on PATH, which was built before this change; it wrote stray files (cleaned by the verification session, none committed). The gem was rebuilt from this branch after REM-002. In an installed repository the hook runs the installed gem, which carries the fix once released.
- **Residual, unchanged in kind.** Within thirty minutes of an interrupted call, a later call inherits that call's baseline, so a maintainer's hand edit to the guard's configuration made in that window is restored (fails safe); rerunning `soft-foundry hooks install --claude` clears it.
- **Remediation rounds.** This is round 2 of the 2 the convergence rules allow; another blocking finding parks the change for the maintainer.
- **Evidence invalidated and reruns.** Verification at `aa9ec3d`. Verification, attack, documentation, review, and judgment rerun through `phase run`.
