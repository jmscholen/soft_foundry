# Implementation Decisions

| Decision | Alternatives considered | Reason | Consequence |
| --- | --- | --- | --- |
| Decide off-ness from the mode recorded in the baseline before the call | Read the mode in the post-call check before restoring | A command that writes an off override during the call would then disable its own restore; the pre-call mode is out of the command's reach (REQ-GOM-002) | A baseline written by an earlier version has no `mode` and is restored against, as before |
| Record the baseline in off mode too | Skip the post-call check whenever the mode is off now | Same reason: "off now" is what a tamper would produce | The pre-call hook in off mode reads its payload and writes the baseline for a shell tool; it still prints nothing and allows every call |
| Resolve the top level in the CLI | Change the hook command to `cd` to the top level | Existing installs benefit without a reinstall; the hook entries are the guard's own configuration, which no skill may write | The hook command's `[ -x exe/soft-foundry ]` test is still relative to the shell's directory; in this repository, from a subdirectory, the hook runs the installed gem if one is on PATH |
| Keep the thirty-minute rule for a young baseline | Overwrite the baseline when the mode differs | Overwriting would let an overlapping call record a tamper as normal (REM-005) | A baseline left by an interrupted block-mode command within thirty minutes still wins over a maintainer's later off override; `soft-foundry guard --after` once clears it, as documented |
