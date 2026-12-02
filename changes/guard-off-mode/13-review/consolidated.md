# Consolidated Review

Commit reviewed: `b899124a6eea21859b854323ccdb134a0f8f8230` (HEAD of `change/guard-off-mode`; guard code last changed at GREEN `faec703`, unchanged since the verification commit `085de48` and the attack commit `e6511e9`). Light track, risk medium, type fix. Performed in a fresh session started by `soft-foundry phase run review`. The code-quality phase did not run for this change (the quality gate is off in `.ai/repository.yml`), so design, fit to need and clarity are carried in the architecture and functional sections here.

Independent evidence produced by this review: `evidence/review-probe.rb` and `evidence/review-probe.log` (SHA-256 in `evidence/manifest.yml`), four cases driving the real hooks in throwaway repositories, plus the change's test file run on this tree (5 runs, 0 failures). The verification and attack evidence manifests were recomputed and every artifact matches.

## Functional

Five of six requirements are met at this commit as the evidence shows (table in `functional.md`). REQ-GOM-002 is not met in one reachable state: a stale `mode: off` baseline kept by the thirty-minute rule lets a block-mode command switch the guard off and keep it off, silently (REV-GOM-001, reproduced in REV-PROBE-1). REQ-GOM-001 is not met when two shell calls overlap in off mode: the second post-call removes the maintainer's off override with a false tamper line (REV-GOM-002, REV-PROBE-2). AC-GOM-006 (should) is met except for the two omissions those findings create in the documents (REV-GOM-005); the statements DOC-003 asked review to confirm (where skill permissions apply, where the restore runs) match the code. The legacy no-mode baseline rule behaves as specified (REV-PROBE-4) but has no test (REV-GOM-003).

## Architecture

The design is right in its main line: the post-call check acts on a mode recorded before the call, out of the command's reach, and the top level is resolved once in the CLI so existing installs benefit. The break is that the recorded mode is trusted without being bound to the call whose pre-call wrote it; the young-baseline keep rule (REM-005), kept for a good reason, makes "before the call" mean "before some call in the last thirty minutes". REV-GOM-001, REV-GOM-002 and the attack phase's ATTACK-003 are three views of that one gap. `architecture.md` records two safe narrowings for the fail-open case and names the per-call baseline as the design that would close the class; the decision is remediation's to make and record.

## Security

ATTACK-001 holds: a command that switches the guard off during the call is restored, refused and logged. REV-GOM-001 is a new fail-open route that did not exist before the change (the same stale baseline used to be restored against) and contradicts the intake's constraint that the fix must not open a way for a command to turn the guard off and keep it off; it is graded blocking. REV-GOM-002 and ATTACK-003 fail toward enforcement and are major. ATTACK-002 is the accepted residual. ATTACK-004 (nested git repository) is open, is not a regression, and stays the attack phase's follow-up. The policy header `bd75f13` and the agent-written must-criteria approval are accepted as the recorded deviations, with the header's "a command that switches the guard off is undone" noted as false in the REV-GOM-001 state until remediated.

## Accessibility

Conforms. Output lines keep their outcome word first, nothing carries meaning by glyph or colour alone, the documents keep a real heading hierarchy and header-row tables. No findings (`accessibility.md`).

## Policy conformance

N/A, with the examination recorded: `surfaces.policy` is false, the repository publishes no privacy policy, security policy or terms (`NOT_APPLICABLE` with rationale in `.ai/repository.yml`), and the change collects, shares, retains or promises nothing new. No policy text change is owed.

## Infrastructure

N/A: no infrastructure as code exists or is modified; `.github` is untouched by the diff.

## Operations

Conforms with advisories. Silent off mode, tamper lines only for real restores, no reinstall needed, safe upgrade and downgrade, a documented recovery step (`guard --after`). Missing: any way to see a lingering baseline, which both stale-baseline failures depend on (REV-GOM-004, minor); the Codex install has no post-call hook, so under Codex every shell call leaves a baseline, which makes the REV-GOM-001 state reachable without any interruption.

## Blocking findings

- **REV-GOM-001** (`lib/soft_foundry/guard.rb`, `record_baseline!` and `check_after!`). A young baseline recorded in off mode outlives the maintainer turning the guard on; the next block-mode command's post-call check reads `mode: off` from it, restores nothing, and the off override the command wrote stands with no output and no log line. Reproduced in `evidence/review-probe.log` REV-PROBE-1. Unmet must criterion AC-GOM-003 in a reachable state; a security control failing open. The change returns to remediation (`transitions.review.on_blocking_findings`).

## Residual concerns

- REV-GOM-002 (major): overlapping shell calls in off mode delete the off override and refuse with a false tamper line; same root cause, fails closed. Remediation decides with REV-GOM-001 whether to close the class (a baseline per call) or record it as the residual of a shared baseline, alongside ATTACK-003.
- ATTACK-F2 / ATTACK-003 (major, fails closed) and ATTACK-F3 / ATTACK-004 (follow-up): open at this commit, carried as the attack phase recorded them.
- REV-GOM-003 (minor): no test for the legacy no-mode baseline, the young-baseline interaction or the overlap.
- REV-GOM-004 (minor): no detection path for a lingering baseline.
- REV-GOM-005 (minor): README, `docs/user/guard-hook.md` and the FAQ do not describe the overlap case or the stale off-mode baseline; owed with the remediation by the phase that may write documentation.
- REV-GOM-006 (minor, evidence consistency): `08-attack/results.md` says the attack was performed in the open session with `executed_by: null`, while the runner-written handoff shows `executed_by` with `fresh_context: true` from `soft-foundry phase run`. The handoff is authoritative (the runner writes it after the session ends); the sentence in `results.md` is the session's assumption, not an alteration of the record.
- VER-003 (pre-existing, outside the change): the shell-path glob heuristic refuses a quoted regex such as `.*`; this session met the same class once (a command naming `.ai/policies` was refused, correctly, and the rules were read with the Read tool instead).
- Provider: this review ran on the same provider as implementation (anthropic); `prefer_different_provider_from` names implement, so the gate will advise it.
