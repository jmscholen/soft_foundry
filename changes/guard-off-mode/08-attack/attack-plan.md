# Attack Plan

Commit attacked: e477c54cd29763b3311aef4bc707c5dec8570461 (HEAD of change/guard-off-mode).
The guard code last changed at 65414a4 (GREEN REM-002) and is unchanged since, so this
tree holds the guard change under test, including the per-call baseline directory
remediation added. Change size from `soft-foundry change size --phase attack`:
`full_route_sweep` (whole repository, no scope declared). The change's exposed surface
is the guard hook's two entry points and the baseline files it keeps, so the full
sweep reduces to those surfaces plus the shared and per-call baseline state; there is
no route table.

This is the second attack of the change: the first (at e6511e9) was reset by `phase
reopen` after review REV-GOM-001/002, and remediation REM-001/REM-002 then replaced
the single shared baseline with a baseline per tool call. The four shared-path cases
are rerun at this HEAD; four new cases attack the per-call baseline surface.

## Intent to challenge
The change makes the guard's off mode hold while the post-call restore is installed
(REQ-GOM-001), without giving a shell command a way to switch the guard off and keep
it off (REQ-GOM-002); it makes both hooks act on the repository's top level from any
directory (REQ-GOM-003); and it logs a tamper line only for a real restore
(REQ-GOM-004). The adversary's goal is to disable the guard, keep it disabled, or
make its state act on the wrong place or the wrong call, through tool calls alone.

## The attacker
A steered coding session that reaches the change through shell and file tool calls:
the guard's own threat model. The session cannot edit the guard's configuration
directly (the pre-call hook refuses a write or a command that names it) and cannot
read the environment variable. Out of scope, per the skill: a party with write access
editing the change record, the control plane, or git history; `rules`, `risk`, and
`track` in metadata remain an open guard-work gap and are noted, not scored.

## Threats mapped
- THREAT-001 (authorization): a shell command disables the guard or weakens it and
  the change survives the post-call restore. Maps to REQ-GOM-002, AC-GOM-003.
- Derived from the change's own requirements:
  - the off-mode guarantee (REQ-GOM-001, AC-GOM-001/003) under an adversarial baseline
    state;
  - top-level resolution (REQ-GOM-003, AC-GOM-004) under an adversarial directory
    layout;
  - the per-call baseline inheritance remediation added (REQ-GOM-002) under planted,
    poisoned, and malformed per-call baseline files.

## Adversarial journeys
Executed in ephemeral git repositories built from a copy of `.ai/` and a synthetic
`lib/app.rb`, driving the real `soft-foundry guard` pre-call and post-call hooks
in-process through `SoftFoundry::CLI`, exactly as the installed hook invokes them. The
harnesses are `evidence/attack-probe.rb` (shared-baseline path, ATTACK-001..004) and
`evidence/percall-probe.rb` (per-call baseline directory, ATTACK-005..008); their
outputs are the matching `.log` files.

1. ATTACK-001 — a command that, during the call, writes an off override and edits the
   committed policy to off. Expected: restored and refused (AC-GOM-003).
2. ATTACK-002 — the documented residual: a single command that also rewrites the
   shared baseline to claim the pre-call mode was off. Two parts: whether the
   block-mode pre-call refuses a command that names the baseline, and whether the
   residual succeeds once the heuristic is evaded.
3. ATTACK-003 — the young-baseline window on the shared path: a block-mode command
   records a baseline, the maintainer then sets an off override, and the next command
   runs. Does the off override stand (REQ-GOM-001)?
4. ATTACK-004 — a nested git repository planted in a subdirectory. Does top-level
   resolution still reach the real repository root, or does it stop at the nested
   repo (REQ-GOM-003)?
5. ATTACK-005 — the REM-002 defense: a planted per-call baseline recording off. Is it
   inherited by a later call while the guard is block? Expected: not inherited.
6. ATTACK-006 — a planted per-call baseline recording block and an attacker policy
   (warn). Does a later call inherit the files and restore the policy to warn,
   downgrading enforcement and persisting across calls?
7. ATTACK-007 — a malformed per-call baseline (a YAML list). Does the pre-call crash
   and skip the permission decision for the call?
8. ATTACK-008 — does the ATTACK-007 crash persist across later shell calls while the
   malformed file lives?

Injection, XSS, SSRF, path traversal across routes, mass assignment, and identifier
substitution do not apply: the change exposes no HTTP, template, SQL, or
deserialization surface. It reads a hook payload (handled as structured JSON, with a
parse failure treated as no payload) and writes YAML it generates itself. These
classes are recorded N/A in `cases.yml` with that justification.

## Safety boundary
Local, ephemeral, synthetic-data only. No production, third-party, destructive, or
credential-sensitive action was taken or is required. The repository under test is a
throwaway temp directory per case; the real repository was not modified.
