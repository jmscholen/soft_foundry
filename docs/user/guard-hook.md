# The guard hook: installing it, keeping it current, and reading its refusals

Provenance: requirements REQ-GDH-001, REQ-GDH-002, REQ-GDH-004 (`changes/guard-docs-and-hooks/00-intake/request.md`); evaluation journeys EVAL-001, EVAL-002, EVAL-003, EVAL-004, EVAL-005, EVAL-008, EVAL-009 (`changes/guard-docs-and-hooks/07-evaluation/`), and factory-readiness EVAL-004 for the live-eval invocation. Off mode, the mode-before-the-call rule, the baseline per tool call and the subdirectory behaviour come from change `guard-off-mode` (REQ-GOM-001 to REQ-GOM-004, `changes/guard-off-mode/02-specification/`); that change ran on the light track with no evaluation phase, so those sections are grounded in its verification checks CHECK-001, CHECK-008, CHECK-009 and CHECK-013 (`changes/guard-off-mode/06-verification/`) and attack cases ATTACK-001 to ATTACK-008 (`changes/guard-off-mode/08-attack/results.md`), not in EVAL journeys. Introduced by change `guard-docs-and-hooks`; last verified by change `guard-off-mode` at commit `fd23228`. The README's "Runtime enforcement: the guard hook" section is the reference text; this page is the task-by-task version.

## Who this is for

- A maintainer who installs Soft Foundry's guard in a repository, or already has it and wants the current install.
- A maintainer who changes the guard's mode on their own machine, including turning it off.
- A maintainer or agent session whose shell works in a subdirectory of the repository.
- A maintainer whose host runs several shell commands at once, or who edits the guard's configuration after a command was interrupted, and wants to know how the post-call check keeps track.
- An agent session, or the person reading its transcript, who meets a refusal and wants to know why and what to do.

## Install or update the hook

1. From the repository root, run `soft-foundry hooks install --claude` (add `--local` to write `.claude/settings.local.json` for this machine only). For Codex, run `soft-foundry hooks install --codex`, then open Codex in the repository and trust the hook with `/hooks`.
2. Read the output. It names each entry it installed and the mode in effect:

   ```
   installed guard hook in .claude/settings.json (PreToolUse: Edit|Write|MultiEdit|NotebookEdit|Read|Grep|Glob|Bash)
   installed post-call check in .claude/settings.json (PostToolUse: Bash; restores the guard's own configuration if a command changed it)
   guard mode: block (repository policy (.ai/policies/enforcement.yml))
   ```

3. Run `soft-foundry doctor`. The guard line reads `pass guard hook (claude: installed, codex: installed; mode: block, repository policy (.ai/policies/enforcement.yml))`, with `not installed` for a host that has no entry. When neither host has one, the line is `fail` and names the install command.

**Already installed before 0.21.0?** Run the same command again. The old entry has a matcher without `Grep` and `Glob` and no `PostToolUse` entry, so the two search tools are not checked and the post-call restore is not active. The rerun replaces the one guard entry's matcher, adds the `PostToolUse` entry, keeps every other hook and key in the file, clears every baseline left by an interrupted command (per-call and shared; see "Edit the configuration by hand after an interrupted command"), and changes nothing in the file on a second run. `hooks uninstall --claude` removes only Soft Foundry's entries.

Codex gets a `PreToolUse` entry only (matcher `Bash|apply_patch|Edit|Write`). The post-call restore is installed for Claude Code, and for Grok, which runs the Claude Code entry.

## Change the mode on your machine

The repository policy in `.ai/policies/enforcement.yml` is `block`. To use another mode on your own machine, write `.soft-foundry/enforcement.yml` (gitignored, same shape as the policy) or set `SOFT_FOUNDRY_GUARD`, which wins over both files:

```yaml
guard:
  mode: "off"
```

Quote `off`. A bare `off` is read by YAML as the boolean false, which is not a mode, so the file is ignored and the next source applies: under a `block` policy an override saying `mode: off` leaves the mode at `block`. `SOFT_FOUNDRY_GUARD=off` needs no quoting; a value the variable does not recognise is ignored. `doctor` prints the mode in effect and its source (`repository policy`, `machine-local override`, or `SOFT_FOUNDRY_GUARD environment variable`).

Make the change in your own shell, between tool calls. The guard refuses a write tool or a shell command that names either file from every skill, and a shell command that changes one without naming it is undone by the post-call check when the mode before that command was `block` or `warn` (see "Turn the guard off" below).

Skill permissions apply on a change branch until the change is judged, released, or closed; on another branch no skill's sets apply, and the pre-call check says nothing. The post-call restore runs on every branch, as `.ai/policies/enforcement.yml` states.

## Turn the guard off

With `mode: "off"` in `.soft-foundry/enforcement.yml`, or `SOFT_FOUNDRY_GUARD=off` in the hooks' environment, both hooks are quiet and the override holds while the post-call check stays installed:

- The pre-call check prints nothing and lets every call through. For a shell command it still records the baseline, now with the mode in effect, `mode: off`.
- The post-call check reads the mode recorded in the baseline its own pre-call wrote. When it was `off`, the check restores nothing, prints nothing, writes no tamper line, consumes the baseline, and exits 0. The override file stays, and so does an uncommitted edit of the policy made before the command.

The rule is the mode before the command, not after it. A command run in `block` or `warn` mode that writes `mode: "off"` into the override, or edits the policy's mode, finds its baseline saying `block` or `warn`: the check restores the configuration, removes the override, logs one tamper line, and refuses (block, exit 2 with the `changed during the tool call` line in "Read a refusal") or reports (warn). The mode afterwards is the one before the command (verification CHECK-001 and CHECK-008 for AC-GOM-001 to AC-GOM-003; attack ATTACK-001). A baseline left by an earlier release carries no mode and is treated as not off, so it is restored against as before (CHECK-008).

When you turn the guard back on, an off baseline left by an interrupted off-mode command is not inherited by the next call: that call records the mode now in effect, and an off override its command writes is removed with exit 2 (CHECK-008 sections H and O; attack ATTACK-005). Only a maintainer turns the guard on, so a leftover that says off is treated as out of date once the mode is `block` or `warn`.

Two conditions where an off override you set does not take effect at once:

- **A block-mode or warn-mode baseline left by an interrupted command less than thirty minutes ago.** The next shell call inherits that baseline (one per call, Claude Code) or keeps it (the shared baseline, Codex and Grok). Its recorded mode is `block` or `warn`, so the check deletes the off override you just wrote, refuses that command with exit 2, and logs a tamper line you did not cause. The failure is toward enforcement: the guard stays on. Run `soft-foundry hooks install --claude` once before setting the override; it clears every outstanding baseline and leaves a current settings file as it is (CHECK-008 sections P and Q; CHECK-013; verification finding VER-004). On a host without call ids, `soft-foundry guard --after` once also consumes the shared baseline (attack ATTACK-003).
- **The hook command finds no `soft-foundry` to run.** See "Work from a subdirectory" below; in that case nothing runs in any mode.

## Edit the configuration by hand after an interrupted command

Before each shell command the guard records its configuration and the mode in effect in a baseline, and the check after the command restores anything that changed and consumes the baseline it read. Where the baseline lives depends on the host:

| Host | Baseline | Read by |
| --- | --- | --- |
| Claude Code, which names each tool call with a `tool_use_id` | One file per call under `.soft-foundry/guard-baselines/` | The post-call check of the same call only |
| Codex and Grok, which send no id | The shared file `.soft-foundry/guard-baseline.yml` | Whichever post-call check runs next (Codex installs no post-call check) |

A shell command interrupted before its check leaves its baseline behind. A per-call file is pruned at the next pre-call once it is thirty minutes old, and a shared baseline that old is refreshed at the next shell call. Inside that window the leftover is still trusted: the next call inherits a per-call leftover as the state before it, or keeps the shared one, so a hand edit, including a new off override, is read as a change during a call and restored at the next check, with exit 2 and a tamper line (CHECK-008 section Q; verification finding VER-004). A refused shell call also leaves its baseline for pruning, since the baseline is recorded before the decision (VER-007).

1. Run `soft-foundry hooks install --claude` (or `--codex`) once. It clears every outstanding baseline, per-call and shared, and changes nothing in a settings file that is already current (CHECK-008 section P; CHECK-013). On a host without call ids, `soft-foundry guard --after` once also consumes the shared baseline; it prints nothing when nothing changed, and with no baseline and nothing to restore it writes no guard log line (CHECK-008 for AC-GOM-005). Run by hand, `guard --after` carries no call id, so it does not consume a per-call leftover.
2. Make your edit. `hooks uninstall` clears the baselines as well, since it is your own change to that configuration.

## Run shell commands side by side

Claude Code may run several shell tool calls at once. Each call's post-call check reads only the baseline its own pre-call wrote, and a call that begins while another call's baseline is outstanding inherits the oldest outstanding baseline's files and mode, because the state before that call is also the state before this one:

- Two off-mode calls that overlap both leave the override in place and print nothing (CHECK-001 and CHECK-008 for the REM-001 scenarios).
- When call A's command edits the policy and call B starts before A's check has run, B records the policy as it was before A. Whichever check runs first restores the edit and refuses with exit 2; the other finds nothing to restore and is quiet. The policy ends in block mode with one tamper line (CHECK-008 sections J, J2, J3 and R; CHECK-009). The same holds when A's change is an off override, and with three overlapping calls.
- An outstanding baseline recording `off` is not inherited once the mode is `block` or `warn` again (CHECK-008 sections H and O).
- A post-call check whose id matches no outstanding baseline falls back to the committed policy from git: an uncommitted policy edit is reverted and an override removed, with exit 2 and a tamper line (CHECK-008 section M; VER-007). This fails toward enforcement.

Without call ids (Codex, Grok) overlapping calls share one baseline. Two overlapping off-mode calls end with the override removed and the second call refused with a note that the baseline was missing (CHECK-008 section I2; VER-006); this fails toward enforcement, and a single off-mode call keeps the override (AC-GOM-001). Codex installs no post-call check, so a Codex shell call runs no restore at all.

## Work from a subdirectory

Both hooks resolve the repository's top level from the shell's directory before doing anything. From a subdirectory such as `lib/` on a change branch:

- A write tool naming a path the active skill may not write is refused in block mode, with the same line as from the top level.
- A shell command that edits the top-level policy is restored at the top level, and no `.ai/` or `.soft-foundry/` is created under the subdirectory (verification CHECK-008 for AC-GOM-004).

Two limits:

- **A nested git repository.** The top level is `git rev-parse --show-toplevel` from the shell's directory. A subdirectory that is itself a git repository (for example after `git init lib/vendor`) resolves to that nested repository, which has no control plane: tool calls there are not checked, and the post-call check writes `.soft-foundry/` under the subdirectory. The gate's staleness check and review are the backstop (attack ATTACK-004, carried as follow-up guard work).
- **A source checkout with no gem on PATH.** The installed hook command runs `ruby -Ilib exe/soft-foundry guard` when `exe/soft-foundry` and `lib/soft_foundry.rb` exist relative to the shell's directory, and otherwise a `soft-foundry` on PATH. In a checkout of Soft Foundry itself with no gem installed, a shell in a subdirectory matches neither branch and no guard check runs for that call. Install the gem, or keep the shell at the top level (verification finding VER-002).

Outside a git repository the hooks keep the working directory as the root.

## Read a refusal

Every refusal names the tool, the path, the skill, the mode, and where the override is documented, and appears as one line in `.soft-foundry/guard.log`:

```
✗ fail guard: Grep .ai/harness-evals searches inside evaluation's deny_read set; the evaluation skill's permissions.yml does not allow it (mode: block, .ai/policies/enforcement.yml; a maintainer's machine-local override is documented in README.md)
2026-11-06T12:41:45Z block Grep skill=evaluation paths=.ai/harness-evals searches inside evaluation's deny_read set
```

| The message says | What happened | What to do |
| --- | --- | --- |
| `is not in <skill>'s write set` or `is in <skill>'s deny_write set` | A write tool named a path the active skill may not write. | Write only where the skill's `permissions.yml` allows; another skill's job is another phase. |
| `outside the repository; no skill may write there` | A write tool named a path outside the repository. | Keep working files inside the repository, under the phase directory. |
| `searches inside <skill>'s deny_read set` | Grep or Glob pointed at a denied directory, judged by the `path` or the pattern's static prefix. | Search a narrower path the skill may read. |
| `names protected policy or harness material` | A shell command named `.ai/policies/` or `.ai/harness-evals/`, existing file or not. | Read a policy file with the Read tool if the skill may; harness evals are denied to every skill. |
| `names a path <skill> may neither read nor write (a shell command may name what the skill may read)` | A shell command named a deny_write path the skill may not read. | A command may name what the skill may read; use the Read tool for anything else the skill is allowed. |
| `names the guard's own configuration; no skill may touch it from the shell` | A shell command named the policy, anything under `.soft-foundry/`, or a hook settings file. | Read those files with the Read tool, which is allowed; never from the shell. |
| `could not be decided (...); refusing it` | The guard fails closed: an unknown `~user`, a NUL byte, an unreadable tool call, or today a `cd` or `pushd` out of the repository followed by a redirection in the same segment. | Spell the command so it can be decided: `cd /tmp && ls` instead of `cd /tmp 2>/dev/null && ls`. |
| `changed during the tool call and were restored to the state before it (tamper logged ...)` | A shell command changed the guard's configuration while the mode before it was `block` or `warn`; the post-call check restored it. A tamper line is written only when something was restored. | The change was undone and logged. If it was yours, make it in your own shell between tool calls. If you had just set an off override after an interrupted command, see "Turn the guard off". |
| `... restored ...` with a note that the baseline was missing | The post-call check found no baseline for its call (an interrupted or overlapping call without an id consumed the shared one, or the ids of a pre-call and post-call did not match) and restored from the committed policy, removing any override. | Fails toward enforcement. Set the override again in your own shell; if it recurs, run `soft-foundry hooks install --claude` once to clear leftover baselines (CHECK-008 sections I2 and M). |

An Edit whose `old_string` does not occur in the file fails in Claude Code with "String to replace not found" before the guard sees it, and leaves no guard log line; that is the host's validation, not a refusal.

## Run a live harness eval unattended

On Claude Code, pass the shell's own flags after `--` so the fresh session may write the phase directory. Without them the review session finds the planted defect but cannot write `13-review/`, and the case fails with `0 findings recorded`.

```sh
soft-foundry eval --live --shell claude --case review-finds-planted-defect -- --allowedTools "Read Write Edit Glob Grep Bash" --permission-mode acceptEdits
```

## What the guard does not do

A path held in a shell variable or produced by a command substitution is invisible to the pre-call check; a root-wide read (`grep -r .`, Grep with no path) reaches denied material; a detached process writing after the check, one command that rewrites the configuration and the baseline together (attack ATTACK-002, the residual the specification accepts), and a committed weak policy get past the restore. A nested git repository inside the checkout is treated as the root (ATTACK-004), and the hook command runs nothing from a subdirectory of a source checkout with no gem on PATH (VER-002).

A command that gets a file into `.soft-foundry/guard-baselines/` the same way (the pre-call check refuses a command that names the directory, so this needs a name the shell heuristic does not see) is trusted by later calls until the file is pruned after thirty minutes or `hooks install` clears the directory:

- A planted file dated older than the next call's own, recording a warn policy, is inherited by that call, whose check then writes the planted policy, prints a `! warn guard:` line, exits 0 and logs a tamper line; the policy stays at warn and later calls are quiet (ATTACK-006; verification finding VER-009). Warn mode still reports and logs, so this weakens the guard rather than silencing it.
- A file holding a YAML list makes every later pre-call print `soft-foundry: no implicit conversion of String into Integer` and exit 1 instead of deciding, so those shell calls run without the permission check; the post-call check still restores from the committed policy (ATTACK-007, ATTACK-008; VER-010).
- An empty file beside an off-mode call makes the next call's baseline lose its recorded mode, so that call's check restores an edit made during it and prints a warn line although the mode was off (VER-011, fails toward enforcement).

A call with an id that overlaps a call without one on the same checkout can leave the first call's tamper in place (VER-012; it needs two hosts on one checkout at once). The word after `mode:` on a restore line is `warn` for any mode other than block, including off (VER-013). Glob characters in any shell token are expanded against the root, so a quoted regex such as `.*` can match `.soft-foundry` and be refused (VER-003, pre-existing). The gate's staleness check and review are the backstop. A restriction the guard cannot see is still policy the agent must honor.
