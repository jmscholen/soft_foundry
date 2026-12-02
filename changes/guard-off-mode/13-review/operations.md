# Operations Review

## Scope reviewed

How a maintainer runs, observes, upgrades and recovers the guard after this change. Rules: `.ai/rules/observability.md` ("new material failure modes must have a practical detection path"), `.ai/rules/general.md`, `.ai/rules/git.md` (never commit `.soft-foundry/` state; `.gitignore` lists `.soft-foundry/`). Read: `CLI#doctor` (reports the mode in effect and its source), `Hooks` (install, uninstall, `clearing_baseline`), the guard log writes in `Guard`, the documentation's troubleshooting sections.

## What was examined

- **Signals.** The guard log keeps `tamper restored=...` for every real restore (REQ-GOM-004); a refusal or warning is still one line per event. In off mode the guard writes nothing at all, by requirement. `doctor` prints the mode and its source but says nothing about `.soft-foundry/guard-baseline.yml`: whether one exists, how old it is, or which mode it recorded.
- **Rollout.** No reinstall is needed; the root is resolved in the CLI. A baseline written by the previous release has no `mode` and is restored against (REV-PROBE-4). A baseline written by this release and read by the previous one is read for its `files` only, so a downgrade is safe.
- **Recovery.** The documented recovery for a stale baseline is `soft-foundry guard --after` once, which consumes it; `hooks install` or `hooks uninstall` also clears it. The documentation tells the maintainer to do this after an interrupted command before editing the configuration by hand.
- **Hosts.** `hooks install --claude` installs both halves; `hooks install --codex` installs the pre-call half only (`lib/soft_foundry/hooks.rb` lines 69-71), so under Codex every shell call leaves a baseline that nothing consumes until thirty minutes pass or a Claude Code session's post-call runs in the same checkout. This is pre-existing but matters more now that a baseline's recorded mode decides whether the restore runs (REV-GOM-001).
- **Cost.** One `git rev-parse` per hook call, plus in off mode one payload read and, for a shell tool, one small file write. Negligible.

## Findings

| ID | Severity | Location | Finding | Failure it prevents | Rule or requirement |
| --- | --- | --- | --- | --- | --- |
| REV-GOM-004 | minor | `CLI#doctor`, `Guard#check_after!` off branch | A lingering baseline has no detection path. `doctor` does not report its presence, age or recorded mode, and the off branch of the post-call check leaves no log line, so the fail-open route in REV-GOM-001 leaves no trace; the fail-closed routes (ATTACK-003, REV-GOM-002) surface only as a tamper line and a refusal the maintainer did not cause. A defensive addition, so minor: `doctor` (and the `hooks install` summary) could name a baseline younger than thirty minutes with its recorded mode and the `guard --after` step, and a tamper line could say which recorded mode decided. Follow-up: carry into the remediation of REV-GOM-001 or a later guard change. Paths: `lib/soft_foundry/cli.rb`, `lib/soft_foundry/guard.rb`. | A maintainer whose guard was silently switched off (REV-GOM-001) has nothing to look at except the mode line of `doctor`, which they have no reason to run. | `.ai/rules/observability.md` (practical detection path for a new failure mode); `general.md` |

## Conformance

Conforms with advisories. The operational story (silent off mode, tamper lines only for real restores, no reinstall, safe upgrade and downgrade, a documented recovery step) is coherent; what is missing is a way to see the state that the two stale-baseline failures depend on (REV-GOM-004), and the fail-open failure of REV-GOM-001 is itself a new, undetectable failure mode until it is remediated.
