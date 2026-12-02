# Change Intake

## User intent
The owner asked what remains of `changes/guard-docs-and-hooks/` (PR #62, merged) and was told its release items GDH-2 and GDH-3 rest on a code defect found by that record's review (REV-GDH-001) and by Codex's review of PR #62, and that the cleanest path is a small change that fixes the defect and makes the documentation true. They said "Continue."

## The defects
1. **Off mode (REV-GDH-001).** `CLI#guard` returns before recording a baseline when the mode is `off`, but the PostToolUse `guard --after` still runs `Guard#check_after!`, which reads the missing baseline as tampering: it removes the maintainer's machine-local override, reverts an uncommitted edit of `.ai/policies/enforcement.yml`, writes a `tamper` line, and (in block mode afterwards) exits 2. `mode: "off"` in `.soft-foundry/enforcement.yml` and `SOFT_FOUNDRY_GUARD=off` therefore do not hold while the hook is installed. Probe: `changes/guard-docs-and-hooks/13-review/evidence/off-override-probe.txt`.
2. **Repository root (code-quality-gate REV-006).** The hook runs in the shell's current directory. From a subdirectory, `guard --after` treats that directory as the repository, finds no baseline there, and writes a stray `.ai/policies/enforcement.yml` into it with a false tamper line; the pre-call check likewise sees no change record from there.
3. **Spurious tamper line (guard-docs-and-hooks, accepted minor).** With no baseline and nothing restored, `check_after!` still logs a `tamper` line.

## Desired outcome
- **REQ-GOM-001.** With the guard's mode `off` (from the machine-local override or `SOFT_FOUNDRY_GUARD`) before a shell command, the post-call check restores nothing, reports nothing, and exits 0; the override file and any uncommitted policy edit stand.
- **REQ-GOM-002.** A shell command that switches the guard off during the call (writes an off override, edits the policy) is still restored and refused, as before: the mode that decides is the one in effect before the call.
- **REQ-GOM-003.** Both hooks work from the repository's top level whatever directory the shell is in: from a subdirectory the pre-call check applies the active skill, and the post-call check restores the top-level configuration and writes nothing into the subdirectory.
- **REQ-GOM-004.** A `tamper` line is written only when something was restored.
- **REQ-GOM-005.** README (guard section), `docs/user/guard-hook.md`, and the relevant FAQ text describe the behaviour as it now is, including quoting `off` and where the guard applies; the policy header was updated by the maintainer commit `bd75f13` before this record existed (GDH-3).
- **REQ-GOM-006.** No behaviour of block or warn mode changes for a command run from the top level; the suite, `check`, `eval`, and `ci` pass.

## Constraints
- The fix must not open a way for a command to turn the guard off and keep it off (REQ-GOM-002).
- Test first: RED commit before GREEN.
- Every new output line keeps its status word (`.ai/rules/accessibility.md`).

## Non-goals
- `doctor` reporting an old matcher; the `cd` plus redirection undecidable refusal; the residual same-user routes (detached processes, a command rewriting configuration and baseline together).
- Changing the hook command written by `hooks install` (the root is resolved in the CLI, so existing installs benefit without a reinstall).

## Task classification
Fix, in the guard (a security control).

## Initial risk
medium. It changes when the guard's corrective check acts; a mistake could let a command disable the guard (REQ-GOM-002 exists to prevent that).
