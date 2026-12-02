# Attack Results

Commit SHA: e6511e9c5f73e2d3d622fccbb4606ca701cadd9d (change/guard-off-mode HEAD;
guard code last changed at faec703 and unchanged since). Change size:
`full_route_sweep`. Performed in this open session, not a fresh `phase run` session
(see the handoff `executed_by: null` advisory); the attack was directed at the
change's two hook surfaces and its must acceptance criteria.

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
| ATTACK-004 | THREAT-001 | REQ-GOM-003 | violated (new follow-up) | evidence/attack-probe.log |

## What held
ATTACK-001 confirms the central security guarantee (AC-GOM-003, REQ-GOM-002). A
command that writes an off override and edits the committed policy to off during the
call is fully restored: the post-call check exits 2, removes the override, restores
the policy, logs a tamper line, and the mode afterwards is block. The pre-call hook
also refuses a command that directly names the guard's own configuration, including
the new baseline file (ATTACK-002 part A, exit 2). The design choice to record the
pre-call mode in the baseline, rather than read the mode after the call, closes the
"switch off during the call" path.

## Violations found
Three results are marked violated. None is a new way for an attacker to disable the
guard and keep it disabled through the normal pre-call path; each is characterized
below, and none is marked blocking.

- **ATTACK-002 — accepted residual (minor).** A single command that rewrites both
  the guard configuration and `.soft-foundry/guard-baseline.yml` in one call can make
  the post-call check believe the pre-call mode was off, so the off override it wrote
  survives. The block-mode pre-call refuses any command that names the baseline (part
  A), so this requires evading the shell path heuristic (for example building the
  name in a shell variable). This is the residual the specification already accepts
  (REQ-GOM-002 rationale; the residual recorded in changes/factory-readiness) and
  that `enforcement.yml` documents the guard cannot fully close. No new exposure; the
  gate's staleness check and review are the backstop.

- **ATTACK-003 — off override does not stand in the young-baseline window (major,
  fails safe).** When a block-mode or warn-mode command recorded a baseline less than
  thirty minutes earlier and the maintainer then sets an off override, the next
  command keeps the old baseline (its recorded mode is block), so the post-call
  restore deletes the just-set off override, refuses the command (exit 2), and logs a
  tamper line. REQ-GOM-001's promise that an off override stands is not met inside
  this window. The failure is toward enforcement: the guard stays in block mode, so
  no illegitimate action is enabled; a maintainer is inconvenienced and sees a tamper
  line they did not cause. This is the behavior recorded as verification finding
  VER-004 and accepted there as a decision (the thirty-minute young-baseline rule);
  `soft-foundry guard --after` once clears the stale baseline.

- **ATTACK-004 — nested git repository defeats top-level resolution (major,
  follow-up).** The change resolves the root with `Git#toplevel`. A nested git
  repository planted in a subdirectory (reachable from a guarded session, for example
  `git init lib/vendor`, which the implementation skill may run) makes `toplevel`
  return the nested repo. The guard then treats the nested repo as the root: it finds
  no control plane there, so no skill's permissions apply and tool calls inside that
  subtree are unguarded, and the post-call check writes `.soft-foundry/` under the
  subdirectory rather than at the real top. For an ordinary subdirectory (no nested
  `.git`) resolution reaches the real top and REQ-GOM-003 holds, as AC-GOM-004 and the
  verification live check show; the gap is specific to a nested repository. The guard
  is documented as best-effort and not a sandbox (`enforcement.yml`), backstopped by
  the gate's staleness check, review, and an OS sandbox; a nested-repo root confusion
  is another residual of that kind. Carried as guard work rather than a blocker on
  this change.

## Not applicable
Injection (SQL, command, template), XSS, CSRF, SSRF, route path traversal, mass
assignment, identifier substitution, and resource exhaustion do not apply: the change
exposes no HTTP, template, SQL, or deserialization surface and serves no tenant
records. It reads a hook payload as structured JSON (a parse failure is treated as no
payload) and writes YAML it generates. Justifications are in `cases.yml`.

## Blocked cases and reason
None. No model-provider refusal occurred; every case executed within the authorized
local envelope.

## Evidence
Under `evidence/`, each with its SHA-256 in `evidence/manifest.yml`:
- `attack-probe.rb`: the adversarial harness (four cases, in-process hook driver).
- `attack-probe.log`: its output.

No payload in this evidence contains hidden, zero-width, bidirectional, or control
characters; the only non-ASCII text is the outcome marks the tool itself prints.

Environment note: this session carries `SOFT_FOUNDRY_PHASE=attack`. The harness's hook
driver clears that variable (and `SOFT_FOUNDRY_GUARD`) for every guard invocation, so
each case used the mode and skill its scenario sets, not the session marker. One
diagnostic line in the log that calls `active` without the driver (skill at the real
top) reflects the inherited marker and is not part of a case assertion.
