# User Instructions

Change `guard-off-mode` (light track, risk medium, type fix). Documentation written at commit fd23228 (the attack record; guard code last changed at GREEN 65414a4, REM-002, and unchanged since). Second documentation pass: the first (at 4e28fe5, applied at b899124) described one shared baseline and was reset by `phase reopen` after review REV-GOM-001 and REV-GOM-002; remediation REM-001 and REM-002 replaced it with a baseline per tool call, and this pass rewrites the pages for that design.

## Validated capability

The guard's off mode holds while the post-call restore hook is installed, without giving a shell command a way to switch the guard off and keep it off through the pre-call path; each shell call's post-call check reads the baseline its own pre-call wrote, so overlapping calls neither undo a maintainer's override nor restore a state one of them changed mid-call; both guard hooks act on the repository's top level from any directory inside the checkout; a tamper line is written only when the post-call check restored something.

Grounding. This change ran on the light track, which has no evaluation phase (`07-evaluation/` is still at its template). The claims below are grounded in the verification checks and the attack cases that exercised the real hooks, and the pages name those checks instead of EVAL IDs:

| Behaviour | Criteria | Evidence |
| --- | --- | --- |
| An off override file stands through a shell command; the post-call check is silent, exits 0, writes no tamper line | AC-GOM-001 (REQ-GOM-001) | verification CHECK-001, CHECK-008 |
| `SOFT_FOUNDRY_GUARD=off` stands, and so does an uncommitted policy edit made before the command | AC-GOM-002 (REQ-GOM-001) | verification CHECK-001, CHECK-008 |
| A command in block mode that writes an off override or edits the policy's mode is restored, refused with exit 2 and a `fail guard` line, and logged; the mode afterwards is block | AC-GOM-003 (REQ-GOM-002) | verification CHECK-001, CHECK-008; attack ATTACK-001 |
| From a subdirectory, a write to a denied path is refused and a top-level policy edit is restored at the top level with nothing created under the subdirectory | AC-GOM-004 (REQ-GOM-003) | verification CHECK-001, CHECK-008, CHECK-012 |
| No baseline and nothing to restore: exit 0, no output, no log line | AC-GOM-005 (REQ-GOM-004) | verification CHECK-001, CHECK-008 |
| The fail line keeps its outcome word first | REQ-GOM-005 | verification CHECK-008 |
| Block and warn from the top level unchanged; suite, check, eval, ci pass | AC-GOM-007 (REQ-GOM-006) | verification CHECK-003 to CHECK-007 |
| One baseline per tool call where the host sends a `tool_use_id`; the shared baseline without one; overlapping off-mode calls keep the override; a young shared off baseline is replaced once the guard is on; per-call leftovers pruned after thirty minutes | REQ-GOM-001, REQ-GOM-002 (REM-001) | verification CHECK-001, CHECK-008 sections A2, F, G, H, I, I2, K, L, M, N |
| A call that begins while another's baseline is outstanding inherits that baseline, so an overlapping tamper is undone once and the policy ends in block mode; an outstanding off baseline is not inherited once the guard is on; `hooks install` and `hooks uninstall` clear per-call baselines | REQ-GOM-002 (REM-002) | verification CHECK-001, CHECK-008 sections H, J, J2, J3, O, P, R; CHECK-009; CHECK-013; attack ATTACK-005 |

Known gaps documented alongside, each from evidence: a hand edit to the guard's configuration within thirty minutes of an interrupted command is restored once, with exit 2 and a tamper line, until `hooks install --claude` clears the leftover (verification CHECK-008 section Q, VER-004; attack ATTACK-003 on the shared path); without call ids two overlapping off-mode calls end with the override removed and the second refused (CHECK-008 section I2, VER-006); a post-call whose id matches no baseline falls back to the committed policy (section M, VER-007); a nested git repository resolves as the top level (attack ATTACK-004); one command rewriting configuration and baseline together (ATTACK-002, the residual the specification accepts); a file planted in the per-call baseline directory is inherited until pruned or cleared, downgrading the policy to warn (ATTACK-006, VER-009), crashing later pre-calls so shell calls run unchecked (ATTACK-007, ATTACK-008, VER-010), or dropping a recorded off mode (VER-011); an id call overlapping a no-id call (VER-012); `mode: warn` printed on a restore line for any mode other than block (VER-013); the installed hook command runs nothing from a subdirectory of a source checkout with no gem on PATH (VER-002); glob characters in a shell token expanded against the root (VER-003, pre-existing).

## Who can use it

- **Maintainer.** Sets the mode for their own machine with `.soft-foundry/enforcement.yml` or `SOFT_FOUNDRY_GUARD`, and edits the guard's configuration in their own shell between tool calls. The off override now holds while the hook is installed, including across overlapping shell calls on Claude Code.
- **Agent session.** Runs tool calls under the active skill from any directory in the checkout, several shell commands at once where the host allows it. It may not change the guard's configuration; a change it makes during a shell command is restored when the mode before the command was block or warn, and a change made by one overlapping call is restored once, not reinstated by the other.
- **Reader of a transcript or the guard log.** Sees a tamper line only when something was restored.

## Steps

Turn the guard off on one machine:

1. In your own shell, between tool calls, write `.soft-foundry/enforcement.yml` with `mode: "off"` (quoted), or export `SOFT_FOUNDRY_GUARD=off` into the environment the hooks run in.
2. If a shell command was interrupted before its post-call check less than thirty minutes ago, run `soft-foundry hooks install --claude` once first so the leftover block-mode baseline is cleared and does not delete your override. On a host without call ids, `soft-foundry guard --after` once consumes the shared leftover instead.
3. Run `soft-foundry doctor` to see the mode in effect and its source.
4. Run a tool call. The guard prints nothing; the override is still there afterwards.

Turn the guard back on:

1. Remove the override file or the environment variable in your own shell.
2. Run a tool call. An off baseline left by an interrupted off-mode command is not inherited; the call records block, and an off override its command wrote would be removed with exit 2.

Edit the configuration by hand after an interrupted command:

1. Run `soft-foundry hooks install --claude` (or `--codex`) once. It clears every outstanding baseline, per-call and shared, and changes nothing in a settings file that is already current.
2. Make your edit.

Work from a subdirectory:

1. Change directory anywhere inside the checkout, in a repository where the installed hook command can find `soft-foundry` (the gem on PATH, or `exe/soft-foundry` relative to that directory).
2. Tool calls are checked against the active skill's sets as from the top level; the post-call check compares and restores the top-level configuration.

## Expected result

- Off mode: no guard output, exit 0 from both hooks, the override file and any pre-existing policy edit untouched, no new line in `.soft-foundry/guard.log`. Two off-mode shell calls that overlap leave the same state.
- A command that tries to switch the guard off in block mode: the configuration is restored, the override removed, one tamper line is logged, the command is refused with `✗ fail guard: <files> changed during the tool call and were restored to the state before it (tamper logged to .soft-foundry/guard.log; mode: block)`, and the mode is still block. When another shell call was open at the time, exactly one of the two checks refuses and the other is quiet; the policy ends in block mode.
- Subdirectory: refusals read as from the top level; nothing is created under the subdirectory.
- After `hooks install` on a current settings file: the settings file is unchanged, `.soft-foundry/guard-baselines/` is empty and the shared baseline gone, and the next shell call starts from a fresh baseline.

## Troubleshooting

- **I set `mode: "off"` and the next command was refused with a tamper line I did not cause.** A block-mode or warn-mode baseline from a command interrupted less than thirty minutes earlier was inherited by the next call, whose check restored against it and deleted the override. Run `soft-foundry hooks install --claude` once, then set the override again. The guard stayed on throughout (CHECK-008 section Q, VER-004; ATTACK-003 for the shared path).
- **`mode: off` without quotes left the guard in block mode.** YAML reads a bare `off` as false, which is not a mode, so the file is ignored. Quote it (pre-existing behaviour, guard-docs-and-hooks).
- **A refusal said the baseline was missing and my override was gone.** The post-call check found no baseline for its call: on a host without call ids an overlapping or interrupted call consumed the shared one, or a pre-call and post-call carried different ids. It restored from the committed policy. Set the override again in your own shell; if it recurs, run `soft-foundry hooks install --claude` once (CHECK-008 sections I2 and M; VER-006, VER-007).
- **I ran `soft-foundry guard --after` by hand on Claude Code and a leftover per-call baseline stayed.** Run by hand the command carries no call id, so it reads the shared baseline only. Use `soft-foundry hooks install --claude`, which clears the per-call directory too, or wait thirty minutes for pruning (CHECK-008 section P; CHECK-013).
- **Nothing is guarded from a subdirectory in my checkout of Soft Foundry itself.** The hook command looks for `exe/soft-foundry` relative to the shell's directory and then for `soft-foundry` on PATH; with neither it runs nothing. Install the gem or work from the top level (VER-002).
- **Calls inside a nested git repository were not checked.** The nested repository resolves as the top level and has no control plane. Remove or avoid the nested `.git` while working on a change branch (ATTACK-004).
- **Every shell pre-call prints `soft-foundry: no implicit conversion of String into Integer` and exits 1.** A malformed file is sitting in `.soft-foundry/guard-baselines/`. Run `soft-foundry hooks install --claude` once to clear the directory; until then those shell calls run without the permission check (ATTACK-007, ATTACK-008; VER-010).

## Pages changed

- `docs/user/guard-hook.md`: provenance updated to commit fd23228 and the full check and attack lists; "Who this is for" gains the overlapping-commands reader; "Install or update the hook" says the rerun clears per-call and shared baselines; "Turn the guard off" gains the turned-back-on rule (ATTACK-005) and replaces the single shared-baseline condition with the inherited-leftover condition and its `hooks install` remedy; "Edit the configuration by hand after an interrupted command" rewritten around the host table (per-call versus shared baseline), pruning, the refused-call leftover, and the fact that a hand-run `guard --after` carries no id; new section "Run shell commands side by side" (overlap, inheritance, mismatched id, no-id hosts); the refusal table gains the baseline-was-missing row; "What the guard does not do" gains the planted and malformed per-call baseline findings, the id and no-id overlap, the `mode: warn` word, and the glob expansion. Stale statements replaced: the baseline is "`.soft-foundry/guard-baseline.yml`" (one shared file) and `guard --after` as the remedy for a leftover.
- `README.md`, "Runtime enforcement: the guard hook": the configuration list says "the baselines"; the restore paragraph now describes the per-call and shared baselines, the check reading its own call's baseline, inheritance across overlapping calls, the off baseline not inherited once the guard is on, pruning, `hooks install` as the remedy for a leftover, the no-id overlap residual, and the planted-baseline residual among what can still get past the restore. Stale statements replaced: a single `.soft-foundry/guard-baseline.yml`; `guard --after` as the remedy after an interrupted command.
- `docs/user/README.md`: the guard-hook row's coverage (shell commands side by side, the baseline per tool call) and "last verified by" column (CHECK-009, CHECK-013, ATTACK-001 to ATTACK-008).

## Evidence sources

Requirements REQ-GOM-001 to REQ-GOM-006 and criteria AC-GOM-001 to AC-GOM-007 (`02-specification/`). Verification CHECK-001 to CHECK-013 and findings VER-001 to VER-004, VER-006, VER-007, VER-009 to VER-013 (`06-verification/results.md`, `tests.yml`, `handoff.yml`). Attack ATTACK-001 to ATTACK-008 (`08-attack/results.md`). Remediation REM-001 and REM-002 (`09-remediation/summary.md`) for the design the evidence exercised. No EVAL journey exists for this change: `07-evaluation/` is pending, optional on the light track. Unchanged behaviour on the guard page keeps its grounding in guard-docs-and-hooks EVAL-001 to EVAL-005, EVAL-008 and EVAL-009.
