# Accessibility Review

Standard: `.ai/rules/accessibility.md` (WCAG 2.2 AA for user interfaces; CLI output, document, and evidence rules). Cite the success criterion or rule in every finding.

## Scope reviewed

`surfaces.accessibility: true`; the change produces no user interface. What a person perceives or operates:

- CLI output of the two hooks. The change removes output (off mode prints nothing from either hook; nothing to restore prints nothing) and changes no line's shape. The restore line (`✗ fail guard: <files> changed during the tool call and were restored to the state before it (tamper logged to .soft-foundry/guard.log; mode: block)`, and its `! warn guard:` form) and the refusal line from a subdirectory were read in `06-verification/evidence/live-hook-check.log` (LIVE-C, LIVE-D) and in this review's `evidence/review-probe.log` (REV-PROBE-2, REV-PROBE-4). Checked against the command-line rules: the outcome word (`fail`, `warn`) is first on the line after the glyph and survives stripping the glyph; no ANSI styling is emitted; one fact per line with the stable `guard:` prefix; the message names what happened, where it was logged and the mode; no interactive prompt.
- Documents: `README.md` "Runtime enforcement: the guard hook" (the "Mode." and "The post-call restore" paragraphs), `docs/user/guard-hook.md` (title, "Who this is for", two new `##` sections, revised sections and refusal table), `docs/user/README.md` (one table row), `10-user-documentation/faq.md` and `instructions.md`. Checked against the document rules: heading hierarchy is real (`#` title, `##` sections, no skipped level); every table has a header row and holds tabular data; link text names the destination ("The guard hook"); no images or diagrams; code and file names are in code spans.
- The baseline file `.soft-foundry/guard-baseline.yml` and the guard log are machine-local state read by the tool, not a surface a person operates; the log's tamper line keeps its stable `tamper restored=` prefix.

## Findings

No findings. Nothing user-perceivable fails a rule in `.ai/rules/accessibility.md`; the one observation is that the README "Mode." paragraph is now about three hundred words in a single paragraph, which no success criterion or rule in that file addresses for a Markdown document and which the task-by-task user page (`docs/user/guard-hook.md`) mitigates by design.

| ID | Severity | Location | Finding | Failure it prevents | Rule or requirement |
| --- | --- | --- | --- | --- | --- |
| none | | | No accessibility finding at `b899124`. | | |

## Conformance

Conforms. Scope examined above; every changed or newly silent output line keeps its outcome word at a fixed position, no colour or glyph carries meaning alone, and the documents keep a real heading hierarchy with header-row tables and descriptive link text. The documentation omissions REV-GOM-005 names are accuracy findings, carried in `functional.md`, not accessibility ones.
