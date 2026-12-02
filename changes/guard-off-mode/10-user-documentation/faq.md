# FAQ Candidates

Each entry cites the evidence that demonstrates the answer. This change ran on the light track with no evaluation phase, so the citations are verification checks (`06-verification/tests.yml`, `results.md`) and attack cases (`08-attack/results.md`), not EVAL IDs.

## Q: I set the guard to off on my machine. Why did the post-call check used to undo it, and does it still?
A: Before this change the post-call check did not know the mode in effect before the command, and a maintainer's off override was removed at the next shell call (the RED tree 254da63 fails AC-GOM-001 and AC-GOM-002). Now the pre-call hook records the mode in effect with the baseline, and the post-call check does nothing when the mode recorded in its own call's baseline was off: it restores nothing, prints nothing, writes no tamper line, and exits 0. The override file, or `SOFT_FOUNDRY_GUARD=off`, stands while the hook is installed, and two off-mode shell calls that overlap on Claude Code leave it standing too.
Evidence: CHECK-001, CHECK-008 (AC-GOM-001, AC-GOM-002, the REM-001 overlap scenarios)

## Q: How do I write off in the override file?
A: Quote it: `mode: "off"`. YAML reads a bare `off` as the boolean false, which is not a mode, so the file is ignored and the next source applies; under the block policy the guard stays in block mode. The environment variable needs no quoting: `SOFT_FOUNDRY_GUARD=off`.
Evidence: guard-docs-and-hooks EVAL journeys for the existing quoting rule (docs/user/guard-hook.md provenance); the policy header in `.ai/policies/enforcement.yml`

## Q: If off mode makes the post-call check do nothing, can an agent's shell command switch the guard off and keep it off?
A: Not through the pre-call path. The mode that decides is the one recorded before the command, not the one the command writes. A command in block mode that writes `mode: "off"` into the override, or edits the policy's mode, finds its baseline saying block: the check restores the configuration, removes the override, logs a tamper line, exits 2 with a `fail guard` line, and the mode afterwards is block. An off baseline left by an interrupted off-mode command is not inherited once you have turned the guard back on. The accepted residual is a single command that rewrites both the configuration and its baseline, or plants a file in the per-call baseline directory; the pre-call hook refuses a command that names either, so this needs a path the shell heuristic does not see.
Evidence: CHECK-001, CHECK-008 (AC-GOM-003, sections H and O); ATTACK-001, ATTACK-002, ATTACK-005, ATTACK-006

## Q: I just wrote the off override and the very next command was refused with a tamper line. What happened?
A: A shell command in block or warn mode was interrupted before its post-call check less than thirty minutes earlier and left its baseline behind. The next command inherited that baseline (per call on Claude Code) or kept it (the shared baseline on Codex and Grok); its recorded mode was block, so the check deleted your new override, refused the command, and logged a tamper line. Run `soft-foundry hooks install --claude` once; it clears every outstanding baseline and changes nothing in a current settings file. Then set the override again. The failure is toward enforcement: the guard stayed in block mode. On a host without call ids, `soft-foundry guard --after` once also consumes the shared leftover.
Evidence: CHECK-008 sections P and Q; CHECK-013; verification finding VER-004; ATTACK-003 (shared path)

## Q: Where is the baseline, and why are there two kinds?
A: Claude Code names each tool call with a `tool_use_id`, so the pre-call hook writes one baseline per call under `.soft-foundry/guard-baselines/` and the post-call check reads only the file its own call wrote. Codex and Grok send no id, so they use the shared file `.soft-foundry/guard-baseline.yml`, read by whichever post-call check runs next; Codex installs no post-call check at all. Per-call files whose check never ran are pruned after thirty minutes; `hooks install` and `hooks uninstall` clear both kinds.
Evidence: CHECK-001, CHECK-008 sections A2, F, L, N, P; CHECK-013

## Q: Claude Code ran two shell commands at once. How does the restore keep them apart?
A: Each check reads its own call's baseline, and a call that begins while another call's baseline is outstanding inherits that baseline, because the state before the open call is also the state before this one. When call A edits the policy and call B starts before A's check runs, B records the policy as it was before A. Whichever check runs first restores the edit and refuses with exit 2; the other is quiet. The policy ends in block mode with one tamper line, also when A's change is an off override and with three overlapping calls. A check whose id matches no baseline falls back to the committed policy and removes any override, toward enforcement.
Evidence: CHECK-008 sections J, J2, J3, M, R; CHECK-009; verification finding VER-007

## Q: Where do skill permissions apply, and where does the restore run?
A: Skill permissions apply on a change branch until the change is judged, released, or closed; on another branch no skill's sets apply and the pre-call check says nothing. The post-call restore runs on every branch. Within the checkout, both hooks act on the repository's top level whatever directory the shell is in.
Evidence: `.ai/policies/enforcement.yml` policy header (maintainer commit bd75f13) for the branch rule; CHECK-008 (AC-GOM-004) for the top-level rule

## Q: My shell is in a subdirectory of the repository. Is it still guarded?
A: Yes, once the hook runs: both hooks resolve the top level with `git rev-parse --show-toplevel` from the shell's directory first. From `lib/` on a change branch, an Edit of a path the active skill may not write is refused with the same line as from the top level, and a shell command that edits the top-level policy is restored at the top level with no `.ai/` or `.soft-foundry/` created under `lib/`. Two limits: a nested git repository in a subdirectory resolves as the top level and is not checked; and in a source checkout of Soft Foundry with no gem on PATH the installed hook command finds nothing to run from a subdirectory, so no check happens for that call.
Evidence: CHECK-008 (AC-GOM-004); CHECK-012; ATTACK-004; verification finding VER-002

## Q: When does a tamper line appear in the guard log?
A: Only when the post-call check restored at least one file. With no baseline and nothing to restore it exits 0, prints nothing, and writes no log line. In off mode it writes nothing either. With two overlapping block-mode calls and one tamper, the log gains one line, not two.
Evidence: CHECK-001, CHECK-008 (AC-GOM-001, AC-GOM-005, sections J and J2)

## Q: I upgraded with a baseline left over from the previous release. How is it read?
A: A baseline without the recorded mode is treated as not off, so the post-call check restores against it as before. If it was left by an interrupted command, `soft-foundry hooks install --claude` once clears it.
Evidence: specification "Data and consistency" (02-specification/specification.md); CHECK-008 (the legacy baseline scenario among the REM-001 observations)

## Q: Every shell pre-call now prints an error about "no implicit conversion of String into Integer" and exits 1. What is going on?
A: A file in `.soft-foundry/guard-baselines/` holds something other than a YAML mapping, and the pre-call hook raises while reading it instead of deciding. Those shell calls run without the permission check until the file is pruned after thirty minutes; the post-call check still restores from the committed policy. Run `soft-foundry hooks install --claude` once to clear the directory. Only the guard writes there, so such a file points at a crash mid-write or a command that evaded the pre-call heuristic.
Evidence: ATTACK-007, ATTACK-008; verification finding VER-010
