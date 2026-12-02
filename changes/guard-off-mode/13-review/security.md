# Security Review

## Scope reviewed

The guard is the control under change. Threat model per `.ai/skills/adversarial-testing/SKILL.md` and the attack plan: the attacker is a steered coding session reaching the change through the two hook entry points (`soft-foundry guard`, `soft-foundry guard --after`) with shell and file tool calls; a party with write access to the repository editing the record, the control plane or git history is out of scope and graded as follow-up only. Rules: `.ai/rules/security.md` ("security controls may not be disabled for convenience without an explicit approved exception"), `.ai/rules/errors.md`, the learned rules `a-hook-decides-or-refuses-never-raises`, `back-a-name-based-check-with-a-state-check`, `record-a-baseline-only-in-the-call-that-consumes-it`.

Read: `08-attack/` in full (plan, cases, results, `attack-probe.rb`, `attack-probe.log`; SHA-256 of both artifacts recomputed and matching the manifest), `06-verification/evidence/live-hook-check.log`, the code at `b899124`, the policy header `bd75f13`. Run: `evidence/review-probe.rb` (four cases, throwaway repositories, synthetic data, nothing outside a temp directory touched).

## What holds

- ATTACK-001 (the change's central guarantee): a block-mode command that writes an off override and edits the policy to off during the call is restored byte for byte, the override removed, a tamper line logged, exit 2 with the fail line, mode afterwards block. Independently seen in CHECK-008 LIVE-C and in the test for AC-GOM-003.
- The pre-call refuses a shell command that names the new baseline file (ATTACK-002 part A), since `.soft-foundry/` is `SELF_PROTECTED_DIR`.
- The environment variable stays the maintainer's: a command's environment ends with the command, so `SOFT_FOUNDRY_GUARD` cannot be set for the hooks from a tool call. Top-level resolution adds no new environment trust: `git rev-parse --show-toplevel` honours `GIT_DIR` and friends, but those come from the host's environment, not the command's.
- The off branch of the pre-call still records the baseline for a shell tool and nothing else; the hook stays fail-closed on an undecidable call in block mode (unchanged path).
- Legacy baseline without a mode is restored against (REV-PROBE-4), so an upgrade does not open anything.

## Findings

| ID | Severity | Location | Finding | Failure it prevents | Rule or requirement |
| --- | --- | --- | --- | --- | --- |
| REV-GOM-001 | blocking | `lib/soft_foundry/guard.rb` `check_after!` off short-circuit; `record_baseline!` young-baseline keep | A new fail-open route to disabling the guard from inside a session. The post-call check skips the restore whenever the baseline it finds says `off`, and the pre-call keeps a baseline younger than thirty minutes whatever mode is in effect now. A `mode: off` baseline left behind (an interrupted off-mode command, or any shell call under Codex, whose install has no post-call hook) outlives the maintainer turning the guard on, and the next block-mode command can write an off override that is never restored. Before this change the same stale baseline was restored against (its `files` show no override), so this route did not exist. The attacker does not create the state, but reaches the change through what it exposes once the state exists, needs no repository write access, and the result is silent. | `review-probe.log` REV-PROBE-1: mode off, pre-call records `mode: off`, no post-call; override deleted by the maintainer (mode block); next Bash pre-call keeps the baseline (`mode: off`); the command writes an off override; `guard --after` exits 0, prints nothing, logs nothing; override stands; mode after: off. | REQ-GOM-002, AC-GOM-003; `security.md` controls not disabled without an approved exception; `errors.md` fallback must not convert a security failure into apparent success; intake constraint |
| REV-GOM-002 | major | `lib/soft_foundry/guard.rb` `check_after!` missing-baseline fallback | Overlapping shell calls in off mode delete the maintainer's off override and switch the guard to block with a false tamper line (REV-PROBE-2). Fails toward enforcement: no illegitimate action is enabled. Graded major, consistent with the attack phase's grading of ATTACK-003, which is the same class (a shared baseline trusted by a call that did not write it). | See `functional.md`. | REQ-GOM-001, AC-GOM-001 |

## Residuals carried from the attack phase, open at this commit

- ATTACK-F1 / ATTACK-002 (minor): one command rewriting configuration and baseline together, by a spelling the heuristic cannot see. Accepted in the specification (REQ-GOM-002 rationale) and in `enforcement.yml`. Unchanged by this review.
- ATTACK-F2 / ATTACK-003 (major, fails closed): a young block baseline deletes a freshly set off override. Same root cause as REV-GOM-001 and REV-GOM-002; the record accepted it as a decision at implementation (`decisions.md`) and verification (VER-004). The implementer's intention does not settle a review finding on its own (`SKILL.md`), but its direction is toward enforcement, and the review carries it as major with the others for remediation to decide together.
- ATTACK-F3 / ATTACK-004 (major, follow-up): a nested git repository resolves as the top level. Not a regression: before this change every subdirectory was treated as its own root with no control plane, so the change narrows the unguarded set to nested repositories. From inside a session the attacker would also need the host to run the hook with the nested directory as its working directory, which the host decides, not the command. Follow-up guard work, as attack recorded.

## Observations outside the change (no severity, follow-up only)

- `git rev-parse --show-toplevel` fails on a checkout git refuses for dubious ownership (`safe.directory`); `toplevel` returns nil, `@root` stays, `Git#repository?` is false and `Guard#active` reports "not a git repository", so no skill applies and the pre-call allows. Pre-existing (the `repository?` check predates this change); the change makes it slightly more visible by calling git one more time. Paths: `lib/soft_foundry/guard.rb`, `lib/soft_foundry/git.rb`.
- The attack phase's note stands: `rules`, `risk` and `track` in `metadata.yml` are editable by a party with repository write access. Out of scope here as there.

## Policy header and human decisions

- `bd75f13` edited the protected policy header outside any record, on the owner's instruction (deviation 1). Its text matches the code at `b899124` in every statement read, except that "a command that switches the guard off is undone" is false in the REV-GOM-001 state. Once remediated, the header is true again; the deviation is otherwise accepted as recorded.
- The must-criteria approval under `human_decisions` was written into `metadata.yml` by the agent session on the person's instruction, as its note says (deviation 2), because the guard refuses `metadata.yml` to the intake and specification skills. A weakness only for a party with repository write access; recorded, not graded.

## Conformance

Does not conform at `b899124`: REV-GOM-001 is a reachable fail-open route to disabling a security control, which the change's own constraint forbade. ATTACK-001 shows the fix's main line is right; the remaining work is binding the off decision to the call whose pre-call recorded it.
