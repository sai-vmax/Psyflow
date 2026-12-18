# Contributing to Psyflow

Thanks for helping. Psyflow is free for everyone and stays that way, so contributions
keep to a few principles: everything runs on the Mac, nothing needs a server or an
account (apart from the optional, off-by-default sharing), and no feature sits behind a
paywall.

## Reporting bugs and ideas

1. Check the [existing issues](https://github.com/sai-vmax/Psyflow/issues) first.
2. Open a new issue with the bug report or feature request template.
3. Report security problems privately, as described in [SECURITY.md](SECURITY.md),
   not in a public issue.

## Making a change

1. Open an issue before starting anything large, so we can agree on the approach.
2. Fork the repository and create a feature branch from `main`.
3. Build and test on an Apple silicon Mac with macOS 14 or later:
   ```sh
   swift test
   bash scripts/build_app.sh debug
   ```
   Then try your change in the app itself. [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md)
   covers the command-line tools for testing the dictation pipeline.
4. Add tests for new behavior.
5. Submit a pull request with a clear description of what changed and why, and how
   you tested it.

Contributions are accepted under the project's license (GPL-3.0). The Psyflow name,
logo and icon aren't part of that license; see [README › License](README.md#license).
