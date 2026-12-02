# Privacy and Security Policy Conformance Review

Standard: `.ai/rules/policy-conformance.md`. Cite the policy document and clause, or a rule from that file, in every finding.

## Documents checked

None exist to check. `.ai/repository.yml` records `policies.privacy`, `policies.security` and `policies.terms` as `NOT_APPLICABLE`, each with a rationale (library gem with no users' data; maintainer decision of 2026-09-15 in `changes/security-policy-not-applicable` that no published security policy is owed; no service offered). Under the standard, `NOT_APPLICABLE` with a rationale is a legitimate answer for a developer tool, and the absence is not a go-live gap of this change.

## Scope reviewed

`surfaces.policy: false` in `metadata.yml`. To confirm that is right, the change was read for anything it collects, shares, retains, protects or promises differently:

- Collects: nothing new about a person. The baseline file gains one key, `mode`, holding one of `warn`, `block`, `off`; it is written to `.soft-foundry/`, which is gitignored and machine-local, and already held the contents of the guard's own configuration files.
- Shares: nothing. The change adds one `git rev-parse --show-toplevel` subprocess per hook call, local, and no network call.
- Retains: less. The guard log receives a tamper line only when something was restored, and off mode writes no log line.
- Protects: the change is to a protection (the guard) but alters no commitment the application publishes, since it publishes none.
- Promises: README and `docs/user/` describe the tool's behaviour; they are documentation, not a privacy policy, security policy or terms.

## Findings

| ID | Severity | Location | Finding | Failure it prevents | Policy clause or rule |
| --- | --- | --- | --- | --- | --- |
| none | | | No policy-conformance finding at `b899124`. | | |

## Policy text changes required

None.

## Conformance

N/A. `surfaces.policy` is false, the repository profile records no published policy document, and the examination above found that the change alters nothing the application collects, shares, retains, protects or promises to a user.
