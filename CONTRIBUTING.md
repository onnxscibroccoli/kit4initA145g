# Contributing to kit4initA145g

Thank you for helping improve the project. Contributions should be reproducible, narrowly scoped, reviewable, and safe for device owners who may not have the same firmware or kernel.

## Before opening an issue

- Search existing issues and pull requests.
- Read the [human quickstart](docs/XDA-QUICKSTART.md), [agent setup contract](docs/AGENT-SETUP.md), and the relevant subsystem runbook.
- Identify whether the report concerns DirtyInit, SamsungRootKit, KernelSU, DISU, OverlayFS, DNS/hosts, or Kali/PRoot.
- Use the exact status vocabulary in project docs. Do not describe a modeled or historical result as current-boot verification.

## Bug reports and compatibility reports

Include, where relevant:

- Exact device model and CSC.
- Build number, baseband, Android version, security patch.
- `uname -r`, architecture, page size and KMI.
- DirtyInit/SamsungRootKit/KernelSU versions and source commits.
- SHA-256 of relevant binaries and source archives.
- Exact reproduction steps, command output, exit codes and timestamps.
- What was expected and what actually happened.
- Whether the result is from the current boot or a previous session.
- Sanitized logs around the failure.

Do not post passwords, tokens, private keys, account identifiers, personal data, unredacted device identifiers, or private application data. Do not attach complete proprietary Samsung firmware packages or pre-patched boot/kernel images.

A report that says only "doesn't work" or "works on my phone" is not actionable.

## Pull request workflow

1. Fork the repository and create a focused branch from the latest `main`.
2. Keep one logical change per PR. Avoid unrelated formatting churn and broad rewrites of working modules.
3. Explain the problem, design, affected device/build scope, and compatibility assumptions.
4. Add or update tests for code changes. Documentation-only changes must still be checked for broken paths, incorrect commands and stale claims.
5. Run the relevant tests locally and report exact commands and results.
6. Update README/runbooks when operator-visible behavior, paths, defaults or limitations change.
7. Include checksums and provenance for any new binary artifact. Prefer source and reproducible build instructions over committed binaries.
8. Request review; do not self-merge a change that alters privileged behavior.

PRs must not silently change the default hosts/DNS policy, SELinux behavior, DISU authorization, module enablement, reboot behavior, or firmware/kernel targeting.

## Code and test expectations

- Prefer small, auditable patches and documented APIs.
- Keep provider/device-specific code behind explicit interfaces or configuration.
- Fail closed on unknown devices, missing prerequisites, ABI mismatches, hash mismatches and ambiguous privilege state.
- Preserve exact exit codes and meaningful structured logs.
- Avoid broad exception handling, silent fallbacks, implicit privilege escalation, and hidden network downloads.
- Do not use root or device state in host-side tests. Mock privileged boundaries and test refusal paths.
- Add regression tests for bugs and safety gates.
- Keep shell scripts POSIX/Bash-compatible as declared by their shebang; run syntax checks.
- Never treat an installed package, manager UI status, or guest UID 0 as proof of host-root capability.

## Documentation and evidence

Use these labels consistently:

- `SOURCE_DOCUMENTED`
- `VERIFIED_BY_EXECUTION`
- `VERIFIED_BY_HOST_CI`
- `MODELED`
- `PROPOSED`
- `NOT_PROVEN`
- `UNAVAILABLE`

Every verification claim should name the device/build, date, command or test, result, and scope. Separate current-boot evidence from historical evidence. If a reboot test was not performed, say so.

For device testing, include the smallest sanitized log excerpt that proves the claim. Preserve the full local log for debugging, but redact identifiers and secrets before sharing.

## XDA and community reporting

When cross-posting to XDA:

- Link the repository and the relevant guide rather than pasting a huge unmaintained command dump.
- Credit upstream projects and original authors.
- Tag developers only when their XDA username is confirmed and the request is relevant to their work.
- Do not mass-tag users or imply endorsement.
- Keep compatibility claims specific to the exact tested model/build.
- Include a concise changelog and clearly identify experimental or unverified components.
- Bring useful fixes and test results back to the repository as issues or PRs.

## Security reports

Do not publish a working exploit chain, private device data, credentials, or an unpatched vulnerability report in a public issue. Follow [SECURITY.md](SECURITY.md) for private reporting.

## Licensing and third-party work

Before contributing copied code, patches, binaries, documentation, or build assets, confirm that the upstream license permits redistribution and preserve required copyright/license notices. Do not upload firmware, proprietary Samsung files, or artifacts without redistribution rights.

## Review checklist

A PR is ready for review when:

- [ ] Scope and affected devices/builds are explicit.
- [ ] No unrelated files or generated artifacts are included.
- [ ] Tests or validation commands and exact results are included.
- [ ] Failure and rollback behavior are documented.
- [ ] README/runbooks are updated where needed.
- [ ] Hashes and provenance are provided for binaries.
- [ ] Secrets and personal data are removed.
- [ ] No unapproved privileged device action is required to review the change.

## Project references

- [GitHub pull request guidance](https://docs.github.com/en/pull-requests/collaborating-with-pull-requests)
- [GitHub issue guidance](https://docs.github.com/en/issues/tracking-your-work-with-issues)
- [Android Open Source Project contribution guide](https://source.android.com/docs/setup/contribute)
- [Contributor Covenant Code of Conduct](https://www.contributor-covenant.org/version/2/1/code_of_conduct/)
