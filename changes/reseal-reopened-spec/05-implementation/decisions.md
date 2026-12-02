# Implementation Decisions

| Decision | Alternatives considered | Reason | Consequence |
| --- | --- | --- | --- |
| Warn, not pass, when a reopened specification changed since the lock | Pass silently; move the lock at reopen time | The reader should see that re-recording happened and that commit-bound phases go stale | Seal succeeds; the warning names the changed files |
| Reuse `ChangeRecord#reopened_since?` | A new reopen query in Gate | One definition of "reopened since" already used by staleness checks | A reopen of a later phase does not unlock specify (AC-002) |
