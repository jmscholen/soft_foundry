# FAQ Candidates

Each entry cites the evidence that demonstrates the answer. This change ran on the light track with no evaluation phase, so the citations are verification checks (`06-verification/tests.yml`) and attack cases (`08-attack/results.md`), not EVAL IDs.

## Q: I set the guard to off on my machine. Why did the post-call check used to undo it, and does it still?
A: Before this change the post-call check did not know the mode in effect before the command, and a maintainer's off override was removed at the next shell call (the RED tree 254da63 fails AC-GOM-001 and AC-GOM-002, CHECK-002). Now the pre-call hook records the mode in effect with the baseline, and the post-call check does nothing when that recorded mode was off: it restores nothing, prints nothing, writes no tamper line, and exits 0. The override file, or `SOFT_FOUNDRY_GUARD=off`, stands while the hook is installed.
Evidence: CHECK-001, CHECK-008 (AC-GOM-001, AC-GOM-002)

## Q: How do I write off in the override file?
A: Quote it: `mode: "off"`. YAML reads a bare `off` as the boolean false, which is not a mode, so the file is ignored and the next source applies; under the block policy the guard stays in block mode. The environment variable needs no quoting: `SOFT_FOUNDRY_GUARD=off`.
Evidence: guard-docs-and-hooks EVAL journeys for the existing quoting rule (docs/user/guard-hook.md provenance); the policy header in `.ai/policies/enforcement.yml`

## Q: If off mode makes the post-call check do nothing, can an agent's shell command switch the guard off and keep it off?
A: Not through the pre-call path. The mode that decides is the one recorded before the command, not the one the command writes. A command in block mode that writes `mode: "off"` into the override, or edits the policy's mode, finds its baseline saying block: the check restores the configuration, removes the override, logs a tamper line, exits 2 with a `fail guard` line, and the mode afterwards is block. The accepted residual is a single command that rewrites both the configuration and `.soft-foundry/guard-baseline.yml`; the pre-call hook refuses a command that names the baseline, so this needs a path the shell heuristic cannot see.
Evidence: CHECK-001, CHECK-008 (AC-GOM-003); ATTACK-001, ATTACK-002

## Q: I just wrote the off override and the very next command was refused with a tamper line. What happened?
A: A shell command in block or warn mode was interrupted before its post-call check less than thirty minutes earlier and left its baseline behind. The next command kept that baseline, whose recorded mode was block, so the check deleted your new override, refused the command, and logged a tamper line. Run `soft-foundry guard --after` once; it consumes the stale baseline. Then set the override again. The failure is toward enforcement: the guard stayed in block mode.
Evidence: ATTACK-003; verification finding VER-004

## Q: Where do skill permissions apply, and where does the restore run?
A: Skill permissions apply on a change branch until the change is judged, released, or closed; on another branch no skill's sets apply and the pre-call check says nothing. The post-call restore runs on every branch. Within the checkout, both hooks act on the repository's top level whatever directory the shell is in.
Evidence: `.ai/policies/enforcement.yml` policy header (maintainer commit bd75f13) for the branch rule; CHECK-008 (AC-GOM-004) for the top-level rule

## Q: My shell is in a subdirectory of the repository. Is it still guarded?
A: Yes, once the hook runs: both hooks resolve the top level with `git rev-parse --show-toplevel` from the shell's directory first. From `lib/` on a change branch, an Edit of a path the active skill may not write is refused with the same line as from the top level, and a shell command that edits the top-level policy is restored at the top level with no `.ai/` or `.soft-foundry/` created under `lib/`. Two limits: a nested git repository in a subdirectory resolves as the top level and is not checked; and in a source checkout of Soft Foundry with no gem on PATH the installed hook command finds nothing to run from a subdirectory, so no check happens for that call.
Evidence: CHECK-008 (AC-GOM-004); ATTACK-004; verification finding VER-002

## Q: When does a tamper line appear in the guard log?
A: Only when the post-call check restored at least one file. With no baseline and nothing to restore it exits 0, prints nothing, and writes no log line. In off mode it writes nothing either.
Evidence: CHECK-001, CHECK-008 (AC-GOM-001, AC-GOM-005)

## Q: I upgraded with a baseline left over from the previous release. How is it read?
A: A baseline without the recorded mode is treated as not off, so the post-call check restores against it as before. If it was left by an interrupted command, `soft-foundry guard --after` once clears it.
Evidence: specification "Data and consistency" (02-specification/specification.md); not exercised by a separate check, so documented as the specified rule
