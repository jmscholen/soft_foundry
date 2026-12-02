# User Instructions

Change `guard-off-mode` (light track, risk medium, type fix). Documentation written at commit 4e28fe5 (the attack record; guard code last changed at faec703).

## Validated capability

The guard's off mode holds while the post-call restore hook is installed, without giving a shell command a way to switch the guard off and keep it off; both guard hooks act on the repository's top level from any directory inside the checkout; a tamper line is written only when the post-call check restored something.

Grounding. This change ran on the light track, which has no evaluation phase (`07-evaluation/` is still at its template). The claims below are grounded in the verification checks and the attack cases that exercised the real hooks, and the pages name those checks instead of EVAL IDs:

| Behaviour | Criteria | Evidence |
| --- | --- | --- |
| An off override file stands through a shell command; the post-call check is silent, exits 0, writes no tamper line | AC-GOM-001 (REQ-GOM-001) | verification CHECK-001, CHECK-008 |
| `SOFT_FOUNDRY_GUARD=off` stands, and so does an uncommitted policy edit made before the command | AC-GOM-002 (REQ-GOM-001) | verification CHECK-001, CHECK-008 |
| A command in block mode that writes an off override or edits the policy's mode is restored, refused with exit 2 and a `fail guard` line, and logged; the mode afterwards is block | AC-GOM-003 (REQ-GOM-002) | verification CHECK-001, CHECK-008; attack ATTACK-001 |
| From a subdirectory, a write to a denied path is refused and a top-level policy edit is restored at the top level with nothing created under the subdirectory | AC-GOM-004 (REQ-GOM-003) | verification CHECK-001, CHECK-008 |
| No baseline and nothing to restore: exit 0, no output, no log line | AC-GOM-005 (REQ-GOM-004) | verification CHECK-001, CHECK-008 |
| The fail line keeps its outcome word first | REQ-GOM-005 | verification CHECK-008 |
| Block and warn from the top level unchanged; suite, check, eval, ci pass | AC-GOM-007 (REQ-GOM-006) | verification CHECK-003 to CHECK-007 |

Known gaps documented alongside, each from evidence: a block-mode baseline younger than thirty minutes wins over a later off override until `guard --after` clears it (attack ATTACK-003, verification VER-004); a nested git repository resolves as the top level (attack ATTACK-004); one command rewriting configuration and baseline together (attack ATTACK-002, the residual the specification accepts); the installed hook command runs nothing from a subdirectory of a source checkout with no gem on PATH (verification VER-002).

## Who can use it

- **Maintainer.** Sets the mode for their own machine with `.soft-foundry/enforcement.yml` or `SOFT_FOUNDRY_GUARD`, and edits the guard's configuration in their own shell between tool calls. The off override now holds while the hook is installed.
- **Agent session.** Runs tool calls under the active skill from any directory in the checkout. It may not change the guard's configuration; a change it makes during a shell command is restored when the mode before the command was block or warn.
- **Reader of a transcript or the guard log.** Sees a tamper line only when something was restored.

## Steps

Turn the guard off on one machine:

1. In your own shell, between tool calls, write `.soft-foundry/enforcement.yml` with `mode: "off"` (quoted), or export `SOFT_FOUNDRY_GUARD=off` into the environment the hooks run in.
2. If a shell command was interrupted before its post-call check less than thirty minutes ago, run `soft-foundry guard --after` once first so the stale block-mode baseline does not delete your override.
3. Run `soft-foundry doctor` to see the mode in effect and its source.
4. Run a tool call. The guard prints nothing; the override is still there afterwards.

Work from a subdirectory:

1. Change directory anywhere inside the checkout, in a repository where the installed hook command can find `soft-foundry` (the gem on PATH, or `exe/soft-foundry` relative to that directory).
2. Tool calls are checked against the active skill's sets as from the top level; the post-call check compares and restores the top-level configuration.

## Expected result

- Off mode: no guard output, exit 0 from both hooks, the override file and any pre-existing policy edit untouched, no new line in `.soft-foundry/guard.log`.
- A command that tries to switch the guard off in block mode: the configuration is restored, the override removed, one tamper line is logged, the command is refused with `✗ fail guard: <files> changed during the tool call and were restored to the state before it (tamper logged to .soft-foundry/guard.log; mode: block)`, and the mode is still block.
- Subdirectory: refusals read as from the top level; nothing is created under the subdirectory.

## Troubleshooting

- **I set `mode: "off"` and the next command was refused with a tamper line I did not cause.** A block-mode baseline from an interrupted command was younger than thirty minutes; the check restored against it and deleted the override. Run `soft-foundry guard --after` once, then set the override again (ATTACK-003, VER-004).
- **`mode: off` without quotes left the guard in block mode.** YAML reads a bare `off` as false, which is not a mode, so the file is ignored. Quote it (pre-existing behaviour, guard-docs-and-hooks).
- **Nothing is guarded from a subdirectory in my checkout of Soft Foundry itself.** The hook command looks for `exe/soft-foundry` relative to the shell's directory and then for `soft-foundry` on PATH; with neither it runs nothing. Install the gem or work from the top level (VER-002).
- **Calls inside a nested git repository were not checked.** The nested repository resolves as the top level and has no control plane. Remove or avoid the nested `.git` while working on a change branch (ATTACK-004).

## Pages changed

- `docs/user/guard-hook.md`: provenance updated; new sections "Turn the guard off" and "Work from a subdirectory"; the mode-change, interrupted-command, refusal-table and gaps sections revised. Stale sentence replaced: "Neither file can be written from inside a guarded session" (an absolute the attack results bound).
- `README.md`, "Runtime enforcement: the guard hook": the stale known gap "a shell that has changed into a subdirectory is not guarded" replaced by the top-level resolution and its two limits; the restore paragraph now states the mode-before-the-call rule, off mode, and the tamper-only-on-restore rule in place of "refuses with the mode read after the restore"; `off` defined as also restoring nothing.
- `docs/user/README.md`: the guard-hook row's coverage and "last verified by" column.

## Evidence sources

Requirements REQ-GOM-001 to REQ-GOM-006 and criteria AC-GOM-001 to AC-GOM-007 (`02-specification/`). Verification CHECK-001 to CHECK-009 and findings VER-001 to VER-004 (`06-verification/results.md`, `tests.yml`). Attack ATTACK-001 to ATTACK-004 (`08-attack/results.md`). No EVAL journey exists for this change: `07-evaluation/` is pending, optional on the light track. Unchanged behaviour on the guard page keeps its grounding in guard-docs-and-hooks EVAL-001 to EVAL-005, EVAL-008 and EVAL-009.
