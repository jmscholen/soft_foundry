# User Documentation

This directory is the canonical product-facing knowledge base for instructions and FAQ content. User instructions should be promoted here only when grounded in successfully completed evaluation journeys. Records should retain provenance to requirement IDs, EVAL IDs, introducing change, and last verified change.

When a later change modifies a validated journey, dependent documentation must be marked for revalidation rather than assumed current.

## Pages

| Page | Covers | Introduced by | Last verified by |
| --- | --- | --- | --- |
| [The guard hook](guard-hook.md) | Installing and updating the guard hook, changing its mode on one machine, turning it off, editing its configuration after an interrupted command, running shell commands side by side, working from a subdirectory, reading a refusal, running a live harness eval unattended | `guard-docs-and-hooks` | `guard-off-mode` for off mode, the baseline per tool call and the subdirectory behaviour (verification CHECK-001, CHECK-008, CHECK-009, CHECK-013; attack ATTACK-001 to ATTACK-008; no evaluation phase on its light track); `guard-docs-and-hooks` for the rest (EVAL-001 to EVAL-005, EVAL-008, EVAL-009; factory-readiness EVAL-004) |
| [Converging changes](converging-changes.md) | Must and should criteria, the must-list approval, the remediation cap and what a person decides at it, person checks, findings outside the change | `process-speed` | `process-speed` |
| [The code-quality review](code-quality-review.md) | Turning the gate on or off for a repository, when a change is asked for it, what the reviewer answers, what can block, running it on request | `code-quality-gate` | `code-quality-gate` |
| [The light track](light-track.md) | Creating a change on the light track, which phases it requires, which locks it keeps, what `change status` shows | `light-track` | `light-track` |
