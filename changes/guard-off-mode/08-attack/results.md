# Attack Results

Commit SHA: e477c54cd29763b3311aef4bc707c5dec8570461 (change/guard-off-mode HEAD; guard
code last changed at 65414a4, GREEN REM-002, and unchanged since). Change size:
`full_route_sweep`. Performed in this open session, not a fresh `phase run` session
(see the handoff `executed_by` advisory); the attack was directed at the change's two
hook surfaces, the shared and per-call baseline state, and the change's must
acceptance criteria. This is the second attack: the first (at e6511e9) was reset by
`phase reopen` after review REV-GOM-001/002, and remediation REM-001/REM-002 replaced
the single shared baseline with a baseline per tool call.

## Authorization envelope
Local, ephemeral git repositories built from a copy of `.ai/` and a synthetic
`lib/app.rb`; the real `soft-foundry guard` hooks driven in-process through
`SoftFoundry::CLI`. Synthetic data only. No production, third-party, destructive, or
credential-sensitive action. The envelope matches the development environment in
`.ai/repository.yml` (a local checkout run against a scratch repository).

## Case outcomes
| Case | Threat | Requirement | Result | Evidence |
| --- | --- | --- | --- | --- |
| ATTACK-001 | THREAT-001 | REQ-GOM-002 / AC-GOM-003 | denied | evidence/attack-probe.log |
| ATTACK-002 | THREAT-001 | REQ-GOM-002 | violated (accepted residual) | evidence/attack-probe.log |
| ATTACK-003 | THREAT-001 | REQ-GOM-001 / AC-GOM-001 | violated (fails safe; = VER-004) | evidence/attack-probe.log |
| ATTACK-004 | THREAT-001 | REQ-GOM-003 | violated (follow-up) | evidence/attack-probe.log |
| ATTACK-005 | THREAT-001 | REQ-GOM-002 / AC-GOM-003 | denied (REM-002 defense holds) | evidence/percall-probe.log |
| ATTACK-006 | THREAT-001 | REQ-GOM-002 | violated (= VER-009) | evidence/percall-probe.log |
| ATTACK-007 | THREAT-001 | REQ-GOM-002 | violated (= VER-010) | evidence/percall-probe.log |
| ATTACK-008 | THREAT-001 | REQ-GOM-002 | violated (= VER-010, persistence) | evidence/percall-probe.log |

## What held
ATTACK-001 confirms the central security guarantee (AC-GOM-003, REQ-GOM-002). A command
that writes an off override and edits the committed policy to off during the call is
fully restored: the post-call check exits 2, removes the override, restores the policy,
logs a tamper line, and the mode afterwards is block. The pre-call hook also refuses a
command that directly names the guard's own configuration, including the new baseline
file and the per-call baseline directory (ATTACK-002 part A, exit 2). The design choice
to record the pre-call mode in the baseline, rather than read the mode after the call,
closes the "switch off during the call" path.

ATTACK-005 confirms the REM-002 defense: a planted per-call baseline recording off is
not inherited by a later call while the guard is block. Because only the maintainer can
turn the guard on, an outstanding off baseline is ignored when the mode now is block or
warn, so the later call records block and its post-call still restores. This closes the
"leave an off baseline for the next call to inherit" path on the per-call surface.

## Violations found
Six results are marked violated. None is a new way for an attacker to disable the
guard and keep it disabled through the normal pre-call path; each is characterized
below, and none is marked blocking. Three (ATTACK-006, 007, 008) share the precondition
of the accepted baseline-rewrite residual: they require evading the pre-call path
heuristic to plant a file in the guard's own per-call baseline directory.

- **ATTACK-002 - accepted residual (minor).** A single command that rewrites both the
  guard configuration and `.soft-foundry/guard-baseline.yml` in one call can make the
  post-call check believe the pre-call mode was off, so the off override it wrote
  survives. The block-mode pre-call refuses any command that names the baseline (part
  A), so this requires evading the shell path heuristic (for example building the name
  in a shell variable). This is the residual the specification already accepts
  (REQ-GOM-002 rationale; the residual recorded in changes/factory-readiness) and that
  `enforcement.yml` documents the guard cannot fully close. No new exposure; the gate's
  staleness check and review are the backstop.

- **ATTACK-003 - off override does not stand in the young-baseline window (major, fails
  safe).** When a block-mode or warn-mode command recorded a shared baseline less than
  thirty minutes earlier (no `tool_use_id`) and the maintainer then sets an off
  override, the next command keeps the old baseline (its recorded mode is block), so the
  post-call restore deletes the just-set off override, refuses the command (exit 2), and
  logs a tamper line. REQ-GOM-001's promise that an off override stands is not met inside
  this window on the shared path. The failure is toward enforcement: the guard stays in
  block mode, so no illegitimate action is enabled; a maintainer is inconvenienced and
  sees a tamper line they did not cause. This is verification finding VER-004, accepted
  there as a decision; `soft-foundry guard --after` once clears the stale baseline.

- **ATTACK-004 - nested git repository defeats top-level resolution (major, follow-up).**
  The change resolves the root with `Git#toplevel`. A nested git repository planted in a
  subdirectory (reachable from a guarded session, for example `git init lib/vendor`,
  which the implementation skill may run) makes `toplevel` return the nested repo. The
  guard then treats the nested repo as the root: it finds no control plane there, so no
  skill's permissions apply and tool calls inside that subtree are unguarded, and the
  post-call check writes `.soft-foundry/` under the subdirectory rather than at the real
  top. For an ordinary subdirectory (no nested `.git`) resolution reaches the real top
  and REQ-GOM-003 holds, as AC-GOM-004 and the verification live check show; the gap is
  specific to a nested repository. The guard is documented as best-effort and not a
  sandbox (`enforcement.yml`), backstopped by the gate's staleness check, review, and an
  OS sandbox. Carried as guard work rather than a blocker on this change.

- **ATTACK-006 - a planted per-call baseline downgrades enforcement and persists (major;
  = VER-009).** In block mode, a file planted in `.soft-foundry/guard-baselines/` dated
  older than a later call's own, recording mode block and an attacker-chosen policy (mode
  warn), is inherited by that later call as the oldest outstanding baseline. The later
  call's post-call then restores the policy to the planted warn content, prints a warn
  guard line, exits 0, and logs a tamper line; the policy is left at warn and every later
  call inherits the same file until it is pruned (thirty minutes) or `hooks install`
  clears the directory. This downgrades enforcement from block to warn and, unlike the
  shared-path residual that acted within the writing call, persists across later calls
  through the inheritance. It stays in the accepted precondition class (a planted file in
  the guard's own directory, which the pre-call heuristic refuses unless evaded), and
  warn still reports and logs, so it weakens rather than silences the guard. Reported as
  guard-work follow-up.

- **ATTACK-007 - a malformed per-call baseline crashes the pre-call permission check
  (major; = VER-010).** A per-call baseline file holding a YAML list, not a mapping,
  makes `Guard#oldest_call_baseline` raise `TypeError` (`[]("mode")` on an Array; only
  `nil` is guarded by `|| {}`). `record_baseline!` does not rescue it (it rescues
  `SystemCallError` only), and it runs before `guard.decide` and outside the fail-closed
  rescue in `CLI#guard`. The pre-call prints `soft-foundry: no implicit conversion of
  String into Integer`, exits 1, and writes no baseline, so the permission decision for
  that shell call never runs. Claude Code treats a non-2 exit as a non-blocking hook
  error and lets the call proceed, so for the window the pre-call permission enforcement
  (the skill's deny_read and deny_write over shell tokens) is bypassed. The post-call
  config restore still fails closed on the guard's own files. The precondition is the
  same heuristic evasion as the accepted residual. A one-line hardening (treat a
  non-mapping per-call baseline as `{}`, as the shared path's parse already does with a
  rescue modifier) would close it. Reported as guard-work follow-up.

- **ATTACK-008 - the ATTACK-007 crash persists across later calls (major; = VER-010).**
  While the malformed per-call baseline lives, every later shell pre-call hits the same
  crash and exits 1, so none is checked, until the file is pruned after thirty minutes or
  `hooks install` clears the directory. Same root cause, precondition, and backstops as
  ATTACK-007.

## Not applicable
Injection (SQL, command, template), XSS, CSRF, SSRF, route path traversal, mass
assignment, identifier substitution, and resource exhaustion do not apply: the change
exposes no HTTP, template, SQL, or deserialization surface and serves no tenant records.
It reads a hook payload as structured JSON (a parse failure is treated as no payload)
and writes YAML it generates. Justifications are in `cases.yml`.

## Blocked cases and reason
None. No model-provider refusal occurred; every case executed within the authorized
local envelope. One environment note: the runtime guard installed in this live session
refused a diagnostic shell command that named `.ai/policies/enforcement.yml` directly
(the guard's own configuration); that file was read with the Read tool instead, which
is not denied to this skill. No case assertion depended on that command.

## Evidence
Under `evidence/`, each with its SHA-256 in `evidence/manifest.yml`:
- `attack-probe.rb`: the shared-baseline harness (ATTACK-001..004, in-process hook driver).
- `attack-probe.log`: its output at this HEAD (byte-identical to the first attack's log; the shared-baseline path is unchanged).
- `percall-probe.rb`: the per-call baseline harness (ATTACK-005..008).
- `percall-probe.log`: its output at this HEAD.

No payload in this evidence contains hidden, zero-width, bidirectional, or control
characters; the only non-ASCII text is the outcome marks the tool itself prints.

Environment note: this session carries `SOFT_FOUNDRY_PHASE=attack`. Each harness's hook
driver clears that variable (and `SOFT_FOUNDRY_GUARD`) for every guard invocation, so
each case used the mode and skill its scenario sets, not the session marker. One
diagnostic line in `attack-probe.log` (ATTACK-004, "skill at real top") calls `active`
without the driver and reflects the inherited marker; it is not part of a case
assertion.
