# Security

Psyflow runs on your Mac. It has no account, and what you dictate never leaves
your Mac. It goes online only to download models (once, when you ask), to check
this repository's GitHub releases for updates, and, if you turn them on, for the
optional usage stats and leaderboard described in [PRIVACY.md](PRIVACY.md).

## Supported versions

Security fixes go into the latest release. Psyflow updates itself, so please
update before reporting.

## Reporting a vulnerability

If you find a security vulnerability, such as a way for another app or website
to read what you dictate, trigger recording, or run code through Psyflow, please
report it privately through
[GitHub private vulnerability reporting](https://github.com/sai-vmax/Psyflow/security/advisories/new)
rather than in a public issue. Include the macOS version, the Psyflow version,
what you did, and what happened.

What to expect:

- An acknowledgement within 3 days.
- An assessment, and a fix or plan, within 14 days.
- A fix released within 90 days of the report, usually much sooner.

## Disclosure

We follow coordinated disclosure. Please keep the details private until a fix
is released or 90 days have passed, whichever comes first. Once it ships, we
publish a security advisory on this repository and credit you by name, unless
you'd rather stay anonymous.

## Verifying a download

Releases from 1.0.3 on include build provenance, so you can check that the zip was
built from this repository by its release workflow:

```sh
gh attestation verify Psyflow-<version>.zip -R sai-vmax/Psyflow
```
