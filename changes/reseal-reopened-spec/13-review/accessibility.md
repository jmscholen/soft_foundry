# Accessibility Review

Standard: `.ai/rules/accessibility.md` (WCAG 2.2 AA for user interfaces; CLI output, document, and evidence rules). Cite the success criterion or rule in every finding.

## Scope reviewed
`surfaces.accessibility` is false. The only user-perceivable output added is one gate warning line (`specification locked` warn detail). It is plain text, uses the same check-name prefix and outcome marker as the other checks, and does not rely on color alone. It names the lock commit and the changed files and says what happens next. No UI, document, or other output changed.

## Findings
| ID | Severity | Location | Finding | Failure it prevents | Rule or requirement |
| --- | --- | --- | --- | --- | --- |
| — | — | — | None | — | — |

## Conformance
N/A: `surfaces.accessibility` is false, and the one new CLI line follows the existing gate output format (text, no color-only meaning).
