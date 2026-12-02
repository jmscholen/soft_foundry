# Specification

## Intent
Make the guard's documented off mode hold while the post-call restore is installed, without giving a shell command a way to switch the guard off; make both guard hooks act on the repository's top level from any directory; stop false tamper lines. Requirements REQ-GOM-001..006 in `requirements.yml`; acceptance criteria AC-GOM-001..007 in `acceptance-criteria.yml`.

## Personas and authorization boundaries
- **Maintainer**: sets the mode for their machine (override file or environment variable) and edits the guard's configuration between commands, in their own shell.
- **Agent session**: runs tool calls under the active skill; may not change the guard's configuration, and a change it makes during a shell command is restored (block or warn mode before the call).

## Functional behavior
- Off mode is decided by the mode in effect before the shell command (REQ-GOM-001, REQ-GOM-002): the pre-call hook records it with the baseline, and the post-call check does nothing when it was off. A command that turns the guard off during the call finds the pre-call mode still block or warn and is restored.
- The hooks resolve the repository's top level from the shell's directory before doing anything (REQ-GOM-003).
- A tamper line only when something was restored (REQ-GOM-004).
- Block and warn behaviour from the top level is unchanged (REQ-GOM-006).

## Accessibility
REQ-GOM-005 and AC-GOM-006: documents a person reads (README, user page, FAQ) and CLI output. Output lines keep their outcome words (`fail guard:`, `warn guard:`); off mode prints nothing, as before.

## Data and consistency
The baseline file `.soft-foundry/guard-baseline.yml` gains the mode in effect when it was recorded. A baseline without that key (written by an earlier version) is treated as not off, so it is restored against as before.

## Failure behavior
- No baseline after a shell command: as before, the committed policy is the fallback and the override is removed. After this change a baseline is missing only when the pre-call hook did not run or the baseline was deleted during the call, so this stays a tamper (REQ-GOM-002).
- Not in a git repository: the hook keeps the working directory as the root.

## Security requirements
REQ-GOM-002 and AC-GOM-003: the mode that disables the restore is the one recorded before the command, which no command can rewrite except by rewriting the baseline in the same command (the residual already accepted in changes/factory-readiness).

## Privacy and security policy conformance
Nothing the application's published policies cover changes: Soft Foundry publishes none (`.ai/repository.yml` policies NOT_APPLICABLE), and this change alters a local developer tool's behaviour only.

## Performance and resource limits
One extra `git rev-parse --show-toplevel` per hook call; the pre-call hook in off mode now reads its payload and, for a shell tool, writes the baseline.

## Infrastructure implications
None.

## Observability expectations
The guard log remains the signal: tamper lines only for real restores (REQ-GOM-004).

## Acceptance criteria
See `acceptance-criteria.yml`. Must list for approval (cap at medium risk: 8): AC-GOM-001, AC-GOM-002, AC-GOM-003, AC-GOM-004, AC-GOM-007. Should: AC-GOM-005, AC-GOM-006. Person check: PC-GOM-001.
