# Assumptions

## Explicit assumptions
- The pre-call hook can record the baseline in off mode without deciding anything: reading the payload to learn the tool is enough, and off mode still says nothing and allows the call.
- The mode "in effect before the call" is the one the pre-call hook resolved (environment, then machine-local override, then policy); recording it in the baseline is what lets the post-call check tell a maintainer's off from a command's off.
- Claude Code runs hook commands in the session's current working directory; `git rev-parse --show-toplevel` from there gives the repository the session is working in.
- "Continue" covers the person's steps this record needs and the session can take: the policy header as a maintainer commit (made, `bd75f13`), and copying this intake's `run_phases.yml` and the surfaces into `metadata.yml`. It does not cover the must-criteria approval, which the owner gives explicitly before the specification seals.

## Ambiguities resolved
- Off mode and the restore: off means the guard says nothing and acts on nothing, including the post-call restore, when off was in effect before the command; that matches "off: say nothing" in the policy and README.
- Attack and documentation are optional on the light track; this record asks for both by name (`run_phases`) because the change is to a security control and its documentation is part of the fix.

## Ambiguities that block safe progress
None.
