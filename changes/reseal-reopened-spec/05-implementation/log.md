# Implementation Log

## Changes made
- `lib/soft_foundry/gate.rb`, `specification_lock_check`: when files under 02-specification
  changed since the lock and `ChangeRecord#reopened_since?(phase, lock)` is true, the check
  warns ("re-recording after a reopening of specify ...") instead of failing. The next
  `phase seal specify` commit becomes the new lock, so a later edit without another
  reopening fails again (AC-001).
- `test/reseal_reopened_spec_test.rb`: three tests. Reopen, edit, seal passes and the new
  seal is the lock; a later edit fails (AC-001). An edit with no reopening fails, and an
  edit after reopening only plan fails (AC-002).

## Decisions
See decisions.md.

## Deviations from plan
None (light track has no plan phase).

## Order of work (recorded faithfully)
The code and tests were written and the full suite run (983 runs, 0 failures) BEFORE
intake and specification were sealed. That is out of order. To keep history honest, the
code was stashed, intake sealed (8763b4a), the owner approved AC-001/AC-002 and specify
was sealed (452575d), then the same code was restored and committed (d0889ae) and its
tests rerun: 3 runs, 17 assertions, 0 failures. The code is unchanged from what ran
before the spec was sealed.

## Challenges
None.
